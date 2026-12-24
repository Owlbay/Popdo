import AppKit
@testable import CaptureShot
import Contracts
import Look
@testable import Selection
import StillCapture
import Testing
import ToolkitTestSupport

/// 扮演识字、翻译：结果留在选区里。另有一个普通的收图动作作对照。
final class Reader: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.reader", title: "识字", enabledByDefault: true, actions: [
        ActionDescriptor(id: "reader.text", title: "识字", symbol: "text.viewfinder", accepts: [.image], followsSource: true, entries: [.selectionToolbar],
                         effects: [.sendsNetwork], placement: .init(.primary, 50), staysInSelection: true),
        ActionDescriptor(id: "reader.translate", title: "翻译", symbol: "character.bubble", accepts: [.image], followsSource: true, entries: [.selectionToolbar],
                         placement: .init(.primary, 60), staysInSelection: true),
        ActionDescriptor(id: "reader.permit", title: "代读", accepts: [.image], followsSource: true, entries: [.selectionToolbar], permissions: [.accessibility],
                         placement: .init(.more, 5), staysInSelection: true),
        ActionDescriptor(id: "reader.keep", title: "钉住", symbol: "pin", accepts: [.image], followsSource: true, entries: [.selectionToolbar], placement: .init(.primary, 70)),
    ], optional: [Capability.selectionAccessory.id])
    static var accessories: (any SelectionAccessories)?
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) {
        runner = ScriptRunner(context, Self.script)
        Self.accessories = try? context.service(.selectionAccessory)
    }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}

/// 接收方手里的一张卡，记下发生过什么。
@MainActor final class Holder {
    var slot: (any AccessorySlot)?
    var call: Invocation?
    private(set) var pressed = 0, ends = 0
    private var watch: Subscription?
    /// 卡撤掉时顺带做的事。
    var onEnd: () -> Void = {}
    func attach(_ card: NSView = card(), for call: Invocation) throws(ActionError) {
        self.call = call
        call.input.release()
        let slot = try Reader.accessories!.attach(card, for: call) { self.pressed += 1 }
        self.slot = slot
        watch = slot.ended.observe { self.ends += 1; self.onEnd() }
    }
}
@MainActor func card(_ width: CGFloat = 470, _ height: CGFloat = 122) -> NSView {
    let view = FloatingPlate()
    view.widthAnchor.constraint(equalToConstant: width).isActive = true
    view.heightAnchor.constraint(equalToConstant: height).isActive = true
    return view
}

/// 真的选区服务、选区层与截图组件，只有屏幕、画面是假的，窗口不上屏。
@MainActor final class Table {
    let bench: Bench, capture = FakeStillCapture(), holder = Holder()
    private(set) var center: SelectionCenter!
    private(set) var session: ActiveSelection?
    var closed: Set<CGWindowID> = []
    var screens: [SelectionScreen]

    init(width: CGFloat = 1000, height: CGFloat = 600, screens count: Int = 1) {
        _ = NSApplication.shared
        Reader.script = Script(); Reader.accessories = nil
        bench = Bench(ShotComponent.self, Reader.self)
        screens = (0..<count).map { index in
            SelectionScreen(display: .init(id: UInt32(index + 1), uuid: "假屏\(index)", pixelWidth: Int(width) * 2, pixelHeight: Int(height) * 2, scale: 2),
                            frame: CGRect(x: CGFloat(index) * width, y: 0, width: width, height: height))
        }
        center = SelectionCenter(capture: capture, curtain: bench.curtain, events: bench.events, environment: SelectionEnvironment(
            screens: { [unowned self] in self.screens }, pointer: { CGPoint(x: width / 2, y: height / 2) },
            isCurrent: { [unowned self] in
                switch $0 {
                case .window(let window): !closed.contains(window.number)
                case .display(let display), .region(_, let display): self.screens.contains { $0.display == display }
                }
            },
            sleep: { _ in }, windowCheck: .milliseconds(5), isUnseen: true, announce: { _ in }))
        bench.capabilities.register(.selection) { [unowned self] owner in Spy(center.service(for: owner)) { self.session = $0 } }
        bench.capabilities.register(.selectionAccessory) { [center] in center!.accessories(for: $0) }
        Reader.script.perform = { [holder] call, _ throws(ActionError) in try holder.attach(for: call); return .empty }
    }
    /// 顺手记下截图组件开出来的选区。
    private final class Spy: SelectionService {
        let real: any SelectionService, seen: (ActiveSelection) -> Void
        init(_ real: any SelectionService, _ seen: @escaping (ActiveSelection) -> Void) { self.real = real; self.seen = seen }
        func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession {
            let session = try await real.begin(options)
            seen(session as! ActiveSelection)
            return session
        }
    }

