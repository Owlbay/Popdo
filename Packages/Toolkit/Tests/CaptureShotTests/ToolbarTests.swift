import AppKit
@testable import CaptureShot
import Contracts
import Look
@testable import Selection
import StillCapture
import Testing
import ToolkitTestSupport

/// 几类工具都有，看工具栏怎样分组、怎样收。清单里有意把几组的次序号混着写。
final class Crowd: ScriptedComponent {
    static var script = Script()
    nonisolated static let names = ["画笔", "荧光笔", "马赛克", "遮挡", "OCR", "翻译", "钉住"]
    nonisolated static let symbols = ["pencil.tip", "highlighter", "squareshape.split.3x3", "rectangle.fill", "text.viewfinder", "character.bubble", "pin"]
    nonisolated static let manifest = ComponentManifest(id: "test.crowd", title: "一群工具", enabledByDefault: true, actions: names.indices.map {
        ActionDescriptor(id: ActionID("crowd.\($0)"), title: names[$0], symbol: symbols[$0], accepts: [.image], entries: [.selectionToolbar],
                         placement: .init(.primary, ($0 + 1) * 10 - ($0 > 3 ? 35 : 0), $0 > 3 ? .other : .markup))
    } + [
        ActionDescriptor(id: "crowd.arrow", title: "箭头", symbol: "arrow.up.right", accepts: [.image], entries: [.selectionToolbar], placement: .init(.more, 30, .markup)),
        ActionDescriptor(id: "crowd.crop", title: "裁剪", symbol: "crop", accepts: [.image], entries: [.selectionToolbar], placement: .init(.more, 40, .markup)),
        ActionDescriptor(id: "crowd.live", title: "录屏", symbol: "video", usesTarget: true, entries: [.selectionToolbar], controls: [.finish],
                         effects: [.startsLiveCapture], placement: .init(.more, 5)),
    ])
    /// 选定位置后从左到右该有的，连同截图自己的。
    nonisolated static let ids = ["crowd.0", "crowd.1", "crowd.2", "crowd.3", "crowd.arrow", "crowd.crop", "crowd.4", "crowd.5", "crowd.6", "crowd.live", "save", "retake3", "retake5"]
    nonisolated static let titles = names[..<4] + ["箭头", "裁剪"] + names[4...] + ["录屏", "保存…", "3 秒后重拍", "5 秒后重拍"]
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}

