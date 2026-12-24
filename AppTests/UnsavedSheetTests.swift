import AppKit
import CapabilityAccess
@testable import CapturePin
import Contracts
@testable import MacToolkit
import PluginRuntime
import Testing

/// 一份假的未保存内容：保存成不成、停在哪里都由测试定。
@MainActor private final class Draft {
    let source = ContentSource(), component: ComponentID, title: String
    var detail: String?, thumbnail: CGImage?
    /// 每次保存的结果，用完就算成功。
    var errors: [ActionError] = []
    /// 停在保存面板上，直到放行或被取消。
    var isAsking = false
    private(set) var tries = 0, place: URL?
    /// 用户在别处自己存好或关掉了它；`isStuck` 是声称存好了却仍列为未保存。
    var isClosed = false, isStuck = false
    var isSaved: Bool { place != nil }
    var isUnsaved: Bool { !isClosed && (!isSaved || isStuck) }
    func saveElsewhere() { place = .desktopDirectory.appending(path: "\(title) 标注.png") }
    init(_ component: ComponentID, _ title: String) { self.component = component; self.title = title }

    var item: UnsavedItem {
        UnsavedItem(id: source.current, title: title, save: { [self] () async throws(ActionError) in
            tries += 1
            while isAsking { if Task.isCancelled { throw .cancelled }; try? await Task.sleep(for: .milliseconds(2)) }
            if !errors.isEmpty { throw errors.removeFirst() }
            place = .desktopDirectory.appending(path: "\(title).png")
        }, detail: detail, thumbnail: thumbnail, savedLocation: { [self] in place })
    }
    var entry: (component: ComponentID, item: UnsavedItem) { (component, item) }
}
/// 持有假内容的组件，走真实的运行时。
@MainActor private final class Desk: Component {
    static var drafts: [Draft] = [], shutdowns = 0
    nonisolated static let manifest = ComponentManifest(id: "demo.desk", title: "书桌", enabledByDefault: true, actions: [ActionDescriptor(id: "demo.write", title: "写")])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    var unsaved: [UnsavedItem] { Self.drafts.filter(\.isUnsaved).map(\.item) }
    func shutdown() async throws(ActionError) { Self.shutdowns += 1; Self.drafts = [] }
}
/// 逐项处理窗里的按钮，按旁白名找。SwiftUI 的按钮不是 `NSButton`，只能从辅助功能树上点。
@MainActor enum UnsavedProbe {
    static var window: NSWindow? { NSApp.windows.first { $0.isVisible && $0.sheetParent != nil && ($0.title.hasSuffix("项未保存内容") || $0.title.hasPrefix("可以")) } }
    static func labels() -> [String] { window.map { nodes(in: $0).compactMap(label) } ?? [] }
    static func isEnabled(_ name: String) -> Bool? { button(name)?.value(forKey: "accessibilityEnabled") as? Bool }
    static func press(_ name: String) async throws {
        #expect(await eventually { isEnabled(name) == true }, "找不到能点的「\(name)」：\(labels())")
        _ = try #require(button(name)).perform(NSSelectorFromString("accessibilityPerformPress"))
    }
    private static func button(_ name: String) -> NSObject? {
        window.flatMap { nodes(in: $0).first { label($0) == name && $0.responds(to: NSSelectorFromString("accessibilityPerformPress")) } }
    }
    private static func label(_ node: NSObject) -> String? {
        ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].lazy.compactMap { read(node, $0) as? String }.first { !$0.isEmpty }
    }
    private static func read(_ node: NSObject, _ name: String) -> Any? {
        node.responds(to: Selector(name)) ? node.perform(Selector(name))?.takeUnretainedValue() : nil
    }
    private static func nodes(in node: NSObject, depth: Int = 0) -> [NSObject] {
        depth > 40 ? [] : [node] + (read(node, "accessibilityChildren") as? [NSObject] ?? []).flatMap { nodes(in: $0, depth: depth + 1) }
    }
}

