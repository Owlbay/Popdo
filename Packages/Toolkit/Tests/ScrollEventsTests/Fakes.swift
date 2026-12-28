import Contracts
@preconcurrency import CoreGraphics
import Foundation
@testable import ScrollEvents
import Synchronization
import Testing
import ToolkitTestSupport

/// 一道门，谁走到都停住，直到 `open()`。用来扮演卡住的系统调用与组件代码。
final class Latch: Sendable {
    private let gate = DispatchSemaphore(value: 0), arrival = DispatchSemaphore(value: 0)
    func wait() { arrival.signal(); gate.wait(); gate.signal() }
    func open() { gate.signal() }
    /// 有人停在门前了。
    func arrived() -> Bool { arrival.wait(timeout: .now() + 5) == .success }
}
/// 现在在哪条线程。
var here: UInt32 { pthread_mach_thread_np(pthread_self()) }

/// 内存里的拦截器。每次调用都记下是哪一样、在哪条线程。
final class FakePort: ScrollPort {
    enum Call: Equatable { case enable, query, disable, invalidate, attach, detach }
    struct Log {
        var calls: [(call: Call, thread: UInt32)] = [], isEnabled = true, isValid = true, wasAttached = false, loop: CFRunLoop?
        /// 正在端口调用里的线程数，和它最多到过几。
        var inside = 0, most = 0
        /// `cancel()` 已经返回，之后不该再有人启用、查询、停用。
        var isSealed = false, late: [Call] = []
    }
    /// 在哪条线程上建的。
    let builder = here
    private let log = Mutex(Log()), receive: @Sendable (CGEventType, CGEvent?) -> Void, onCall: @Sendable (Call) -> Void
    init(_ receive: @escaping (CGEventType, CGEvent?) -> Void, onCall: @escaping @Sendable (Call) -> Void) {
        nonisolated(unsafe) let receive = receive
        self.receive = { receive($0, $1) }; self.onCall = onCall
    }
    var now: Log { log.withLock { $0 } }
    func calls(_ call: Call) -> [UInt32] { now.calls.filter { $0.call == call }.map(\.thread) }
    func seal() { log.withLock { $0.isSealed = true } }
    /// 系统把它停了，没有通知。
    func breakDown() { log.withLock { $0.isEnabled = false } }

    private func touch<Value>(_ call: Call, _ change: (inout Log) -> Value) -> Value {
        log.withLock { log in
            log.calls.append((call, here))
            if log.isSealed, [.enable, .query, .disable].contains(call) { log.late.append(call) }
            log.inside += 1; log.most = max(log.most, log.inside)
        }
        onCall(call)
        return log.withLock { log in log.inside -= 1; return change(&log) }
    }
    func enable() { touch(.enable) { $0.isEnabled = $0.isValid } }
    var isEnabled: Bool { touch(.query) { $0.isEnabled } }
    func disable() { touch(.disable) { $0.isEnabled = false } }
    func invalidate() { touch(.invalidate) { $0.isValid = false; $0.isEnabled = false } }
    func attach(to loop: CFRunLoop) { touch(.attach) { $0.loop = loop; $0.wasAttached = true } }
    func detach(from loop: CFRunLoop) { touch(.detach) { $0.loop = nil } }

    /// 系统送来一条，在滚动线程上走一遍回调，不等它。停着的拦截器收不到滚动。
    /// - Returns: 回调完了会响；线程已经退出就一直不响。
    @discardableResult func send(_ type: CGEventType, _ event: CGEvent? = nil) -> DispatchSemaphore {
        let done = DispatchSemaphore(value: 0)
        guard let loop = now.loop else { return done }
        nonisolated(unsafe) let event = event
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [self] in
            if type != .scrollWheel || now.isEnabled { receive(type, event) }
            done.signal()
        }
        CFRunLoopWakeUp(loop)
        return done
    }
    /// 送一条并等回调走完。
    func deliver(_ type: CGEventType, _ event: CGEvent? = nil) -> Bool { send(type, event).wait(timeout: .now() + 5) == .success }
    /// 滚一格并等回调走完。
    func scroll(_ event: CGEvent) -> Bool { deliver(.scrollWheel, event) }
}
final class FakeTaps: ScrollTaps {
    struct State {
        var ports: [FakePort] = [], builds = 0, refuses = false
        var beforeBuild: @Sendable () -> Void = {}, onCall: @Sendable (FakePort.Call) -> Void = { _ in }
        var quality: QualityOfService?
    }
    let state = Mutex(State())
    func make(_ receive: @escaping (CGEventType, CGEvent?) -> Void) -> (any ScrollPort)? {
        let (before, onCall) = state.withLock { state in
            state.builds += 1; state.quality = Thread.current.qualityOfService
            return (state.beforeBuild, state.onCall)
        }
        before()
        guard !state.withLock({ $0.refuses }) else { return nil }
        let port = FakePort(receive, onCall: onCall)
        state.withLock { $0.ports.append(port) }
        return port
    }
    var builds: Int { state.withLock { $0.builds } }
    var ports: [FakePort] { state.withLock { $0.ports } }
    /// 还没失效的。
    var alive: Int { ports.count { $0.now.isValid } }
    var enabled: Int { ports.count { $0.now.isEnabled } }
}
final class FakeTrust: ScrollTrust {
    private let answers = Mutex((granted: true, whole: true))
    var isGranted: Bool { get { answers.withLock { $0.granted } } set { answers.withLock { $0.granted = newValue } } }
    var coversEveryApp: Bool { get { answers.withLock { $0.whole } } set { answers.withLock { $0.whole = newValue } } }
}
final class FakeTime: ScrollTime {
    private let value = Atomic<UInt64>(1_000_000_000)
    func now() -> UInt64 { value.load(ordering: .sequentiallyConsistent) }
    func pass(_ milliseconds: Int) { value.wrappingAdd(UInt64(milliseconds) * 1_000_000, ordering: .sequentiallyConsistent) }
}

