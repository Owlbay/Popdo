import AppKit
@testable import CapturePin
import Contracts
import Look
import Testing
import ToolkitTestSupport

/// 扮演编辑器或 OCR：可以从贴图菜单接手，也可以把图交过去钉住。
@MainActor final class Peer: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.peer", title: "编辑", enabledByDefault: true, actions: [
        ActionDescriptor(id: "peer.edit", title: "再次编辑", symbol: "pencil", accepts: [.image], entries: [.pinMenu, .intake]),
        ActionDescriptor(id: "peer.go", title: "处理"),
    ], optional: [Capability.handoff.id])
    let runner: ScriptRunner, handoff: any ActionHandoff
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script); handoff = try context.service(.handoff) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
/// 扮演能在贴图上直接画的编辑：盖一扇真的浮窗，等测试说完成。多数用例不需要它，用 `Table(drawing: true)` 才有。
@MainActor final class Painter: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.painter", title: "直接编辑", enabledByDefault: true, actions: [
        ActionDescriptor(id: "painter.draw", title: "编辑", symbol: "pencil", accepts: [.image], produces: [.image], entries: [.pinInline]),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
/// 盖在贴图上的画布，挂法与收法照编辑组件。
final class Sheet: NSPanel {
    let done = Gate()
    /// 交回什么；nil 是没有标注。
    var picture: CGImage?
    init(over host: NSWindow) {
        super.init(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .floating; isReleasedWhenClosed = false; hidesOnDeactivate = false; animationBehavior = .none; backgroundColor = .white
        host.addChildWindow(self, ordered: .above)
        makeKey()
    }
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func performClose(_ sender: Any?) { done.open() }
    func remove() { parent?.removeChildWindow(self); orderOut(nil); close() }
}
/// 剪贴板替身：读到什么、什么时候读到都由测试决定。
@MainActor final class Board: Clipboard {
    var content: (Owner) throws(ActionError) -> Content = { _ throws(ActionError) in throw .failed(.clipboard, "剪贴板里没有可用的图片或文字，请重新拷贝") }
    var gate: Gate?, owner: Owner!
    /// 写入时停在这里。
    var writing: () async -> Void = {}
    private(set) var reads: [Set<Content.Kind>] = [], writes: [Content] = []
    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content {
        reads.append(kinds)
        await gate?.wait()
        return try content(owner)
    }
    /// 与正式实现一样：先在后台编码，编码完才看是否已停用或取消。
    func write(_ content: Content) async throws(ActionError) {
        let hold = owner.ledger.hold(label: "编码图像", for: owner)
        defer { hold.release() }
        await writing()
        try owner.checkActive()
        if Task.isCancelled { throw .cancelled }
        if case .image(let image) = content { _ = try image.cgImage() }
        writes.append(content)
    }
}
/// 触控板捏合。系统没有公开的构造方法。
final class Pinch: NSEvent {
    private var amount: CGFloat = 0
    convenience init(_ amount: CGFloat) { self.init(); self.amount = amount }
    override var magnification: CGFloat { amount }
}

/// 真实的路由、运行时与浮窗，屏幕和指针是假的。窗口很小，只出现一瞬间。
@MainActor final class Table {
    let bench: Bench
    let left = PinScreen(id: 1, scale: 2, frame: CGRect(x: 60, y: 60, width: 600, height: 400), visible: CGRect(x: 60, y: 80, width: 600, height: 360))
    let right = PinScreen(id: 2, scale: 1, frame: CGRect(x: 660, y: 60, width: 500, height: 300), visible: CGRect(x: 660, y: 60, width: 500, height: 280))
    var screens: [PinScreen], pointer = CGPoint(x: 100, y: 100), isPressed = false
    let component: PinComponent