@MainActor @Suite(.serialized, .ownsScreen) struct 逐项处理 {
    let desk = FakeDesk(), catalog = Catalog(host: HostComponent.manifest, plugins: Composition.plugins)
    private let edit = Draft("capture.editor", "登录报错"), pin = Draft("capture.pin", "贴图 2")
    init() { edit.detail = "编辑中"; Desk.drafts = []; Desk.shutdowns = 0 }

    private static func unsaved(_ drafts: [Draft]) -> (ComponentID) -> [UnsavedItem] {
        { id in drafts.filter { $0.component == id && $0.isUnsaved }.map(\.item) }
    }
    private func model(_ drafts: Draft..., for occasion: UnsavedOccasion = .closing("截图")) -> UnsavedModel {
        UnsavedModel(drafts.map(\.entry), for: occasion, in: catalog, unsaved: Self.unsaved(drafts))
    }
    private func ask(_ drafts: Draft..., for occasion: UnsavedOccasion = .closing("截图"), on window: NSWindow? = nil) -> Task<[ContentVersion: UnsavedDecision]?, Never> {
        Task { await UnsavedSheet.ask(drafts.map(\.entry), for: occasion, in: catalog, on: window, focus: desk.focus, unsaved: Self.unsaved(drafts)) }
    }
    /// 等窗口自己收起再取结果。没收起就取消，免得一处出错让整套测试停在这里。
    private func result<T: Sendable>(_ task: Task<T, Never>) async -> T {
        #expect(await eventually { UnsavedProbe.window == nil }, "窗口没有收起：\(UnsavedProbe.labels())")
        task.cancel()
        return await task.value
    }
    /// 按钮刚恢复可点时，SwiftUI 要晚一会儿才重新认它的快捷键（已实测），这里没有可等的信号。人按不了这么快。
    func settle() async throws { try await Task.sleep(for: .milliseconds(300)) }
    func opened() async -> Bool { await eventually { UnsavedProbe.window != nil } }

    // MARK: 规则

    @Test func 标题写还没处理的数量_关闭功能与退出各一种() {
        let closing = model(edit, pin), quitting = model(edit, pin, for: .quitting)
        #expect(closing.title == "关闭截图前，处理 2 项未保存内容" && closing.occasion.action == "关闭截图")
        #expect(quitting.title == "退出前，处理 2 项未保存内容" && quitting.occasion.action == "退出")
        closing.setDiscarded(true, edit.item.id)
        #expect(closing.title == "关闭截图前，处理 1 项未保存内容")
        for model in [closing, quitting] { model.discardAll() }
        #expect(closing.title == "可以关闭截图了" && quitting.title == "可以退出了")
    }

    @Test func 保存失败写明原因_可换位置重试_成功后显示存到哪里() async {
        // 磁盘满只认错误码；别的原因照用出错方的话。
        pin.errors = [.failed(.diskFull, "随便一句"), .failed(.file, "存不到这里，换个文件夹")]
        let model = model(edit, pin), id = pin.item.id
        #expect(model.rows.map(\.detail) == ["编辑中", nil] && model.rows.map(\.symbol) == ["pencil", "pin"])
        model.save(id); await model.saving?.value
        #expect(model.rows[1].failure == "磁盘已满，没有保存" && model.rows[1].detail == "磁盘已满，没有保存" && !model.rows[1].isSettled)
        model.save(id); await model.saving?.value
        #expect(model.rows[1].detail == "存不到这里，换个文件夹" && !pin.isSaved)
        model.save(id); await model.saving?.value
        #expect(model.rows[1].isSaved && model.rows[1].detail == "桌面 / 贴图 2.png" && pin.tries == 3)
        model.save(id); await model.saving?.value                               // 存过的不再存；「全部保存」只管剩下的
        model.saveAll(); await model.saving?.value
        #expect(pin.tries == 3 && edit.tries == 1 && model.isSettled)
    }

