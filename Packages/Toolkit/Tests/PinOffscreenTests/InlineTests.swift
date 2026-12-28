import AppKit
@testable import CapturePin
import Contracts
import Look
import Testing
import ToolkitTestSupport

/// 扮演编辑：既能在贴图上直接画，也能从菜单另开一扇窗。
@MainActor final class Marker: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.marker", title: "编辑", enabledByDefault: true, actions: [
        ActionDescriptor(id: "marker.open", title: "编辑", symbol: "pencil", accepts: [.image], entries: [.pinMenu], entryTitles: [.pinMenu: "在窗口中编辑"]),
        ActionDescriptor(id: "marker.inline", title: "编辑", symbol: "pencil", accepts: [.image], produces: [.image], entries: [.pinInline]),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
/// 画布的替身，从不上屏：只有一个点大、全透明，要它露面也不理会。
final class Cover: NSWindow {
    let outcomes: AsyncStream<CGImage?>
    private let outcome: AsyncStream<CGImage?>.Continuation
    /// 贴图要它完成时做什么。
    var onClose: () -> Void = {}
    var isKey = false
    private(set) var closes = 0
    /// 收起那一刻别的窗口能不能接键盘。
    var onLeave: () -> Void = {}
    init() {
        (outcomes, outcome) = AsyncStream.makeStream()
        super.init(contentRect: CGRect(x: 0, y: 0, width: 1, height: 1), styleMask: .borderless, backing: .buffered, defer: true)
        isReleasedWhenClosed = false; alphaValue = 0
    }
    override var isKeyWindow: Bool { isKey }
    override func order(_ place: NSWindow.OrderingMode, relativeTo other: Int) {}
    override func orderOut(_ sender: Any?) { onLeave(); isKey = false }
    override func performClose(_ sender: Any?) { closes += 1; onClose() }
    /// 点「完成」。nil 是没有标注。
    func finish(_ picture: CGImage?) { outcome.yield(picture) }
}

/// 拉着幕布，贴图不上屏幕；画布是替身。
@MainActor @Suite(.serialized) final class 贴图上直接编辑 {
    let bench = Bench(plugin: "capture", PinComponent.self, Marker.self)
    private let lift: @MainActor () -> Void, component: PinComponent
    private var calls: [Invocation] = [], covers: [Cover] = [], failure: ActionError?
    private var screens = [PinScreen(id: 1, scale: 2, frame: CGRect(x: 0, y: 0, width: 800, height: 600), visible: CGRect(x: 0, y: 0, width: 800, height: 600)),
                           PinScreen(id: 2, scale: 1, frame: CGRect(x: 800, y: 0, width: 800, height: 600), visible: CGRect(x: 800, y: 0, width: 800, height: 600))]

    init() throws {
        _ = NSApplication.shared
        lift = bench.curtain.draw()
        Marker.script = Script()
        _ = try bench.runtime.activate("capture.pin")
        component = try #require(bench.instance(PinComponent.self))
        component.environment = PinEnvironment(screens: { [unowned self] in screens }, pointer: { CGPoint(x: -9, y: -9) }, isPressed: { false }, toFront: {})
        Marker.script.perform = { [unowned self] call, owner throws(ActionError) in try await cover(call, owner) }
    }
    private func cover(_ call: Invocation, _ owner: Owner) async throws(ActionError) -> Content {
        calls.append(call)
        guard case .image(let given) = call.input else { throw .notAccepted }
        given.release()
        if call.action == "marker.open" { return .empty }
        if let failure { throw failure }
        guard let host = component.pins.first(where: { $0.panel.isEditing && $0.panel.cover == nil }) else { throw .stale }
        let cover = Cover()
        covers.append(cover)
        host.panel.addChildWindow(cover, ordered: .above)
        defer { host.panel.removeChildWindow(cover); cover.orderOut(nil) }   // 编辑组件也是先摘下再收
        for await picture in cover.outcomes {
            guard let picture else { throw .cancelled }
            return .image(try ImageRef(copying: picture, scale: 2, owner: owner))
        }
        throw .cancelled
    }

