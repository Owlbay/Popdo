import AppKit
import Contracts
import Synchronization
import ToolkitTestSupport
@testable import WindowsLayout

/// 一扇假窗口。默认什么都照做，按需要改成各种不听话的。
struct FakeWindow: Sendable {
    var traits: WindowTraits
    var least = CGSize.zero, most = CGSize(width: 100_000, height: 100_000)
    var canPlace = true
    /// 只有这一边动得了，模拟应用只接受了一部分。
    var ignoresPosition = false, ignoresSize = false
    var fault: WindowFault?
    /// 撑得比要求的大时，右下角对齐、往左上长。
    var growsUpLeft = false
    /// 收下写入就不再回应：已经照做、还没照做（结果先放在 `arriving`）、照做了但窗口列表里也查不到。
    enum Silence { case applied, late, unlisted }
    var silence: Silence?, arriving: CGRect?
    /// 对方缓过来了，把收下的照做。
    mutating func arrive() { silence = nil; if let arriving { traits.frame = arriving }; arriving = nil }
    var layer = 0
}
/// 屏幕上的窗口，全部是假的。不碰真实窗口，也不查权限。
final class FakeWindows: WindowSystem {
    struct State: Sendable {
        var windows: [ScreenTarget.Window: FakeWindow] = [:], order: [ScreenTarget.Window] = []
        /// 每一次写入的目标。
        var writes: [(window: ScreenTarget.Window, rect: CGRect, resize: Bool)] = []
        var animatedFrom: CGRect?
        var isTrusted = true
        /// 写之前停住，由测试放行；数的是停过几次。
        var hold = false, held = 0
        /// 停着的那次已被叫停。
        var isStopped = false
        var unlisted: Set<ScreenTarget.Window> = []
        var reads = 0
        /// 下一次查询停在这里，等测试放行；只停这一次。
        var stall: Gate?
        /// 取全部窗口的次数，按编号问一扇的次数。
        var lists = 0, lookups = 0
    }
    let state = Mutex(State())
    subscript(_ window: ScreenTarget.Window) -> FakeWindow {
        get { state.withLock { $0.windows[window]! } }
        set { state.withLock { if $0.windows[window] == nil { $0.order.insert(window, at: 0) }; $0.windows[window] = newValue } }
    }
    func close(_ window: ScreenTarget.Window) { state.withLock { $0.windows[window] = nil; $0.order.removeAll { $0 == window } } }
    /// 挪到最前面。
    func raise(_ window: ScreenTarget.Window) { state.withLock { $0.order.removeAll { $0 == window }; $0.order.insert(window, at: 0) } }
    var writes: [(window: ScreenTarget.Window, rect: CGRect, resize: Bool)] { state.withLock { $0.writes } }