/// 真的选区服务与界面，只有屏幕、画面和时钟是假的。
/// 测试进程没有在跑的应用，窗口里的 `performClick` 与弹出菜单会让它直接退出，真的点按在 AppTests 里。
@MainActor final class Stand {
    let bench: Bench, capture = FakeStillCapture()
    private(set) var ticks: [Gate] = []
    /// 选区服务让旁白念过的话。
    private(set) var said: [String] = []
    private var center: SelectionCenter!
    init(width: Int = 1000, _ types: any Component.Type...) {
        _ = NSApplication.shared
        Crowd.script = Script()
        bench = Bench([PluginManifest(id: "test", title: "测试", components: ([ShotComponent.self] + types).map { $0.manifest })], types: [ShotComponent.self] + types)
        let screen = SelectionScreen(display: .init(id: 1, uuid: "假屏", pixelWidth: width * 2, pixelHeight: 1000, scale: 2), frame: CGRect(x: 40, y: 80, width: width, height: 500))
        center = SelectionCenter(capture: capture, curtain: bench.curtain, events: bench.events, environment: SelectionEnvironment(
            screens: { [screen] }, pointer: { CGPoint(x: screen.frame.midX, y: screen.frame.midY) }, isCurrent: { _ in true },
            sleep: { [weak self] _ in let gate = Gate(); self?.ticks.append(gate); await gate.wait() }, windowCheck: .seconds(1),
            announce: { [weak self] in self?.said.append($0) }))
        bench.capabilities.register(.selection) { [center] in center!.service(for: $0) }
    }
    var panel: OverlayPanel? { NSApp.windows.lazy.compactMap { $0 as? OverlayPanel }.first { $0.isVisible } }
    var countdown: NSWindow? { NSApp.windows.first { $0 is CountdownPanel && $0.isVisible } }
    var bar: ShotToolbar? { panel?.overlay.toolbar?.subviews.lazy.compactMap { $0 as? ShotToolbar }.first }
    var buttons: [ToolButton] {
        func find(_ view: NSView) -> [ToolButton] { view.isHidden ? [] : (view as? ToolButton).map { [$0] } ?? view.subviews.flatMap(find) }
        return bar.map(find) ?? []
    }
    /// 工具栏那一条从左到右，竖线记作「|」。
    var row: [String] {
        guard let stack = button("cancel")?.enclosingRow else { return [] }
        return stack.views.map { $0 is FloatingBarSeparator ? "|" : $0.identifier?.rawValue ?? "?" }
    }
    var ids: [String] { buttons.map { $0.identifier!.rawValue } }
    func button(_ id: String) -> ToolButton? { buttons.first { $0.identifier?.rawValue == id } }
    func click(_ id: String) throws { let button = try #require(button(id)); _ = button.sendAction(button.action, to: button.target) }
    /// 「更多」里的一项一行，标注那排图标写在一行里。没有「更多」时为空。
    var menu: [String] { button("more")?.menu?.items.map { $0.isSeparatorItem ? "-" : $0.submenu?.items.map(\.title).joined(separator: " ") ?? $0.title } ?? [] }
    var focused: String? { (panel?.firstResponder as? ToolButton)?.identifier?.rawValue }

    /// 空格从中央选好，工具栏随之出现。
    func open(_ action: ActionID = "capture.shot.region") async throws -> Task<Result<Content, ActionError>, Never> {
        let task = try bench.router.start(Invocation(action: action, source: .hotkey))
        try #require(await eventually { panel != nil })
        press(49, " ")
        try #require(await eventually { bar != nil })
        panel?.contentView?.layoutSubtreeIfNeeded()
        return task
    }
    func press(_ key: UInt16, _ text: String, _ modifiers: NSEvent.ModifierFlags = []) {
        guard let window = panel ?? countdown else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                              context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: key)!)
        }
    }
    func tab(back: Bool = false) { press(48, "\t", back ? .shift : []) }
    func tab(to id: String) { for _ in 0..<40 where focused != id { tab() } }
    func finish(_ task: Task<Result<Content, ActionError>, Never>) async { press(53, "\u{1b}"); _ = await task.value }
}

extension NSView {
    fileprivate var enclosingRow: NSStackView? { sequence(first: self, next: \.superview).lazy.compactMap { $0 as? NSStackView }.first }
}

@MainActor @Suite(.serialized) struct 截图工具栏 {
    @Test func 工具全摆在外面_按段隔开_取消与复制在后() async throws {
        let stand = Stand(Crowd.self), task = try await stand.open()
        let groups = [Crowd.ids[..<6], Crowd.ids[6..<9], Crowd.ids[9..<10], Crowd.ids[10...], ["cancel", "copy"]]
        #expect(stand.row == Array(groups.joined(separator: ["|"])))
        // 别的组件都关掉，只剩一条竖线。
        try await stand.bench.runtime.disable(["test.crowd"])
        #expect(stand.row == ["save", "retake3", "retake5", "|", "cancel", "copy"])
        await stand.finish(task)
    }

    /// 编辑关着、贴图开着：第一组空了，不画它后面的竖线。
    @Test func 没有标注工具时没有多余的竖线() async throws {
        let stand = Stand(Peer.self), task = try await stand.open()
        #expect(stand.row == ["peer.take", "peer.ask", "peer.permit", "|", "peer.live", "|", "save", "retake3", "retake5", "|", "cancel", "copy"])
        await stand.finish(task)
    }