    @Test func 没有保存位置就不写() async {
        var isSaved = false
        let item = UnsavedItem(id: ContentSource().current, title: "稿", save: { () async throws(ActionError) in isSaved = true }, detail: "编辑中")
        let model = UnsavedModel([("capture.pin", item)], for: .quitting, in: catalog) { _ in isSaved ? [] : [item] }
        model.saveAll(); await model.saving?.value
        #expect(model.rows[0].isSaved && model.rows[0].detail == nil)
    }

    @Test func 放弃只是标记_可撤销_撤销后失败原因还在() async {
        pin.errors = [.failed(.diskFull, "")]
        let model = model(edit, pin), id = pin.item.id
        model.save(id); await model.saving?.value
        model.setDiscarded(true, id)
        #expect(model.rows[1].detail == "已标记放弃" && model.rows[1].isSettled && model.decisions[id] == .discard)
        model.setDiscarded(false, id)
        #expect(model.rows[1].detail == "磁盘已满，没有保存" && !model.rows[1].isSettled)
        model.save(edit.item.id); await model.saving?.value
        model.discardAll()                                                      // 已保存的不受影响
        #expect(model.isSettled && model.decisions == [edit.item.id: .save, id: .discard] && pin.tries == 1)
    }

    @Test func 全部保存_一项失败接着下一项_取消面板就停() async {
        let third = Draft("capture.pin", "贴图 3")
        edit.errors = [.failed(.file, "写不进去"), .cancelled]
        let model = model(edit, pin, third)
        model.setDiscarded(true, third.item.id)
        model.saveAll(); await model.saving?.value
        #expect(model.rows[0].failure == "写不进去" && pin.isSaved && third.tries == 0)   // 标了放弃的不存
        model.setDiscarded(false, third.item.id)
        model.saveAll(); await model.saving?.value
        #expect(edit.tries == 2 && third.tries == 0 && model.rows[0].failure == "写不进去" && !model.isSaving)
    }

    @Test func 保存进行中不能取消_确认_改标记() async {
        var ended: [Bool] = []
        let model = model(edit, pin)
        model.finish = { ended.append($0) }
        model.confirm(); #expect(ended.isEmpty)                                 // 没处理完
        model.setDiscarded(true, pin.item.id)
        edit.isAsking = true
        model.save(edit.item.id)
        #expect(await eventually { edit.tries == 1 })
        model.cancel(); model.confirm(); model.setDiscarded(false, pin.item.id); model.saveAll()
        #expect(ended.isEmpty && model.isSaving && model.rows[1].isDiscarded)
        edit.isAsking = false; await model.saving?.value
        model.confirm()
        #expect(ended == [true] && edit.tries == 1)
    }

    @Test func 声称保存成功却仍是未保存_按失败显示() async {
        pin.isStuck = true
        let model = model(pin)
        model.save(pin.item.id); await model.saving?.value
        #expect(model.rows[0].detail == "「贴图 2」没有保存成功" && !model.isSettled && pin.tries == 1)
    }

    @Test func 别处存好或关掉的_不再存_也不算没处理() async {
        let third = Draft("capture.pin", "贴图 3"), edited = Draft("capture.editor", "改过的")
        let model = model(edit, pin, third, edited)
        var ended: [Bool] = []
        model.finish = { ended.append($0) }
        edit.isAsking = true
        model.saveAll()
        #expect(await eventually { edit.tries == 1 })
        pin.isClosed = true; third.saveElsewhere(); edited.saveElsewhere(); edited.source.advance()   // 停在第一项的面板上时
        edit.isAsking = false; await model.saving?.value
        #expect([edit, pin, third, edited].map(\.tries) == [1, 0, 0, 0] && model.isSettled)
        // 有位置才写「已保存」；关掉的、存后又改过的不能这么说。
        #expect(model.rows.map(\.isSaved) == [true, false, true, false] && model.rows.map(\.detail) == ["桌面 / 登录报错.png", "已处理", "桌面 / 贴图 3 标注.png", "已处理"])
        pin.isClosed = false                                                    // 又冒出来了：确认前再查一次
        model.confirm()
        #expect(ended.isEmpty && !model.isSettled)
        model.setDiscarded(true, pin.item.id); model.confirm()
        #expect(ended == [true] && model.decisions[pin.item.id] == .discard)
    }

