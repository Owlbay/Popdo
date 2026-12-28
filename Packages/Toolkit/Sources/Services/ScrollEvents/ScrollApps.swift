import AppKit
import Contracts
import Synchronization

/// 正在运行的一个应用。没有 bundle ID 的靠可执行文件的路径认。
struct RunningApp: Sendable, Equatable { var pid: Int32, bundleID: String?, path: String? }

/// 哪个进程是哪个应用。测试换成自己的。
protocol ScrollApps: Sendable {
    /// 现在就给一次全部，之后每变一次给一次。凭据结束就不再看。
    @MainActor func follow(_ change: @escaping @MainActor ([RunningApp]) -> Void) -> Subscription
    /// 这个进程什么时候启动的；没有这个进程为 nil。以下三样在后台调用，可能慢。
    func started(_ pid: Int32) -> UInt64?
    func find(_ pid: Int32) -> RunningApp?
    /// 它退出时调用一次；已经没了就马上调用。
    /// - Returns: 不再等。
    func onExit(of pid: Int32, _ gone: @escaping @Sendable () -> Void) -> @Sendable () -> Void
}

/// 「进程 → 应用」的快照（规格第 2 节）。整份不可变，换给滚动线程，那边只读内存。
///
/// 应用看系统的运行名单，退出即删。名单里没有的（菜单栏小程序、系统进程、刚启动的）后台补查一次，「查不到」也记下，不每格都查。
/// 补查来的等它退出就删；查的前后启动时间不同，说明编号已经换了人，不记。
final class ScrollDirectory: Sendable {
    private struct State {
        var running: [Int32: ScrollTarget] = [:], found: [Int32: ScrollTarget] = [:], waits: [Int32: @Sendable () -> Void] = [:], isOn = false
    }
    private final class Page: Sendable { let targets: [Int32: ScrollTarget]; init(_ targets: [Int32: ScrollTarget]) { self.targets = targets } }

    private let apps: any ScrollApps, state = Mutex(State())
    let queue = DispatchQueue(label: "local.popdo.scroll.apps", qos: .utility)
    /// 还没被滚动线程取走的新快照。谁换出来归谁放掉，所以不用锁。
    private let incoming = Atomic<Unmanaged<Page>?>(nil)
    /// 以下两个只有滚动线程碰；同一时刻只有一条，换代时前一条已经退出。
    private nonisolated(unsafe) var current = Page([:])
    /// 已经托人去查的。来了新快照就重新算：查过的已经在里面，退出又回来的可以再查。
    private nonisolated(unsafe) var asked: Set<Int32> = []
    @MainActor private var watch: Subscription?

    init(_ apps: any ScrollApps) { self.apps = apps }
    deinit { incoming.exchange(nil, ordering: .acquiringAndReleasing)?.release() }

    // MARK: 会话开始与结束，在主线程上

    @MainActor func start() {
        state.withLock { $0.isOn = true }
        watch = apps.follow { [weak self] in self?.replace($0) }
    }
    /// 可重复调用。
    @MainActor func stop() {
        watch = nil
        let waits = state.withLock { state in
            defer { state = State() }
            return state.waits.values
        }
        for cancel in waits { cancel() }
    }
    private func replace(_ running: [RunningApp]) {
        change { state in
            state.running = Dictionary(running.map { ($0.pid, Self.target($0)) }) { $1 }
            // 查的时候就没有这个进程的，没有退出可等，趁这时忘掉。
            state.found = state.found.filter { state.waits[$0.key] != nil }
        }
    }

    // MARK: 滚动线程

    /// 不等锁、不查系统。查不到的先当作不认识，托后台去查。
    func target(of pid: Int32) -> ScrollTarget {
        if let new = incoming.exchange(nil, ordering: .acquiringAndReleasing) { current = new.takeRetainedValue(); asked = [] }
        if let target = current.targets[pid] { return target }
        if pid > 0, asked.insert(pid).inserted { queue.async { [weak self] in self?.look(up: pid) } }
        return ScrollTarget(pid: pid)
    }

    // MARK: 后台补查

    private func look(up pid: Int32) {
        guard state.withLock({ $0.isOn && $0.running[pid] == nil && $0.found[pid] == nil }) else { return change { _ in } }
        guard let start = apps.started(pid) else { return change { $0.found[pid] = ScrollTarget(pid: pid) } }
        let app = apps.find(pid), cancel = apps.onExit(of: pid) { [weak self] in self?.forget(pid) }
        // 先等着它退出再核对：这时还是同一个，之后换了人就一定会听到。
        guard apps.started(pid) == start else { cancel(); return change { _ in } }
        let isKept = change { state in
            guard state.isOn else { return false }
            state.found[pid] = app.map(Self.target) ?? ScrollTarget(pid: pid)
            state.waits[pid] = cancel
            return true
        }
        if !isKept { cancel() }
    }
    private func forget(_ pid: Int32) { change { $0.found[pid] = nil; $0.waits[pid] = nil } }

    /// 改完就把整份换给滚动线程。在锁里换，两边同时改也不会让旧的盖住新的。
    @discardableResult private func change<Value: Sendable>(_ body: (inout State) -> Value) -> Value {
        state.withLock { state in
            let value = body(&state)
            guard state.isOn else { return value }
            let page = Page(state.found.merging(state.running) { $1 })   // 名单里有的以名单为准
            incoming.exchange(Unmanaged.passRetained(page), ordering: .acquiringAndReleasing)?.release()
            return value
        }
    }
    private static func target(_ app: RunningApp) -> ScrollTarget {
        ScrollTarget(pid: app.pid, bundleID: app.bundleID, path: app.path, isKnown: app.bundleID != nil || app.path != nil)
    }
}

struct SystemApps: ScrollApps {
    /// 看名单本身，不靠启动、退出的通知：菜单栏类的应用不一定发。
    @MainActor func follow(_ change: @escaping @MainActor ([RunningApp]) -> Void) -> Subscription {
        let watch = NSWorkspace.shared.observe(\.runningApplications, options: [.initial]) { _, _ in
            MainActor.assumeIsolated { change(NSWorkspace.shared.runningApplications.map(Self.app)) }
        }
        return Subscription { watch.invalidate() }
    }
    func started(_ pid: Int32) -> UInt64? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let time = info.kp_proc.p_un.__p_starttime
        return UInt64(time.tv_sec) * 1_000_000 + UInt64(time.tv_usec)
    }
    func find(_ pid: Int32) -> RunningApp? {
        if let app = NSRunningApplication(processIdentifier: pid) { return Self.app(app) }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))   // PROC_PIDPATHINFO_MAXSIZE
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
        return RunningApp(pid: pid, bundleID: nil, path: path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
    }
    func onExit(of pid: Int32, _ gone: @escaping @Sendable () -> Void) -> @Sendable () -> Void {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global(qos: .utility))
        source.setEventHandler { source.cancel(); gone() }
        source.resume()
        return { source.cancel() }
    }
    private static func app(_ app: NSRunningApplication) -> RunningApp { RunningApp(pid: app.processIdentifier, bundleID: app.bundleIdentifier, path: app.executableURL?.path) }
}