    @Test(arguments: [250, 340, 400]) func 放不下时从末尾收进更多_复制始终可见(_ width: Int) async throws {
        let stand = Stand(width: width, Crowd.self), task = try await stand.open()
        let container = try #require(stand.panel?.overlay.toolbar)
        #expect(stand.ids.suffix(3) == ["more", "cancel", "copy"])
        let kept = stand.ids.count - 3
        #expect(kept > 0 && kept < 6 && stand.ids.prefix(kept) == Crowd.ids.prefix(kept))
        // 收起的都在菜单里，一项不少，次序与分段和外面一样。
        #expect(stand.menu == [Crowd.titles[kept..<6].joined(separator: " "), "-", "OCR", "翻译", "钉住", "-", "录屏", "-", "保存…", "3 秒后重拍", "5 秒后重拍"])
        let items = try #require(stand.button("more")?.menu?.items), save = try #require(items.first { $0.title == "保存…" })
        #expect(items[0].submenu?.presentationStyle == .palette && items[0].submenu?.items.compactMap(\.toolTip) == Array(Crowd.titles[kept..<6]))   // 一排图标，名称在提示里
        #expect(save.keyEquivalent == "s" && save.keyEquivalentModifierMask == .command)
        #expect(items.flatMap { $0.submenu?.items ?? [$0] }.allSatisfy { $0.isSeparatorItem || $0.image != nil && $0.isEnabled })
        #expect(CGRect(x: 10, y: 10, width: width - 20, height: 480).contains(container.frame))
        for button in stand.buttons { #expect(container.bounds.contains(container.convert(button.bounds, from: button)), "\(button.identifier!.rawValue) 被截掉") }
        // 组件停用后有了空位；放得下就连「更多」也没有。
        try await stand.bench.runtime.disable(["test.crowd"])
        #expect(stand.ids == (width > 300 ? ["save", "retake3", "retake5", "cancel", "copy"] : ["save", "more", "cancel", "copy"]))
        await stand.finish(task)
    }

    @Test func 每个按钮都有旁白名与悬停提示_有按键的写明按键() async throws {
        let stand = Stand(Crowd.self), task = try await stand.open()
        // 旁白实际读到的那一层。
        let read = stand.buttons.compactMap { NSAccessibility.unignoredDescendant(of: $0) as? any NSAccessibilityProtocol }
        #expect(read.map { $0.accessibilityLabel() } == Crowd.titles + ["取消", "复制"] && read.allSatisfy { $0.accessibilityRole() == .button })
        #expect(read.dropLast().last?.accessibilityHelp()?.contains("Esc") == true && read.last?.accessibilityHelp()?.contains("回车") == true)
        #expect(stand.buttons.map(\.toolTip) == Crowd.titles + ["取消（Esc）", "复制（⏎）"])
        // 只有两个重拍与复制写字，其余是图标。
        #expect(stand.buttons.filter { $0.imagePosition == .noImage }.map(\.title) == ["3 秒", "5 秒", "复制 ⏎"])
        #expect(stand.buttons.allSatisfy { $0.imagePosition == .noImage || $0.image != nil && $0.imagePosition == .imageOnly })
        await stand.finish(task)
    }

    @Test func 点更多里的图标_交给对应的工具() async throws {
        let stand = Stand(width: 340, Crowd.self), task = try await stand.open()
        #expect(NSAccessibility.unignoredDescendant(of: try #require(stand.button("more"))).flatMap { ($0 as? any NSAccessibilityProtocol)?.accessibilityRole() } == .menuButton)
        var taken: [ActionID] = []
        Crowd.script.perform = { call, _ throws(ActionError) in taken.append(call.action); throw .cancelled }
        let icons = try #require(stand.button("more")?.menu?.items.first?.submenu), hidden = Crowd.ids[(6 - icons.numberOfItems)..<6].map { ActionID($0) }
        for (index, action) in hidden.enumerated() {
            icons.performActionForItem(at: index)
            #expect(await eventually { taken.count == index + 1 && stand.bar?.isBusy == false } && taken.last == action)
        }
        await stand.finish(task)
    }

    // MARK: ⌘S

    /// 键盘事件先问窗口认不认得这个组合键，与系统分发的次序一致。
    private func save(_ stand: Stand) throws -> Bool {
        try #require(stand.panel).performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                                                                              characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1)!)
    }
    @Test func 菜单没打开时按保存键也能存_没选定时不起作用() async throws {
        let stand = Stand(Crowd.self), task = try stand.bench.router.start(Invocation(action: "capture.shot.region", source: .hotkey))
        try #require(await eventually { stand.panel != nil && stand.bench.instance(ShotComponent.self) != nil })
        _ = try save(stand)
        try await Task.sleep(for: .milliseconds(20))
        #expect(stand.bench.files.saved.isEmpty && stand.panel != nil)
        stand.press(49, " ")
        stand.panel?.contentView?.layoutSubtreeIfNeeded()
        #expect(try save(stand))
        _ = try await task.value.get()
        #expect(stand.bench.files.saved.count == 1 && stand.bench.clipboard.writes.isEmpty && stand.panel == nil)
    }

    /// 拖动时确认不了，这次「保存」不能留到松手后的回车上。
    @Test func 拖动中按保存键不起作用_松手后回车仍是复制() async throws {
        let stand = Stand(), task = try await stand.open(), overlay = try #require(stand.panel?.overlay)
        overlay.send(.down(CGPoint(x: 1000, y: 500)))
        overlay.send(.dragged(CGPoint(x: 1060, y: 520)))
        #expect(try !save(stand))
        overlay.send(.up)
        stand.press(36, "\r")
        _ = try await task.value.get()
        #expect(stand.bench.files.saved.isEmpty && stand.bench.clipboard.writes == [.image])
    }

    // MARK: 键盘

    /// 键盘停在图标上时写在旁边的名称。
    private func shownName(_ stand: Stand) -> String? {
        stand.bar?.subviews.first { $0 is FloatingPlate && !($0 is FloatingBar) && !$0.isHidden }?.subviews.lazy.compactMap { ($0 as? NSTextField)?.stringValue }.first
    }

    @Test func 只用键盘能走遍每个按钮_没成时焦点不动_回车始终是复制() async throws {
        let stand = Stand(Crowd.self), task = try await stand.open()
        var visited: [String] = []
        for _ in stand.ids { stand.tab(); visited.append(stand.focused ?? "无") }
        #expect(visited == stand.ids)
        stand.tab()
        #expect(stand.focused == nil && stand.panel?.firstResponder === stand.panel?.overlay && shownName(stand) == nil)   // 转一圈回到选区
        stand.tab(back: true); stand.tab(back: true); stand.tab(back: true)
        #expect(stand.focused == "retake5" && shownName(stand) == "5 秒后重拍")
        for _ in 0..<4 { stand.tab(back: true) }
        #expect(stand.focused == "crowd.6" && shownName(stand) == "钉住")
        var taken: [ActionID] = []
        Crowd.script.perform = { call, _ throws(ActionError) in taken.append(call.action); throw .cancelled }
        try stand.click("crowd.6")
        #expect(await eventually { taken == ["crowd.6"] && stand.bar?.isBusy == false } && stand.focused == "crowd.6")   // 没成，焦点还在原来的按钮上
        stand.press(36, "\r")
        _ = try await task.value.get()
        #expect(taken.count == 1 && stand.bench.clipboard.writes == [.image] && stand.panel == nil)
    }

    @Test func 按钮增减时焦点不丢_有焦点的那个被撤走后按键仍有效() async throws {
        let stand = Stand(Crowd.self), task = try await stand.open()
        stand.tab(to: "save")
        try await stand.bench.runtime.disable(["test.crowd"])
        #expect(stand.focused == "save")
        try stand.bench.runtime.enable(["test.crowd"])
        #expect(stand.focused == "save")
        stand.tab(back: true); stand.tab(back: true)
        #expect(stand.focused == "crowd.6")
        try await stand.bench.runtime.disable(["test.crowd"])
        #expect(stand.focused == nil)
        stand.tab()
        #expect(stand.focused == "save")
        await stand.finish(task)
        #expect(await task.value == .failure(.cancelled))
    }

    /// 进行中时工具栏整条换掉，焦点不能就此丢了。
    @Test func 进行中只剩取消_没成时工具栏与焦点都回来() async throws {
        let stand = Stand(Crowd.self), task = try await stand.open(), gate = Gate()
        stand.tab(to: "crowd.6")
        let before = try #require(stand.panel?.overlay.toolbar?.frame), all = stand.ids
        Crowd.script.perform = { _, _ throws(ActionError) in await gate.wait(); throw .failed(.internalError, "模拟失败") }
        try stand.click("crowd.6")
        #expect(await eventually { stand.bar?.status == .working("正在处理") } && stand.ids == ["cancel"])
        stand.panel?.contentView?.layoutSubtreeIfNeeded()
        #expect(stand.panel?.overlay.toolbar?.frame == before && stand.focused == nil && shownName(stand) == nil)   // 位置与大小都不跳
        gate.open()
        #expect(await eventually { stand.bar?.status == .failed("没有完成「钉住」：模拟失败", again: .handoff("crowd.6", mayAsk: false)) })
        #expect(stand.focused == "crowd.6" && stand.ids == all + ["again", "dismiss"])
        await stand.finish(task)
    }

    // MARK: 失败原因

    @Test func 失败浮条在工具栏下方_工具栏还在_不出屏_不盖住选区_按钮进Tab轮转() async throws {
        let stand = Stand(Crowd.self), task = try await stand.open()
        stand.tab()
        let before = try #require(stand.panel?.overlay.toolbar?.frame)
        stand.bench.clipboard.error = .failed(.clipboard, "没能写入剪贴板，请重试。" + String(repeating: "这句话很长。", count: 6))
        stand.press(36, "\r")
        #expect(await eventually { stand.bar?.status != nil })
        let all = stand.ids
        #expect(all.suffix(2) == ["again", "dismiss"] && all.dropLast(2) == Crowd.ids + ["cancel", "copy"])
        let view = try #require(stand.panel?.overlay)
        view.layoutSubtreeIfNeeded()
        let after = try #require(view.toolbar?.frame), chosen = CGRect(x: 250, y: 125, width: 500, height: 250)
        let bars = stand.bar!.subviews.filter { $0 is FloatingBar }.map { view.convert($0.bounds, from: $0) }
        #expect(bars.count == 2 && bars[0].size == before.size && bars[1].minY == bars[0].maxY + 10 && bars[1].minX == bars[0].minX && bars[1].height >= 44)
        let button = stand.buttons[0], ring = try #require(view.toolbar?.layer?.sublayers?.lazy.compactMap { $0 as? CAShapeLayer }.first { $0.zPosition == 1 }?.path?.boundingBox)
        #expect(ring.insetBy(dx: 2, dy: 2).contains(view.toolbar!.convert(button.bounds, from: button).insetBy(dx: 2, dy: 2)) && ring.height < 60)   // 焦点框跟着按钮走
        #expect(after.height > before.height + 20 && view.bounds.contains(after) && !after.intersects(chosen))
        var visited: [String] = []
        for _ in 1..<all.count { stand.tab(); visited.append(stand.focused ?? "无") }
        #expect(visited == Array(all.dropFirst()))
        stand.tab()
        #expect(stand.focused == nil)
        stand.bench.clipboard.error = nil
        stand.press(36, "\r")
        _ = try await task.value.get()
        #expect(stand.bench.clipboard.writes == [.image] && stand.panel == nil)
    }

    // MARK: 换窗口

    /// 两扇窗口，指针停在 11 号上。
    private func windows(_ stand: Stand) async throws -> Task<Result<Content, ActionError>, Never> {
        stand.capture.set { $0.windows = [.init(window: .init(number: 11, processID: 1), frame: CGRect(x: 800, y: 300, width: 500, height: 400)),
                                          .init(window: .init(number: 12, processID: 1), frame: CGRect(x: 100, y: 100, width: 400, height: 300))] }
        let task = try stand.bench.router.start(Invocation(action: "capture.shot.window", source: .hotkey))
        try #require(await eventually { stand.panel != nil })
        return task
    }
    /// 方向键移到 12 号，空格选定。
    private func pickNext(_ stand: Stand) async {
        stand.press(124, "\u{f703}"); stand.press(49, " ")
        #expect(await eventually { stand.capture.now.captured.last == .window(.init(number: 12, processID: 1)) })
        stand.panel?.contentView?.layoutSubtreeIfNeeded()
        #expect(stand.panel?.overlay.toolbar?.isHidden == false)
    }

    /// 先撤下目标、后抛失败：原因不能写给已经不在的窗口，更不能带到下一扇上。
    @Test func 采集途中窗口关闭_重新选定后没有旧原因() async throws {
        let stand = Stand(), task = try await windows(stand), gate = Gate()
        stand.capture.set { $0.gate = gate }
        stand.press(36, "\r")
        #expect(await eventually { gate.arrivals == 1 && stand.bar?.isBusy == true })
        var said: [String] = []
        stand.bar?.announce = { said.append($0) }
        stand.capture.set { $0.gate = nil; $0.closed = [11] }
        gate.open()
        #expect(await eventually { stand.panel?.overlay.scene.hint == ActiveSelection.Hint.windowClosed.text && stand.bar?.isBusy == false })
        #expect(stand.bar?.status == nil)
        await pickNext(stand)
        #expect(stand.bar?.status == nil && said.isEmpty)                // 旁白也不能读出旧原因
        stand.press(36, "\r")
        _ = try await task.value.get()
        #expect(stand.bench.clipboard.writes == [.image])
    }

    @Test func 采集失败后改选别的窗口_旧原因撤下() async throws {
        let stand = Stand(), task = try await windows(stand)
        stand.capture.set { $0.error = .failed(.capture, "没能截到窗口甲") }
        stand.press(36, "\r")
        #expect(await eventually { stand.bar?.status == .failed("没截到这个窗口", again: .retake(.none)) })
        stand.capture.set { $0.error = nil }
        try await Task.sleep(for: .milliseconds(300))
        #expect(stand.bar?.status != nil)                                // 没换窗口就一直留着
        await pickNext(stand)
        #expect(await eventually { stand.bar?.status == nil })
        await stand.finish(task)
    }

    /// 截到了却没写进去，不怪窗口，照常重试。
    @Test func 窗口截到了但没复制成_主按钮仍是重试() async throws {
        let stand = Stand(), task = try await windows(stand)
        stand.bench.clipboard.error = .failed(.clipboard, "模拟失败")
        stand.press(36, "\r")
        #expect(await eventually { stand.bar?.status == .failed("没有复制：模拟失败", again: .copy) })
        stand.bench.clipboard.error = nil
        try stand.click("again")
        #expect(await eventually { stand.bench.clipboard.writes == [.image] && stand.panel == nil })
        await stand.finish(task)   // 若误成「重新选」，选区还开着，不收会让后面的用例一直等
    }

    @Test func 采集途中改选别的窗口_不显示上一扇的失败() async throws {
        let stand = Stand(), task = try await windows(stand), gate = Gate()
        stand.capture.set { $0.gate = gate }
        stand.press(36, "\r")
        #expect(await eventually { gate.arrivals == 1 && stand.bar?.isBusy == true })
        stand.capture.set { $0.gate = nil }
        var said: [String] = []
        stand.bar?.announce = { said.append($0) }
        await pickNext(stand)
        gate.open()
        #expect(await eventually { stand.bar?.isBusy == false } && stand.bar?.status == nil && said.isEmpty)
        await stand.finish(task)
    }

    // MARK: 让开、再次触发与延时

    @Test func 保存面板期间选区层收起_取消后带着键盘回来() async throws {
        let stand = Stand(), task = try await stand.open(), gate = Gate()
        stand.bench.files.panel = gate; stand.bench.files.error = .cancelled
        try stand.click("save")
        #expect(await eventually { gate.arrivals == 1 } && stand.panel == nil)
        _ = try await stand.bench.run("capture.shot.region", from: .hotkey)
        #expect(stand.panel == nil)                                      // 再按一次截图键也不会压住面板
        gate.open()
        #expect(await eventually { stand.panel?.isKeyWindow == true } && stand.bar != nil)
        await stand.finish(task)
    }

    @Test func 键盘被别的窗口抢走后_再按截图键回到选区() async throws {
        let stand = Stand(), task = try await stand.open()
        let other = OverlayPanel(screen: SelectionScreen(display: .init(id: 2, uuid: "别的", pixelWidth: 40, pixelHeight: 40, scale: 2), frame: CGRect(x: 0, y: 0, width: 20, height: 20)), picture: nil)
        other.makeKeyAndOrderFront(nil)
        defer { other.dismiss() }
        let mine = try #require(NSApp.windows.lazy.compactMap { $0 as? OverlayPanel }.first { $0 !== other && $0.isVisible })
        #expect(!mine.isKeyWindow)
        _ = try await stand.bench.run("capture.shot.region", from: .hotkey)
        #expect(mine.isKeyWindow && stand.capture.now.captured.count == 1)   // 没有重新采集
        mine.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: mine.windowNumber, context: nil,
                                        characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        #expect(await task.value == .failure(.cancelled))
    }

    /// 按错模式多半发生在还没选定时，工具栏不在，话要写在选区层上（CAP-01）。
    @Test func 还没选定时触发另一种模式_屏幕上有文字_选好后不留旧话() async throws {
        let note = "先完成这次截图"
        let stand = Stand(), task = try stand.bench.router.start(Invocation(action: "capture.shot.region", source: .hotkey))
        try #require(await eventually { stand.panel != nil })
        var said: [String] = []
        try #require(stand.bench.instance(ShotComponent.self)).remind = { said.append($0) }
        _ = try await stand.bench.run("capture.shot.region", from: .hotkey)   // 同一种模式就是回到选区，不必提醒
        #expect(said.isEmpty && stand.panel?.overlay.scene.notice == nil)
        await #expect(throws: ActionError.cancelled) { try await stand.bench.run("capture.shot.window", from: .hotkey) }
        #expect(stand.panel?.overlay.scene.notice == note && stand.panel?.isKeyWindow == true && stand.capture.now.captured.count == 1)
        #expect(stand.said.filter { $0 == note }.count == 1 && said.isEmpty)                      // 只念一次
        stand.press(49, " ")
        #expect(await eventually { stand.bar != nil } && stand.bar?.status == nil && stand.panel?.overlay.scene.notice == nil)
        await #expect(throws: ActionError.cancelled) { try await stand.bench.run("capture.shot.window", from: .hotkey) }
        #expect(stand.bar?.status == .notice(note) && stand.panel?.overlay.scene.notice == nil && said.isEmpty)   // 工具栏在，就写在那里
        await stand.finish(task)
    }

    @Test func 延时重拍_先收起选区再倒计时_到点才采集_倒计时可取消() async throws {
        let stand = Stand(), task = try await stand.open()
        try stand.click("retake3")
        #expect(await eventually { stand.countdown != nil } && stand.panel == nil && stand.capture.now.captured.count == 1)
        _ = try await stand.bench.run("capture.shot.region", from: .hotkey)   // 倒计时中再按不另开、不打断
        #expect(stand.countdown != nil)
        var said: [String] = []
        try #require(stand.bench.instance(ShotComponent.self)).remind = { said.append($0) }
        await #expect(throws: ActionError.cancelled) { try await stand.bench.run("capture.shot.window", from: .hotkey) }
        #expect(said.count == 1 && stand.countdown != nil)                    // 屏幕上由倒计时小窗说明，另有提示音与旁白
        for index in 0..<4 {
            #expect(await eventually { stand.ticks.count == index + 1 } && stand.capture.now.captured.count == 1)
            stand.ticks[index].open()
        }
        #expect(await eventually { stand.panel != nil } && stand.capture.now.captured.count == 2)
        stand.press(49, " ")
        #expect(await eventually { stand.bar != nil })
        try stand.click("retake5")
        #expect(await eventually { stand.countdown != nil })
        stand.press(53, "\u{1b}")
        #expect(await task.value == .failure(.cancelled))
        #expect(stand.countdown == nil && stand.panel == nil && stand.capture.now.captured.count == 2 && stand.bench.clipboard.writes.isEmpty && stand.bench.ledger.entries().isEmpty)
    }

}

@MainActor @Test func 自定义截图工具栏保留关闭项和新增项() throws {
    let preferences = MemoryPreferences()
    let saved = ToolbarArrangement(order: ["retake5", "missing", "save", "retake5"], hidden: ["retake3"])
    try preferences.save(saved)
    let layout = ToolbarArrangement.load(preferences)
    #expect(layout.sorted([Shot.save] + Shot.retakes).map(\.id) == ["retake5", "save", "retake3"])
    #expect(layout.sorted(Shot.retakes).map(\.id) == ["retake5", "retake3"])
    #expect(layout.hidden == ["retake3"])
    preferences.data = Data()
    #expect(ToolbarArrangement.load(preferences) == ToolbarArrangement())
}

@MainActor @Test func 自定义截图工具栏在窄屏仍可取消和复制() throws {
    _ = NSApplication.shared
    let layout = ToolbarArrangement(order: ["copy", "retake5", "cancel", "save", "retake3"], hidden: ["save", "copy"])
    let bar = ShotToolbar(retakes: Shot.retakes, layout: layout) { _ in }
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
    window.contentView?.addSubview(bar)
    func buttons(_ view: NSView) -> [ToolButton] {
        if let button = view as? ToolButton { return [button] }
        return view.subviews.flatMap(buttons)
    }
    func row() throws -> [String] {
        let button = try #require(buttons(bar).first { $0.identifier?.rawValue == "copy" })
        let stack = try #require(button.enclosingRow)
        return stack.views.compactMap { $0.identifier?.rawValue }
    }
    bar.tools = [Shot.save]
    #expect(try row() == ["copy", "retake5", "cancel", "retake3", "more"])
    window.setContentSize(CGSize(width: 200, height: 400))
    bar.lit = "test"
    let names = try row()
    #expect(names.contains("copy") && names.contains("cancel") && !names.contains("save"))
    let more = try #require(buttons(bar).first { $0.identifier?.rawValue == "more" })
    #expect(more.menu?.items.contains { $0.identifier?.rawValue == "save" } == true)
}
