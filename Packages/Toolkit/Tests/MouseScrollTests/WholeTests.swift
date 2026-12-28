import AppKit
import Contracts
@testable import MouseScroll
@testable import ScrollEvents
import Synchronization
import Testing
import ToolkitTestSupport

// 组件接上正式的滚动事件服务，只有碰系统的几样是替身：不装拦截器，不投递。

private final class QuietPort: ScrollPort {
    private struct Loop: @unchecked Sendable { let ref: CFRunLoop }   // 别的线程只拿它排一件事、叫醒它
    private struct State { var loop: Loop?, isOn = true }
    private let state = Mutex(State()), receive: @Sendable (CGEventType, CGEvent?) -> Bool
    init(_ receive: @escaping (CGEventType, CGEvent?) -> Bool) {
        nonisolated(unsafe) let receive = receive
        self.receive = { receive($0, $1) }
    }
    func enable() { state.withLock { $0.isOn = true } }
    var isEnabled: Bool { state.withLock { $0.isOn } }
    func disable() { state.withLock { $0.isOn = false } }
    func invalidate() { disable() }
    func attach(to loop: CFRunLoop) { let loop = Loop(ref: loop); state.withLock { $0.loop = loop } }
    func detach(from loop: CFRunLoop) { state.withLock { $0.loop = nil } }
    /// 在滚动线程上走一遍回调。
    /// - Returns: 吞没吞；没有线程可走为 nil。
    func scroll(_ event: CGEvent) -> Bool? {
        guard let loop = state.withLock({ $0.loop })?.ref else { return nil }
        nonisolated(unsafe) let event = event
        let done = DispatchSemaphore(value: 0), swallowed = Atomic(false)
        return withExtendedLifetime(done) {
            CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [self] in
                swallowed.store(receive(.scrollWheel, event), ordering: .releasing)
                done.signal()
            }
            CFRunLoopWakeUp(loop)
            return done.wait(timeout: .now() + 5) == .success ? swallowed.load(ordering: .acquiring) : nil
        }
    }
}
private final class QuietSystem: ScrollTaps, ScrollTrust, ScrollApps, ScrollClocks, ScrollPoster, ScrollAlarms {
    private final class Alarm: ScrollAlarm { func push() {}; func cancel() {} }
    private let ports = Mutex<[QuietPort]>([])
    var port: QuietPort? { ports.withLock { $0.last } }
    var builds: Int { ports.withLock { $0.count } }
    func make(_ receive: @escaping (CGEventType, CGEvent?) -> Bool) -> (any ScrollPort)? {
        let port = QuietPort(receive)
        ports.withLock { $0.append(port) }
        return port
    }
    let isGranted = true, coversEveryApp = true, canPost = true
    /// 只认得自己这一个进程。
    @MainActor func follow(_ change: @escaping @MainActor ([RunningApp]) -> Void) -> Subscription { change([RunningApp(pid: getpid(), bundleID: "local.popdo", path: nil)]); return Subscription {} }
    func started(_ pid: Int32) -> UInt64? { nil }
    func find(_ pid: Int32) -> RunningApp? { nil }
    func onExit(of pid: Int32, _ gone: @escaping @Sendable () -> Void) -> @Sendable () -> Void { {} }
    @MainActor func make() -> [any ScrollClock] { [] }
    func post(_ event: CGEvent, to pid: Int32) {}
    func set(_ wait: ScrollWait, on thread: ScrollThread, _ body: @escaping () -> Void) -> any ScrollAlarm { Alarm() }
    var kit: ScrollKit { ScrollKit(taps: self, trust: self, time: SystemTime(), apps: self, clocks: self, poster: self, alarms: self, markings: ScrollWheel.markings, pace: nil) }
}