    var isTrusted: Bool { state.withLock { $0.isTrusted } }
    func onScreen() -> [WindowInfo] { state.withLock { state in state.lists += 1; return state.order.map { WindowInfo(window: $0, frame: state.windows[$0]!.traits.frame, layer: state.windows[$0]!.layer) } } }
    func info(_ window: ScreenTarget.Window) -> WindowInfo? { state.withLock { $0.lookups += 1; return $0.unlisted.contains(window) ? nil : $0.windows[window].map { WindowInfo(window: window, frame: $0.traits.frame, layer: $0.layer) } } }
    func existing(_ windows: Set<ScreenTarget.Window>) -> Set<ScreenTarget.Window> { state.withLock { windows.intersection($0.windows.keys) } }
    func inspect(_ window: ScreenTarget.Window, timeout: Double) async throws(WindowFault) -> WindowTraits {
        let stall = state.withLock { defer { $0.stall = nil }; return $0.stall }
        await stall?.wait()
        guard isTrusted else { throw .untrusted }
        guard let found = state.withLock({ $0.reads += 1; return $0.windows[window] }) else { throw .notFound }
        if let fault = found.fault { throw fault }
        return found.traits
    }
    func place(_ window: ScreenTarget.Window, _ rect: CGRect, motion: WindowMotion?, resize: Bool, stop: @Sendable () -> Bool) async throws(WindowFault) -> CGRect {
        // 模拟慢应用时让出协作线程，否则负责放行的任务可能永远排不上。
        state.withLock { $0.animatedFrom = motion?.start; if $0.hold { $0.held += 1 } }
        while state.withLock({ $0.hold }) {
            if stop() { state.withLock { $0.isStopped = true } }
            try? await Task.sleep(for: .milliseconds(1))
        }
        guard isTrusted else { throw .untrusted }
        guard var found = state.withLock({ $0.windows[window] }) else { throw .notFound }
        if stop() { return found.traits.frame }
        state.withLock { $0.writes.append((window, rect, resize)) }
        guard found.canPlace else { throw .refused }
        var frame = found.traits.frame
        if resize, !found.ignoresSize { frame.size = CGSize(width: min(found.most.width, max(found.least.width, rect.width)), height: min(found.most.height, max(found.least.height, rect.height))) }
        if !found.ignoresPosition { frame.origin = found.growsUpLeft && resize ? CGPoint(x: rect.maxX - frame.width, y: rect.maxY - frame.height) : rect.origin }
        if found.silence == .late { found.arriving = frame } else { found.traits.frame = frame }
        state.withLock { $0.windows[window] = found; if found.silence == .unlisted { $0.unlisted.insert(window) } }
        if found.silence != nil { throw .unconfirmed }
        return frame
    }
}
@MainActor final class FakeDisplays: DisplayProvider {
    var displays: [Display]
    var pointer = CGPoint(x: 200, y: 200)
    init(_ displays: [Display]) { self.displays = displays }
    func layout() -> DisplayLayout { DisplayLayout(displays: displays) }
}
@MainActor final class FakeApps: AppDirectory {
    var processes: [Int32: AppIdentity] = [:], running: Set<String> = []
    var icons: [String: (name: String, icon: NSImage)] = [:]
    private(set) var front: AppIdentity?
    private var watchers: [UUID: @MainActor (AppIdentity) -> Void] = [:]
    var watcherCount: Int { watchers.count }
    func identity(of process: Int32) -> AppIdentity? { processes[process] }
    func onFrontChange(_ body: @escaping @MainActor (AppIdentity) -> Void) -> Subscription {
        let id = UUID()
        watchers[id] = body
        return Subscription { [weak self] in self?.watchers[id] = nil }
    }
    func switchTo(_ process: Int32) { front = processes[process]; if let front { watchers.values.forEach { $0(front) } } }
    func installed(_ bundleID: String) -> (name: String, icon: NSImage)? { icons[bundleID] }
    func identity(at url: URL) -> AppIdentity? { nil }
    var tilesByDragging = false
}
/// 别的应用收到的鼠标与按键，由测试一件件喂。
@MainActor final class FakePointer: PointerEvents {
    private var watchers: [UUID: (kinds: Set<PointerEvent.Kind>, body: @MainActor (PointerEvent) -> Void)] = [:]
    /// 每个监听各收什么。
    var watched: [Set<PointerEvent.Kind>] { watchers.values.map(\.kinds) }
    var modifiers: KeyCombo.Modifiers = []
    private(set) var point = CGPoint.zero
    func watch(_ kinds: Set<PointerEvent.Kind>, _ body: @escaping @MainActor (PointerEvent) -> Void) -> Subscription {
        let id = UUID()
        watchers[id] = (kinds, body)
        return Subscription { [weak self] in self?.watchers[id] = nil }
    }
    func send(_ kind: PointerEvent.Kind, at point: CGPoint? = nil) {
        if let point { self.point = point }
        for watcher in watchers.values where watcher.kinds.contains(kind) { watcher.body(PointerEvent(kind: kind, point: self.point, modifiers: modifiers)) }
    }
}
@MainActor final class FakePreview: PreviewPresenting {
    private(set) var shown: [CGRect] = [], visible: CGRect?, below: ScreenTarget.Window?, closes = 0
    func show(_ rect: CGRect, below window: ScreenTarget.Window?) { shown.append(rect); visible = rect; below = window }
    func hide() { visible = nil }
    func close() { visible = nil; closes += 1 }
}

/// 布局面板那扇窗，只记下组件叫它做了什么。
@MainActor final class FakePanel: PanelSurface {
    let model: PanelModel
    private(set) var areas: [CGRect] = [], shows = 0, closes = 0
    var closesOnResign = true { didSet { stays.append(!closesOnResign) } }
    private(set) var stays: [Bool] = []
    init(_ model: PanelModel) { self.model = model }
    func place(in area: CGRect) { areas.append(area) }
    func show() { shows += 1 }
    private(set) var said: [String] = []
    func announce(_ text: String) { said.append(text) }
    func close() { closes += 1; model.close() }   // 与真的一样，关了要告诉状态
}
@MainActor final class FakePanels { private(set) var made: [FakePanel] = []; func make(_ model: PanelModel) -> FakePanel { let panel = FakePanel(model); made.append(panel); return panel } }

/// 接缝要停的那一会儿：由测试决定什么时候算停够。
@MainActor final class FakeWait {
    private(set) var asked: [Duration] = []
    private var gates: [Gate] = []
    func callAsFunction(_ duration: Duration) async { let gate = Gate(); asked.append(duration); gates.append(gate); await gate.wait() }
    /// 到点。不给序号时是最近的一次。
    func pass(_ index: Int? = nil) { gates[index ?? gates.count - 1].open() }
}

/// 一张桌子：两个应用、一块 1440×900 的屏、真实的登记与路由，窗口与屏幕是假的。
@MainActor final class Desk {
    static let writing = ScreenTarget.Window(number: 11, processID: 501), drawing = ScreenTarget.Window(number: 22, processID: 502)
    static let home = CGRect(x: 100, y: 100, width: 800, height: 600)
    let bench: Bench, windows = FakeWindows(), apps = FakeApps(), pointer = FakePointer(), preview = FakePreview(), wait = FakeWait(), panels = FakePanels()
    /// 有没有在截图、录制。变了要自己发 `router.changes`。
    var isCapturing = false
    let displays = FakeDisplays([screen(CGRect(x: 0, y: 30, width: 1440, height: 870))])
    var fakes: HostFakes { bench.fakes }
    var environment: LayoutEnvironment { LayoutEnvironment(windows: windows, displays: displays, apps: apps, pointer: pointer, preview: preview, panel: { [panels] in panels.make($0) }, ownProcess: 999, wait: { [wait] in await wait($0) }) }