/// 系统里的进程。名单与退出由用例来报，补查记着次数。
final class FakeApps: ScrollApps {
    struct State {
        var running: [RunningApp] = [], changes: [UUID: @MainActor ([RunningApp]) -> Void] = [:]
        /// 不在名单里的：什么时候启动的，查不查得到是什么。
        var others: [Int32: (started: UInt64, app: RunningApp?)] = [:], lookups: [Int32] = [], waits: [Int32: @Sendable () -> Void] = [:]
        /// 查到一半时发生的事。
        var midway: @Sendable (Int32) -> Void = { _ in }
    }
    let state = Mutex(State())
    @MainActor func follow(_ change: @escaping @MainActor ([RunningApp]) -> Void) -> Subscription {
        let id = UUID()
        state.withLock { $0.changes[id] = change }
        change(state.withLock { $0.running })
        return Subscription { [weak self] in self?.state.withLock { $0.changes[id] = nil } }
    }
    @MainActor func set(_ running: [RunningApp]) {
        let changes = state.withLock { $0.running = running; return Array($0.changes.values) }
        for change in changes { change(running) }
    }
    var followers: Int { state.withLock { $0.changes.count } }
    var waits: Set<Int32> { state.withLock { Set($0.waits.keys) } }
    var lookups: [Int32] { state.withLock { $0.lookups } }
    func quit(_ pid: Int32) { state.withLock { $0.others[pid] = nil; return $0.waits.removeValue(forKey: pid) }?() }

    func started(_ pid: Int32) -> UInt64? { state.withLock { $0.others[pid]?.started } }
    func find(_ pid: Int32) -> RunningApp? {
        let (app, midway) = state.withLock { $0.lookups.append(pid); return ($0.others[pid]?.app, $0.midway) }
        midway(pid)
        return app
    }
    func onExit(of pid: Int32, _ gone: @escaping @Sendable () -> Void) -> @Sendable () -> Void {
        state.withLock { $0.waits[pid] = gone }
        return { [self] in state.withLock { $0.waits[pid] = nil } }
    }
}

/// 一套替身加一个会话。看护由用例来叫，不自己跑。
final class Rig: Sendable {
    let taps = FakeTaps(), trust = FakeTrust(), time = FakeTime(), apps = FakeApps(), ledger = Ledger()
    var kit: ScrollKit { ScrollKit(taps: taps, trust: trust, time: time, apps: apps, pace: nil) }

    @MainActor func open(_ policy: ScrollPolicy = .flip, onChange: @escaping @MainActor (ScrollState) -> Void = { _ in }) -> ScrollRun {
        let run = ScrollRun(policy, owner: ledger.host, kit: kit, onChange: onChange) { _ in }
        run.open()
        return run
    }
    /// 开始并等到能收滚动。
    @MainActor func running(_ policy: ScrollPolicy = .flip) async throws -> (run: ScrollRun, port: FakePort) {
        let run = open(policy)
        try #require(await eventually { run.state == .running && run.isIdle })
        return (run, try #require(taps.ports.last))
    }
}
extension ScrollRun {
    /// 看护核对一次，和正式的一样在它自己的队列上。
    func review() { queue.sync { check() } }
    /// 滚动线程手上没有事。替身的时刻是跳着走的，要等它闲下来再跳，否则刚好在做的那件事会像是做了很久。
    var isIdle: Bool { turn?.thread.busySince == nil }
}
extension ScrollPolicy {
    /// 两个轴都反。
    static let flip = ScrollPolicy { _ in ScrollDecision(flip: [.vertical, .horizontal]) }
}
/// 做完用了多少毫秒。
func milliseconds(_ body: () -> Void) -> Double {
    let spent = SuspendingClock().measure(body)
    return Double(spent.components.seconds) * 1e3 + Double(spent.components.attoseconds) / 1e15
}
/// 用户拨的一格：竖、横各几行。
func notch(_ vertical: Int32 = 3, _ horizontal: Int32 = -1) throws -> CGEvent { try #require(ScrollWheel.make(lines: (vertical, horizontal), target: 42)) }
/// 一个加了锁的值。
final class Mutexed<Value: Sendable>: Sendable {
    private let state: Mutex<Value>
    init(_ value: Value) { state = Mutex(value) }
    var value: Value { state.withLock { $0 } }
    func set(_ value: Value) { state.withLock { $0 = value } }
}