    /// 200×100 像素，2 倍。
    private func pin() async throws -> PinComponent.Pin {
        let image = try ImageRef(copying: TestImage.make(), scale: 2, owner: bench.ledger.host)
        defer { image.release() }
        try await bench.run("capture.pin.pin", from: .intake, input: .image(image))
        return try #require(component.pins.last)
    }
    private static func painted(_ width: Int = 200, _ height: Int = 100) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }
    private let blue: [UInt8] = [0, 0, 255, 255]
    private func corner(_ pin: PinComponent.Pin) throws -> [UInt8] {
        guard case .image(let image) = pin.content else { throw ActionError.notAccepted }
        return TestImage.pixel(try image.cgImage(), 0, 0)
    }
    private func buttons(_ pin: PinComponent.Pin) -> [FloatingBarButton] { component.tools(for: pin).flatMap(\.self).compactMap { $0 as? FloatingBarButton } }
    private func names(_ pin: PinComponent.Pin) -> [String] { buttons(pin).compactMap { $0.cell?.accessibilityLabel() } }
    private func press(_ name: String, _ pin: PinComponent.Pin) throws {
        let button = try #require(buttons(pin).first { $0.cell?.accessibilityLabel() == name })
        button.sendAction(button.action, to: button.target)
    }
    /// 点铅笔，等画布盖上。
    private func edit(_ pin: PinComponent.Pin) async throws -> Cover {
        let count = covers.count
        try press("编辑", pin)
        try #require(await eventually { covers.count == count + 1 })
        return covers[count]
    }
    private func close() async throws {
        component.pins.forEach(component.close)
        #expect(await eventually { bench.ledger.entries().isEmpty })
        #expect(bench.events.observerCount == 0)
        lift()
    }

    @Test func 铅笔走直接编辑_菜单里叫在窗口中编辑_编辑关掉后铅笔没了_其余都在() async throws {
        let pin = try await pin()
        func menu() -> [String] { pin.panel.fill().filter { !$0.isSeparatorItem && !$0.isHidden }.map(\.title) }
        #expect(names(pin) == ["不透明度", "编辑", "复制", "更多", "关闭"])
        #expect(menu() == ["复制", "保存…", "在窗口中编辑", "原尺寸", "不透明度", "鼠标穿透", "隐藏全部贴图", "关闭"])
        let item = try #require(pin.panel.fill().first { $0.title == "在窗口中编辑" })
        _ = try #require(item.target).perform(item.action, with: item)
        #expect(await eventually { calls.map(\.source) == [.pinMenu] } && !pin.panel.isEditing)

        let cover = try await edit(pin), call = try #require(calls.last)
        guard case .window(let window) = call.target else { Issue.record("要带上贴图窗口"); return }
        #expect(call.action == "marker.inline" && call.source == .pinInline && window.processID == getpid() && pin.panel.cover === cover)
        cover.finish(nil)
        #expect(await eventually { !pin.panel.isEditing })

        try await bench.runtime.disable(["test.marker"])
        #expect(names(pin) == ["不透明度", "复制", "更多", "关闭"] && !menu().contains { $0.contains("编辑") } && menu().contains("保存…"))
        #expect(!pin.panel.onOpen())                                              // 双击也没有别的可做
        try await close()
    }
    @Test func 完成后原地换图_窗口编号位置倍数不透明度都不变_旧图当场放掉() async throws {
        let other = try await pin(), pin = try await pin(), panel = pin.panel, id = pin.source.current
        guard case .image(let old) = pin.content else { return }
        panel.setZoom(1.5); panel.alphaValue = 0.4
        try await component.unsaved.first { $0.id == id }?.save()
        #expect(pin.isSaved && component.unsaved.count == 1)
        let frame = panel.frame, small = try #require(component.unsaved.first?.thumbnail)
        // 前后次序：点铅笔的那张提到最前。
        let first = try await edit(other); first.finish(nil)
        #expect(await eventually { !other.panel.isEditing } && component.pins.last === other)

        let cover = try await edit(pin)
        #expect(component.pins.last === pin && panel.alphaValue == 1 && other.panel.alphaValue == 1)
        cover.finish(Self.painted())
        #expect(await eventually { !panel.isEditing })
        #expect(pin.panel === panel && pin.number == 2 && panel.frame == frame && panel.zoom == 1.5 && abs(panel.alphaValue - 0.4) < 0.001)
        #expect(try corner(pin) == blue && (try? old.cgImage()) == nil && pin.source.current != id)
        #expect(await eventually { bench.ledger.entries().flatMap(\.holders).map(\.component) == ["capture.pin", "capture.pin"] })
        guard case .image(let new) = pin.content, case .image(let view) = (panel.contentView as? PinBoard)?.body else { return }
        let shown = try new.cgImage()
        #expect(view.layer?.contents as AnyObject? === shown)            // 显示的当场就是新图
        let item = try #require(component.unsaved.first { $0.id == pin.source.current }), thumbnail = try #require(item.thumbnail)
        #expect(!pin.isSaved && item.detail == "钉在最前" && TestImage.pixel(thumbnail, 0, 0) == blue && TestImage.pixel(small, 0, 0) != blue)
        try await item.save()
        #expect(pin.isSaved && bench.files.saved.last.map { TestImage.pixel($0, 0, 0) } == blue)
        try await close()
    }
    @Test func 没画就完成_还是同一份图_存没存过也不变() async throws {
        for isSaved in [false, true] {
            let pin = try await pin(), id = pin.source.current
            if isSaved { try await component.unsaved[0].save() }
            guard case .image(let old) = pin.content else { return }
            pin.panel.alphaValue = 0.6
            try await edit(pin).finish(nil)
            #expect(await eventually { !pin.panel.isEditing })
            guard case .image(let now) = pin.content else { return }
            #expect(now === old && (try? now.cgImage()) != nil && pin.source.current == id && pin.isSaved == isSaved && component.unsaved.count == (isSaved ? 0 : 1) && abs(pin.panel.alphaValue - 0.6) < 0.001)
            component.close(pin)
        }
        try await close()
    }

    @Test func 双击也进编辑_连点只开一层_编辑中贴图自己的操作都停用() async throws {
        let pin = try await pin(), board = try #require(pin.panel.contentView as? PinBoard)
        pin.panel.setThrough(true)
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 50, y: 25), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 2, pressure: 1))
        #expect(board.menu(for: click) != nil && pin.panel.canBecomeKey)
        board.mouseDown(with: click); board.mouseDown(with: click); try press("编辑", pin)
        #expect(await eventually { covers.count == 1 })
        try await Task.sleep(for: .milliseconds(20))
        #expect(covers.count == 1 && calls.count == 1)

        let frame = pin.panel.frame
        func key(_ code: UInt16, _ text: String, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        }
        #expect(board.menu(for: click) == nil && !pin.panel.canBecomeKey)
        #expect(!pin.panel.performKeyEquivalent(with: key(24, "=", .command)) && !pin.panel.performKeyEquivalent(with: key(8, "c", .command)))
        pin.panel.keyDown(with: key(124, "\u{F703}")); board.magnify(with: Spread())
        #expect(pin.panel.zoom == 1 && pin.panel.frame == frame && bench.clipboard.writes.isEmpty)
        #expect(pin.panel.childWindows?.contains { $0 is PinSidePanel } != true)   // 虚线框和「取消穿透」也让开

        covers[0].finish(nil)
        #expect(await eventually { !pin.panel.isEditing } && pin.panel.canBecomeKey && pin.panel.isThrough && board.menu(for: click) != nil)
        pin.panel.setThrough(false); board.magnify(with: Spread())
        #expect(pin.panel.zoom > 1)

        try await bench.run("capture.pin.pin", from: .intake, input: .text("文字"))
        #expect(!component.pins[1].panel.onOpen())
        try await close()
    }
    @Test func 开不了画布或交回的不对_贴图原样() async throws {
        let pin = try await pin(), id = pin.source.current
        pin.panel.alphaValue = 0.5
        failure = .stale
        try press("编辑", pin)
        #expect(pin.panel.isEditing)
        #expect(await eventually { !pin.panel.isEditing } && pin.panel.alphaValue == 0.5)
        failure = nil
        try await edit(pin).finish(Self.painted(100, 100))                         // 大小不同，换上会拉伸
        #expect(await eventually { !pin.panel.isEditing } && pin.source.current == id)
        #expect(try corner(pin) != blue)
        try await close()
    }
    /// 系统收起正拿着键盘的窗口时，会挑下一扇能接的。摘下时收一次，编辑组件自己再收一次，两次都不能接。
    @Test func 画布收起或藏起时_别的贴图都不接键盘() async throws {
        let other = try await pin(), pin = try await pin(), cover = try await edit(pin)
        cover.isKey = true
        var asked: [Bool] = []
        cover.onLeave = { asked += [other.panel.canBecomeKey, pin.panel.canBecomeKey] }
        cover.finish(nil)
        #expect(await eventually { !pin.panel.isEditing })
        #expect(asked == [false, false, false, false])
        #expect(await eventually { other.panel.canBecomeKey && pin.panel.canBecomeKey })   // 只管这一轮
        try await close()
    }

    /// 编辑中指针进出收得不全：以为还指着、工具条却已去了别的贴图。做完要重报，工具条才回得来。
    @Test(arguments: [true, false]) func 完成时按现在指没指着重报一遍(_ wasHovered: Bool) async throws {
        let pin = try await pin(), board = try #require(pin.panel.contentView as? PinBoard)
        var told: [Bool] = []
        for isPointed in [true, false] {
            pin.panel.beginEditing()
            board.isHovered = wasHovered
            told = []; pin.panel.onHover = { told.append($0) }
            pin.panel.endEditing(isPointed: isPointed)
            #expect(board.isHovered == isPointed)
            #expect(told.last == (isPointed || wasHovered ? isPointed : nil))
        }
        try await close()
    }

    // MARK: 状态表

    @Test func 编辑中关贴图_先完成换好图_再关() async throws {
        let pin = try await pin(), cover = try await edit(pin)
        var swapped = false
        cover.onClose = { [unowned cover] in cover.finish(Self.painted()) }
        let watch = bench.router.changes.observe { [blue, unowned self] in if (try? corner(pin)) == blue { swapped = true } }; defer { watch.cancel() }
        pin.panel.performClose(nil)                                                // ⌘W 从画布转告过来也是这一句
        #expect(await eventually { component.pins.isEmpty } && cover.closes == 1 && swapped)
        try await close()
    }
    @Test func 编辑中关闭全部贴图_先完成_再照常询问() async throws {
        let pin = try await pin(), cover = try await edit(pin)
        cover.onClose = { [unowned cover] in cover.finish(Self.painted()) }
        var asked: [[UInt8]] = []
        bench.runtime.askUnsaved = { items in asked = items.compactMap { $0.item.thumbnail.map { TestImage.pixel($0, 0, 0) } }; return nil }
        await #expect(throws: ActionError.cancelled) { try await bench.run("capture.pin.closeAll") }
        #expect(asked == [blue] && component.pins.count == 1 && !pin.panel.isEditing)     // 问的已经是画好的；取消就留着
        #expect(try corner(pin) == blue)
        bench.answer(.discard)
        try await bench.run("capture.pin.closeAll")
        #expect(component.pins.isEmpty)
        try await close()
    }
    /// 画布留着并说明原因，这边等不到结果。
    @Test func 完成时合成失败_贴图不关_标注不丢_之后完成也不会突然关掉() async throws {
        component.patience = .milliseconds(30)
        let pin = try await pin()
        try await component.unsaved[0].save()
        let cover = try await edit(pin)
        pin.panel.performClose(nil)
        await #expect(throws: ActionError.failed(.image, "没有完成，再试一次")) { try await bench.run("capture.pin.closeAll") }
        await #expect(throws: ActionError.failed(.image, "没有完成，再试一次")) { try await component.unsaved[0].save() }
        #expect(cover.closes == 3 && component.pins.count == 1 && pin.panel.isEditing && pin.panel.cover === cover)
        cover.finish(Self.painted())
        #expect(await eventually { !pin.panel.isEditing })
        try await Task.sleep(for: .milliseconds(40))
        #expect(component.pins.count == 1 && !pin.isSaved)
        #expect(try corner(pin) == blue)
        try await close()
    }
    @Test func 编辑中锁屏或隐藏全部_画布不收_回来接着编辑() async throws {
        let pin = try await pin(), cover = try await edit(pin)
        try await bench.run("capture.pin.hideAll"); bench.events.send(.locked)
        #expect(pin.hidden && pin.hiddenByLock && pin.panel.isEditing)
        try await bench.run("capture.pin.restoreAll")
        #expect(!pin.hidden && pin.panel.isEditing && pin.panel.cover === cover && cover.closes == 0)
        bench.events.send(.locked)                                                 // 藏着时也能完成
        cover.finish(Self.painted())
        #expect(await eventually { !pin.panel.isEditing } && pin.hiddenByLock)
        #expect(try corner(pin) == blue)
        try await close()
    }
    @Test func 编辑中外接屏断开_先完成再收回来_还够得着的不打断() async throws {
        let near = try await pin(), far = try await pin()
        near.panel.setFrameOrigin(CGPoint(x: 100, y: 100)); far.panel.setFrameOrigin(CGPoint(x: 1200, y: 300))
        let kept = try await edit(near), gone = try await edit(far)
        var place: CGPoint?
        gone.onClose = { [unowned gone] in place = far.panel.frame.origin; gone.finish(Self.painted()) }
        screens.removeLast()
        bench.events.send(.displaysChanged)
        #expect(await eventually { screens[0].visible.contains(far.panel.frame) } && !far.panel.isEditing)
        #expect(gone.closes == 1 && place == CGPoint(x: 1200, y: 300))              // 换好图才挪
        #expect(try corner(far) == blue)
        #expect(kept.closes == 0 && near.panel.isEditing && near.panel.frame.origin == CGPoint(x: 100, y: 100))
        kept.finish(nil)
        #expect(await eventually { !near.panel.isEditing })
        try await close()
    }
    @Test func 编辑中关闭编辑组件_贴图留着_恢复原样() async throws {
        let pin = try await pin(); pin.panel.alphaValue = 0.5
        _ = try await edit(pin)
        try await bench.runtime.disable(["test.marker"])
        #expect(await eventually { !pin.panel.isEditing } && component.pins.count == 1 && pin.panel.alphaValue == 0.5 && names(pin) == ["不透明度", "复制", "更多", "关闭"])
        try await close()
    }
    /// 存过的也要问：画布里可能有标注，只关贴图时没有别人替它说。
    @Test(arguments: [true, false]) func 编辑中关闭贴图组件_选保存就先完成再存_没画的不多存(_ isMarked: Bool) async throws {
        let pin = try await pin()
        try await component.unsaved[0].save()
        let cover = try await edit(pin)
        #expect(component.unsaved.map(\.detail) == ["编辑中"])
        cover.onClose = { [unowned cover] in cover.finish(isMarked ? Self.painted() : nil) }
        bench.answer(nil)
        await #expect(throws: ActionError.cancelled) { try await bench.runtime.disable(["capture.pin"]) }
        #expect(cover.closes == 0 && pin.panel.isEditing)                          // 反悔就接着画
        bench.answer(.save)
        try await bench.runtime.disable(["capture.pin"])
        #expect(cover.closes == 1 && bench.files.saved.count == (isMarked ? 2 : 1) && component.pins.isEmpty)
        #expect((bench.files.saved.last.map { TestImage.pixel($0, 0, 0) } == blue) == isMarked)
        #expect(await eventually { bench.ledger.entries().isEmpty })
        lift()
    }
    @Test func 编辑中关闭贴图组件_选放弃_一样都不留() async throws {
        let pin = try await pin(), cover = try await edit(pin)
        bench.answer(.discard)
        try await bench.runtime.disable(["capture.pin"])
        #expect(component.pins.isEmpty && bench.files.saved.isEmpty)
        cover.finish(Self.painted())                                               // 迟到的结果没有人要
        #expect(await eventually { bench.ledger.entries().isEmpty })
        lift()
    }
    @Test func 存到一半换了图_不算存过() async throws {
        let pin = try await pin(), gate = Gate()
        bench.files.panel = gate
        let saving = Task { [component] in try? await component.unsaved[0].save() }
        #expect(await eventually { gate.arrivals == 1 })
        try await edit(pin).finish(Self.painted())
        #expect(await eventually { !pin.panel.isEditing })
        gate.open(); await saving.value
        #expect(bench.files.saved.count == 1 && !pin.isSaved && component.unsaved.count == 1)
        try await close()
    }
}
/// 触控板捏合。系统没有公开的构造方法。
private final class Spread: NSEvent { override var magnification: CGFloat { 0.2 } }