    /// 主屏右边的竖屏，1080×1920，比主屏高出 200 点、低出 820 点。
    nonisolated static let tall = screen(CGRect(x: 1440, y: -170, width: 1080, height: 1890), uuid: "竖屏")
    /// 接上或拔掉屏幕，再像系统那样通知一声。
    func plug(_ screens: Display...) { plug(screens) }
    func plug(_ screens: [Display]) { displays.displays = screens; bench.events.send(.displaysChanged) }
    var main: Display { displays.displays.first { $0.uuid == "主屏" }! }

    /// - Parameter isReady: 假时不创建组件实例。
    /// - Parameter handoff: 夹在组件与真实路由之间，看组件发出了什么。
    /// - Parameter grace: 停用时等收尾的上限。
    init(without missing: Set<CapabilityID> = [], isReady: Bool = true, settings: LayoutSettings? = nil, handoff: FakeHandoff? = nil, grace: Duration = .milliseconds(200)) async throws {
        bench = Bench([PluginManifest(id: "windows", title: "windows", components: [LayoutComponent.manifest])], types: [LayoutComponent.self], grace: grace)
        try bench.runtime.enable(["windows.layout"])
        bench.addHostServices(without: missing)
        for window in [Self.drawing, Self.writing] {
            windows[window] = FakeWindow(traits: WindowTraits(role: "AXWindow", subrole: "AXStandardWindow", isFullScreen: false, frame: Self.home))
        }
        apps.processes = [501: AppIdentity(bundleID: "test.writing", name: "写作"), 502: AppIdentity(bundleID: "test.drawing", name: "画板")]
        apps.switchTo(501)
        let environment = environment
        bench.capabilities.register(.layoutEnvironment) { _ in environment }
        bench.capabilities.register(.captureProbe) { [weak self] _ in CaptureProbe { self?.isCapturing == true } }
        if let handoff { bench.capabilities.register(.handoff) { [router = bench.router] in handoff.route = router.handoff(for: $0); return handoff } }
        if let settings { try bench.fakes.vault.preferences("windows.layout", version: 1).save(settings) }
        if isReady { try await start() }
    }
    /// 造出实例，别的什么也不做。
    func start() async throws(ActionError) { _ = try bench.runtime.activate("windows.layout") }
    var isLive: Bool { bench.instance(LayoutComponent.self) != nil }
    var component: LayoutComponent { bench.instance(LayoutComponent.self)! }
    /// 设置改动后、启动后由宿主发起的对齐。
    func sync(_ entry: EntryID) async throws(ActionError) { try await bench.run(LayoutComponent.sync, from: entry) }
    var saved: LayoutSettings { .load(from: fakes.vault.preferences("windows.layout", version: 1)) }
    func frame(_ window: ScreenTarget.Window = writing) -> CGRect { windows[window].traits.frame }

    @discardableResult func run(_ action: LayoutAction, on window: ScreenTarget.Window? = writing, from entry: EntryID = .menu) async throws(ActionError) -> Content {
        try await bench.run(action.id, from: entry, target: window.map { .window($0) })
    }
    /// 失败时返回错误，做成了返回 nil。
    func failure(_ action: LayoutAction, on window: ScreenTarget.Window? = writing) async -> ActionError? {
        do throws(ActionError) { try await run(action, on: window); return nil } catch { return error }
    }
    /// 以组件自己的名义从它自己的界面发起，走真实路由。
    func call(_ action: LayoutAction, on window: ScreenTarget.Window = writing, from entry: EntryID) async throws(ActionError) {
        let owner = try bench.runtime.activate("windows.layout").1
        try await bench.router.handoff(for: owner).perform(action.id, at: entry, input: .empty, version: nil, target: .window(window))
    }
}
/// 记下组件发出的动作，再交给真实路由；给了 `answer` 就照它回应。
@MainActor final class FakeHandoff: ActionHandoff {
    fileprivate(set) var route: (any ActionHandoff)!
    var changes: ChangeSignal { route.changes }
    private(set) var calls: [(action: ActionID, entry: EntryID, target: ScreenTarget?)] = []
    var answer: (@MainActor () async throws(ActionError) -> Void)?
    func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor] { [] }
    func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?, target: ScreenTarget?) async throws(ActionError) -> Content {
        calls.append((action, entry, target))
        guard let answer else { return try await route.perform(action, at: entry, input: input, version: version, target: target) }
        try await answer()
        return .empty
    }
}
func told(_ text: String) -> ActionError { .failed(.told, text) }
extension Notice {
    /// 贴着哪里；跟指针时为 nil。
    var near: CGRect? { if case .near(let rect) = place { rect } else { nil } }
}