    init(clipboard: Board? = nil, drawing: Bool = false) throws {
        bench = drawing ? Bench(plugin: "capture", PinComponent.self, Peer.self, Painter.self) : Bench(plugin: "capture", PinComponent.self, Peer.self)
        if let clipboard { bench.capabilities.register(.clipboard) { clipboard.owner = $0; return clipboard } }
        _ = NSApplication.shared
        NSApp.windows.filter { $0 is PinPanel || $0 is PinSidePanel }.forEach { $0.close() }   // 上一个用例留下的，正式运行时由停用关掉
        Peer.script = Script(); Painter.script = Script()
        screens = [left, right]
        _ = try bench.runtime.activate("capture.pin")
        component = try #require(bench.instance(PinComponent.self))
        component.environment = PinEnvironment(screens: { [unowned self] in screens }, pointer: { [unowned self] in pointer }, isPressed: { [unowned self] in isPressed })
    }
    var pins: [PinComponent.Pin] { component.pins }
    var windows: [NSWindow] { NSApp.windows.filter { $0 is PinPanel && $0.isVisible } }
    var bar: PinBar { component.bar }
    /// 工具条上各按钮的名称。
    var tools: [String] { bar.isVisible ? Self.all(FloatingBarButton.self, in: bar.contentView!).compactMap { $0.cell?.accessibilityLabel() } : [] }
    func press(_ name: String) throws {
        try #require(Self.all(FloatingBarButton.self, in: bar.contentView!).first { $0.cell?.accessibilityLabel() == name }).press()
    }
    /// 开着的滑杆。
    var slider: NSSlider? { bar.isTuning ? Self.all(NSSlider.self, in: bar.contentView!).first : nil }
    /// 像用户那样把滑杆拖到某处。
    func slide(to percent: Double) throws { let slider = try #require(slider); slider.doubleValue = percent; slider.sendAction(slider.action, to: slider.target) }
    static func all<V: NSView>(_ type: V.Type, in view: NSView) -> [V] { (view as? V).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) } }
    /// 贴图的子窗口里还看得见的。
    var sides: [NSWindow] { NSApp.windows.filter { $0 is PinSidePanel && $0.isVisible } }
    /// 没有窗口、没有占用、没有监听。
    var isClean: Bool { pins.isEmpty && windows.isEmpty && sides.isEmpty && bench.ledger.entries().isEmpty && bench.events.observerCount == 0 }

    @discardableResult func pin(_ content: Content, at target: ScreenTarget? = nil) async throws -> PinComponent.Pin {
        try await bench.run("capture.pin.pin", from: .intake, input: content, target: target)
        content.release()
        return try #require(pins.last)
    }
    /// 200×100 像素，2 倍，即 100×50 点。
    @discardableResult func image(width: Int = 200, height: Int = 100, scale: CGFloat = 2, at target: ScreenTarget? = nil) async throws -> PinComponent.Pin {
        try await pin(.image(ImageRef(copying: TestImage.make(width: width, height: height), scale: scale, owner: bench.ledger.host)), at: target)
    }
    func display(_ screen: PinScreen) -> ScreenTarget.Display {
        .init(id: screen.id, uuid: "屏", pixelWidth: Int(screen.frame.width * screen.scale), pixelHeight: Int(screen.frame.height * screen.scale), scale: screen.scale)
    }
}
extension NSButton {
    /// 不用 `performClick`：它要跑一段事件循环，测试进程没有在跑的应用，会直接退出。
    func press() { sendAction(action, to: target) }
}
@MainActor extension PinComponent.Pin {
    func titles() -> [String] { panel.fill().filter { !$0.isSeparatorItem && !$0.isSectionHeader && !$0.isHidden }.map(\.title) }
    /// 角上的「取消穿透」按钮。
    var exit: FloatingBarButton? { panel.childWindows?.lazy.compactMap { $0.contentView as? FloatingBarButton }.first }
    var board: PinBoard { panel.contentView as! PinBoard }
    /// 图片视图与窗口一致，没有被裁掉。
    var showsWholeImage: Bool {
        board.layoutSubtreeIfNeeded()
        guard case .image(let view) = board.body else { return false }
        return abs(view.frame.width - panel.frame.width) < 1 && abs(view.frame.height - panel.frame.height) < 1
    }
    /// 按住 ⌘ 的触控板滚动。
    func scroll(_ delta: Int32) {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0)!
        event.flags = .maskCommand
        board.scrollWheel(with: NSEvent(cgEvent: event)!)
    }
    /// 点菜单里的一项。
    func choose(_ title: String, in items: [NSMenuItem]? = nil) throws {
        let all = items ?? panel.fill(), item = try #require(all.first { $0.title == title } ?? all.compactMap(\.submenu).flatMap(\.items).first { $0.title == title })
        #expect(item.isEnabled)
        _ = try #require(item.target).perform(item.action, with: item)
    }
    /// 真实按键，经窗口分发。
    @discardableResult func press(_ code: UInt16, _ characters: String = "", _ modifiers: NSEvent.ModifierFlags = []) -> Bool {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                     context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        if modifiers.contains(.command) { return panel.performKeyEquivalent(with: event) }
        panel.sendEvent(event)
        return true
    }
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
        panel.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    }
}