@MainActor @Suite struct 接上正式的服务 {
    private let system = QuietSystem()
    private func start(_ settings: MouseScrollSettings) async throws -> Desk {
        let desk = try Desk(settings, isOn: false), center = ScrollCenter(kit: system.kit, events: desk.bench.events)
        desk.bench.capabilities.register(.scrollEvents) { _ in center }
        try desk.bench.runtime.enable([Desk.id])
        try await desk.start()
        return desk
    }

    /// 没有应用名称的那个不算；页顶有「已暂停」时两条都在。
    @Test func 清单里三个_只说有名称的两个() async throws {
        struct List: ScrollTapList {
            func taps() -> [ListedTap] { [ListedTap(pid: 7), ListedTap(pid: 8), ListedTap(pid: 9)] }
            func name(of pid: Int32) -> String? { [8: "甲工具", 9: "乙工具"][pid] }
        }
        let desk = try Desk(.with { $0.flips = true; $0.isPaused = true }, isOn: false), center = ScrollCenter(kit: system.kit, events: desk.bench.events, list: List())
        desk.bench.capabilities.register(.scrollEvents) { _ in center }
        try desk.bench.runtime.enable([Desk.id])
        try await desk.sync()
        let context = desk.bench.settingsContext(for: Desk.id); defer { context.close() }
        let view = Offscreen.host(MouseScrollSettingsView(context: context, apps: .fake), width: 588)
        #expect(await eventually { view.words.contains("「甲工具」等 2 个应用可能也在改滚动。方向或手感不对时，先关掉其中一个。") && view.words.contains("已暂停") }, "\(view.words)")
    }
    @Test func 锁屏休眠唤醒换屏切换用户_活动文字不闪_不另开一次() async throws {
        let desk = try await start(.both), before = desk.component?.activities.map(\.state)
        await desk.settle()
        var changes = 0
        let watch = desk.bench.router.changes.observe { changes += 1 }
        // 关屏与切换用户，宿主也报成锁屏；亮屏没有对应的「解锁」。
        for event in [SystemEvent.locked, .unlocked, .locked, .willSleep, .didWake, .displaysChanged, .locked, .didWake, .displaysChanged, .unlocked] {
            desk.bench.events.send(event)
            desk.fakes.permissions.changes.send()        // 回到前台时宿主也会报一次
            await desk.settle()
            #expect(desk.state == .running && desk.component?.activities.map(\.state) == before && desk.isTicked, "\(event)")
        }
        #expect(before == [.listening] && changes == 0 && system.builds == 1 && desk.crashes == 1)
        try await desk.bench.runtime.disable([Desk.id])
        #expect(desk.bench.ledger.entries().isEmpty && desk.crashes == 0)
        withExtendedLifetime(watch) {}
    }
    /// 贴图按 ⌘ 加滚轮缩放，看的是 `scrollingDeltaY` 与 `hasPreciseScrollingDeltas`（见 `PinBoard`）。
    @Test(arguments: [(MouseScrollSettings.smoothing, 1.0), (.flipping, -1), (.both, -1)]) func 自己的窗口_带命令键的每格与没开时一样_只有方向随反转(_ settings: MouseScrollSettings, _ sign: Double) async throws {
        let desk = try await start(settings), port = try #require(system.port)
        for lines: Int32 in [1, -1, 3, -8] {
            let event = try #require(ScrollWheel.make(lines: (lines, 0), target: getpid()))
            event.flags = .maskCommand
            let plain = try #require(event.copy().flatMap(NSEvent.init(cgEvent:)))
            #expect(port.scroll(event) == false)             // 一格仍是一格，没有接过来分小步
            let seen = try #require(NSEvent(cgEvent: event))
            #expect(plain.scrollingDeltaY != 0 && seen.scrollingDeltaY == plain.scrollingDeltaY * sign)
            #expect(seen.hasPreciseScrollingDeltas == plain.hasPreciseScrollingDeltas && seen.modifierFlags.contains(.command))
        }
        try await desk.bench.runtime.disable([Desk.id])
    }
}