    @Test func 称呼与量词按组件() {
        let third = Draft("capture.pin", "贴图 3"), other = Draft("demo.none", "x")
        #expect(UnsavedSheet.summary([edit, pin, third].map(\.entry), in: catalog) == "1 张编辑中的图片、2 张贴图没有保存。")
        #expect(UnsavedSheet.summary([other.entry], in: catalog) == "1 项demo.none没有保存。")
    }

    // MARK: 画面

    /// 离屏画出整扇窗，返回满足条件的像素所在的范围（点，左上角为原点）。只看横向 `columns` 这一段。
    private func bounds(_ model: UnsavedModel, columns: Range<Int>, where matches: (NSColor) -> Bool) throws -> CGRect {
        let window = UnsavedSheet.makeWindow(model), view = try #require(window.contentView)
        window.appearance = NSAppearance(named: .aqua)
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds)), scale = rep.pixelsWide / Int(view.bounds.width)
        view.cacheDisplay(in: view.bounds, to: rep)
        var found = CGRect.null
        for y in 0..<rep.pixelsHigh {
            for x in columns.lowerBound * scale..<columns.upperBound * scale where rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB).map(matches) == true {
                found = found.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return found.applying(CGAffineTransform(scaleX: 1 / CGFloat(scale), y: 1 / CGFloat(scale)))
    }

    @Test func 有缩略图就画在行首_没有的用组件图标() throws {
        let context = try #require(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        pin.thumbnail = context.makeImage()
        // 范围恰好是一格，说明另一行没有蓝色。
        func blue(_ model: UnsavedModel) throws -> CGRect { try bounds(model, columns: 20..<110) { $0.blueComponent > 0.8 && $0.redComponent < 0.3 && $0.greenComponent < 0.3 } }
        let first = try blue(model(pin, edit)), second = try blue(model(edit, pin))
        #expect(abs(first.minX - 34) <= 1 && abs(first.width - 56) <= 1 && abs(first.height - 36) <= 1, "\(first)")
        #expect(second.size == first.size && abs(second.minY - first.minY - 59) <= 1, "\(first) \(second)")   // 行高 58 加一条分隔线
    }

    @Test func 长的失败原因折成两行_不截掉() async throws {
        func height(_ text: String) async throws -> CGFloat {
            pin.errors = [.failed(.file, text)]
            let model = model(pin)
            model.save(pin.item.id); await model.saving?.value
            return try bounds(model, columns: 98..<316) { $0.redComponent > 0.6 && $0.greenComponent < 0.4 && $0.blueComponent < 0.4 }.height   // 不含右边按钮上的红字
        }
        let short = try await height("存不到这里"), long = try await height("无法保存到这个位置，请换一个文件夹重试")
        #expect(short > 8 && short < 16 && long > short + 12, "\(short) \(long)")
    }

    @Test func 项目很多时能滚动_卡片不被滚动条挤窄() throws {
        let drafts = (1...8).map { Draft("capture.pin", "贴图 \($0)") }
        let window = UnsavedSheet.makeWindow(UnsavedModel(drafts.map(\.entry), for: .quitting, in: catalog, unsaved: Self.unsaved(drafts)))
        func scroll(_ view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(scroll).first }
        let view = try #require(window.contentView)
        view.layoutSubtreeIfNeeded()
        let list = try #require(scroll(view))
        list.scrollerStyle = .legacy                                            // 接鼠标时的默认情况
        view.layoutSubtreeIfNeeded(); list.tile()
        #expect(list.contentView.frame.width == 480 && list.documentView.map { $0.frame.height > list.contentView.frame.height } == true)
    }

    // MARK: 窗口

    /// 贴图让层时不接键盘，关掉它这扇窗没有焦点变化，也要自己跟上。
    @Test func 窗开着时别处存好或关掉_那行跟着变_主按钮可点() async throws {
        let asking = ask(edit, pin)
        try #require(await opened())
        #expect(await eventually { UnsavedProbe.isEnabled("关闭截图") == false })
        edit.saveElsewhere()
        #expect(await eventually { UnsavedProbe.labels().contains("桌面 / 登录报错 标注.png") && UnsavedProbe.isEnabled("保存…「登录报错」") == nil })
        #expect(UnsavedProbe.isEnabled("关闭截图") == false)
        pin.isClosed = true
        #expect(await eventually { UnsavedProbe.isEnabled("关闭截图") == true && UnsavedProbe.isEnabled("放弃「贴图 2」") == nil && UnsavedProbe.labels().contains("已处理") })
        #expect(await eventually { UnsavedProbe.window?.title == "可以关闭截图了" })
        try await UnsavedProbe.press("关闭截图")
        #expect(await result(asking) != nil && edit.tries == 0 && pin.tries == 0)
    }

    @Test func 贴在设置窗上_逐个点按钮_处理完主按钮才可点() async throws {
        let parent = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 820, height: 560), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false; parent.orderFrontRegardless()
        defer { parent.close() }
        pin.errors = [.failed(.diskFull, "")]
        let asking = ask(edit, pin, on: parent)
        try #require(await opened())
        #expect(UnsavedProbe.window?.sheetParent === parent && UnsavedProbe.window?.frame.width == 520)
        #expect(await eventually { UnsavedProbe.isEnabled("关闭截图") == false })
        #expect(UnsavedProbe.isEnabled("取消") == true)
        try await UnsavedProbe.press("保存…「贴图 2」")
        #expect(await eventually { UnsavedProbe.labels().contains("磁盘已满，没有保存") && UnsavedProbe.isEnabled("换个位置…「贴图 2」") == true })
        #expect(UnsavedProbe.isEnabled("保存…「贴图 2」") == nil && UnsavedProbe.isEnabled("关闭截图") == false)
        try await UnsavedProbe.press("换个位置…「贴图 2」")
        #expect(await eventually { UnsavedProbe.labels().contains("桌面 / 贴图 2.png") && UnsavedProbe.labels().contains("已保存") })
        #expect(await eventually { UnsavedProbe.window?.title == "关闭截图前，处理 1 项未保存内容" })   // 窗口名与正文一起变
        try await UnsavedProbe.press("放弃「登录报错」")
        #expect(await eventually { UnsavedProbe.labels().contains("已标记放弃") && UnsavedProbe.isEnabled("关闭截图") == true })
        #expect(UnsavedProbe.isEnabled("放弃「登录报错」") == nil && UnsavedProbe.isEnabled("保存…「登录报错」") == nil)
        try await UnsavedProbe.press("撤销放弃「登录报错」")
        #expect(await eventually { UnsavedProbe.isEnabled("关闭截图") == false })
        try await UnsavedProbe.press("全部放弃")
        try await UnsavedProbe.press("关闭截图")
        #expect(await result(asking) == [edit.item.id: .discard, pin.item.id: .save] && UnsavedProbe.window == nil && edit.tries == 0 && pin.tries == 2)
    }

    @Test func 没有设置窗时居中显示_Esc取消_回车只在处理完后有效() async throws {
        let asking = ask(edit, pin, for: .quitting)
        try #require(await opened())
        let window = try #require(UnsavedProbe.window), screen = try #require(window.screen ?? NSScreen.main).visibleFrame
        #expect(abs(window.frame.midX - screen.midX) < 2 && screen.contains(window.frame))
        #expect(await eventually { window.isKeyWindow })
        try await settle()
        press(36, "\r", in: window)
        press(13, "w", .command, in: window)
        try await Task.sleep(for: .milliseconds(100))
        #expect(UnsavedProbe.window === window)
        edit.isAsking = true
        try await UnsavedProbe.press("保存…「登录报错」")
        #expect(await eventually { UnsavedProbe.isEnabled("取消") == false })
        try await settle()
        press(53, "\u{1b}", in: window)                                         // 保存进行中
        try await Task.sleep(for: .milliseconds(100))
        #expect(UnsavedProbe.window === window)
        edit.isAsking = false
        #expect(await eventually { UnsavedProbe.isEnabled("取消") == true })
        try await settle()
        press(53, "\u{1b}", in: window)
        #expect(await result(asking) == nil && edit.isSaved && !pin.isSaved && desk.given.count == 1)   // 已存的留着，焦点还给原应用

        let again = ask(pin, for: .quitting)
        try #require(await opened())
        try await UnsavedProbe.press("放弃「贴图 2」")
        #expect(await eventually { UnsavedProbe.isEnabled("退出") == true && UnsavedProbe.window?.isKeyWindow == true })
        try await settle()
        press(36, "\r", in: try #require(UnsavedProbe.window))
        #expect(await result(again) == [pin.item.id: .discard])
    }

    /// 系统的保存面板关掉后，键盘要回到这扇窗，否则接着按 Esc、回车都没有反应。
    @Test func 真实的保存面板收起后键盘回到窗里() async throws {
        let focus = desk.focus   // 正式应用里两处用同一个；各用各的，面板一收就把前台还掉了
        let item = UnsavedItem(id: ContentSource().current, title: "稿") { () async throws(ActionError) in
            if await Prompt.show(NSSavePanel(), focus: focus) == nil { throw .cancelled }
        }
        let asking = Task { await UnsavedSheet.ask([("capture.pin", item)], for: .quitting, in: catalog, focus: desk.focus) { _ in [item] } }
        try #require(await opened())
        try await UnsavedProbe.press("保存…「稿」")
        func panel() -> NSSavePanel? { NSApp.windows.lazy.compactMap { $0 as? NSSavePanel }.first(where: \.isVisible) }
        #expect(await eventually { panel()?.isKeyWindow == true })
        panel()?.cancel(nil)
        #expect(await eventually { panel() == nil && UnsavedProbe.window?.isKeyWindow == true && UnsavedProbe.isEnabled("取消") == true })
        #expect(desk.given.isEmpty)   // 窗还开着，不还给原应用
        try await settle()
        press(53, "\u{1b}", in: try #require(UnsavedProbe.window))
        #expect(await result(asking) == nil)
        #expect(desk.given.count == 1)
    }

    @Test func 任务取消时收起并停下保存() async throws {
        edit.isAsking = true
        let asking = ask(edit, pin)
        try #require(await opened())
        try await UnsavedProbe.press("全部保存…")
        #expect(await eventually { edit.tries == 1 })
        asking.cancel()
        #expect(await asking.value == nil && UnsavedProbe.window == nil && !edit.isSaved && pin.tries == 0)
        let late = ask(edit); late.cancel()
        #expect(await late.value == nil && UnsavedProbe.window == nil)
    }

    @Test func 关掉后不再留着未保存项() async throws {
        weak var left: Draft?
        do {
            let draft = Draft("capture.pin", "稿")
            left = draft
            let asking = ask(draft)
            try #require(await opened())
            try await UnsavedProbe.press("取消")
            _ = await result(asking)
        }
        #expect(await eventually { left == nil })
    }

    // MARK: 接到运行时与贴图

    private func runtime() throws -> PluginRuntime {
        let catalog = Catalog(host: HostComponent.manifest, plugins: [PluginManifest(id: "demo", title: "书房", symbol: "books.vertical", components: [Desk.manifest])])
        let runtime = PluginRuntime(catalog: catalog, types: [Desk.self], capabilities: CapabilityRegistry(), ledger: Ledger(), switches: SwitchBook())
        runtime.askUnsaved = { [weak runtime] in
            await UnsavedSheet.ask($0, for: .closing("书房"), in: catalog, focus: desk.focus) { runtime?.liveInstance(of: $0)?.unsaved ?? [] }
        }
        _ = try runtime.activate("demo.desk")
        return runtime
    }
    @Test func 取消后内容都在_已存的文件保留_再关一次处理完才丢弃() async throws {
        let runtime = try runtime(), one = Draft("demo.desk", "一"), two = Draft("demo.desk", "二"), three = Draft("demo.desk", "三")
        Desk.drafts = [one, two, three]
        func stop() -> Task<ActionError?, Never> { Task { do throws(ActionError) { try await runtime.disable(plugin: "demo"); return nil } catch { return error } } }
        var stopping = stop()
        try #require(await opened())
        #expect(UnsavedProbe.window?.title == "关闭书房前，处理 3 项未保存内容")
        try await UnsavedProbe.press("保存…「一」")
        try await UnsavedProbe.press("放弃「二」")
        try await UnsavedProbe.press("取消")
        #expect(await result(stopping) == .cancelled)
        #expect(Desk.drafts.count == 3 && Desk.shutdowns == 0 && one.isSaved && !two.isSaved && runtime.state(of: "demo.desk") == .live)

        stopping = stop()
        try #require(await opened())
        #expect(UnsavedProbe.window?.title == "关闭书房前，处理 2 项未保存内容")          // 存过的不再列出，放弃的标记作废
        try await UnsavedProbe.press("保存…「二」")
        try await UnsavedProbe.press("放弃「三」")
        #expect(await eventually { UnsavedProbe.isEnabled("关闭书房") == true } && Desk.shutdowns == 0 && Desk.drafts.count == 3)
        try await UnsavedProbe.press("关闭书房")
        #expect(await result(stopping) == nil)
        #expect(Desk.shutdowns == 1 && one.tries == 1 && two.tries == 1 && three.tries == 0 && runtime.state(of: "demo.desk") == .off)
    }

    @Test(arguments: [false, true]) func 窗开着时贴图不盖住它(_ hasSettings: Bool) async throws {
        let folder = temporaryFolder(), board = NSPasteboard(name: .init("MacToolkitTests-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: folder); board.releaseGlobally() }
        let app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus,
                              registrations: [.pin], plugins: Composition.plugins(from: Composition.pluginHeaders, [.pin]))
        app.capabilities.register(.clipboard) { SystemClipboard(owner: $0, pasteboard: board) }
        board.setString("还没保存的一段话", forType: .string)
        _ = try await app.center.start(Invocation(action: "capture.pin.fromClipboard", source: .menu)).value.get()
        let component = try #require(app.runtime.liveInstance(of: "capture.pin") as? PinComponent)
        defer { component.pins.forEach(component.close) }
        let pinned = try #require(component.pins.first?.panel)
        var parent: NSWindow?
        if hasSettings {
            parent = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 820, height: 560), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            parent?.isReleasedWhenClosed = false; parent?.orderFrontRegardless()
        }
        defer { parent?.close() }
        let asking = ask(edit, pin, on: parent)
        try #require(await opened())
        let window = try #require(UnsavedProbe.window)
        pinned.setFrame(window.frame, display: true)
        func isBehind() -> Bool {
            let order = NSWindow.windowNumbers(options: [])?.map(\.intValue) ?? []
            guard let front = order.firstIndex(of: window.windowNumber), let back = order.firstIndex(of: pinned.windowNumber) else { return false }
            return front < back
        }
        #expect(await eventually { pinned.level == .normal && isBehind() })
        try await UnsavedProbe.press("取消")
        _ = await result(asking)
        #expect(await eventually { pinned.level == .floating } && pinned.isVisible)
    }
}