    func open(_ action: ActionID = "capture.shot.region") async throws -> Task<Result<Content, ActionError>, Never> {
        session = nil
        let task = try bench.router.start(Invocation(action: action, source: .hotkey))
        try #require(await eventually { container != nil })
        if action == "capture.shot.region" { select(CGRect(x: 100, y: 100, width: 470, height: 50)) }
        return task
    }
    var overlay: OverlayView? { session?.stages.first?.view }
    var container: ToolbarContainer? { session?.toolbar }
    /// 框选，坐标是点。已有选区时要避开它，否则是整体移动。
    func select(_ rect: CGRect) {
        overlay?.send(.down(CGPoint(x: rect.minX * 2, y: rect.minY * 2)))
        overlay?.send(.dragged(CGPoint(x: rect.maxX * 2, y: rect.maxY * 2)))
        overlay?.send(.up)
        layOut()
    }
    var bar: ShotToolbar? { container?.subviews.lazy.compactMap { $0 as? ShotToolbar }.first }
    var isReady: Bool { bar?.isBusy == false }
    var buttons: [ToolButton] {
        func find(_ view: NSView) -> [ToolButton] { view.isHidden ? [] : (view as? ToolButton).map { [$0] } ?? view.subviews.flatMap(find) }
        return bar.map(find) ?? []
    }
    func button(_ id: String) -> ToolButton? { buttons.first { $0.identifier?.rawValue == id } }
    var lit: [String] { buttons.filter(\.isOn).compactMap { $0.identifier?.rawValue } }
    func click(_ id: String) { if let button = button(id) { _ = button.sendAction(button.action, to: button.target) } }
    /// 点「更多」里的一项。
    func choose(_ title: String) {
        guard let menu = button("more")?.menu, let index = menu.items.firstIndex(where: { $0.title == title }) else { return }
        menu.performActionForItem(at: index)
    }
    /// 点「识字」，等它的卡挂上、工具栏可用。
    func show(_ id: String = "reader.text") async throws {
        click(id)
        try #require(await eventually { session?.accessory?.rawValue == id && isReady })
        layOut()
    }
    func layOut() { session?.stages.forEach { $0.view.layoutSubtreeIfNeeded() } }
    func press(_ key: UInt16, _ text: String = "", _ modifiers: NSEvent.ModifierFlags = []) {
        guard let panel = session?.stages.first?.panel else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            panel.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                             context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: key)!)
        }
    }
    func enter() { press(36, "\r") }
    func escape() { press(53, "\u{1b}") }
    /// 等截图收场。没收场就记一笔并强行关掉：干等下去会一直占着大家共用的测试锁。
    @discardableResult func finish(_ task: Task<Result<Content, ActionError>, Never>) async -> Result<Content, ActionError> {
        if !(await eventually { !bench.router.sessions.contains { $0.component == "capture.shot" } }) { Issue.record("截图没有收场"); session?.close() }
        return await task.value
    }
    /// 选区与它带来的一切都没了。交回给宿主的那张结果图由测试手里的 `task` 拿着，不算。
    var isClean: Bool { bench.ledger.entries().allSatisfy { $0.holders.allSatisfy { $0.component == .host } } && !bench.curtain.isDrawn && bench.events.observerCount == 0 }
}
