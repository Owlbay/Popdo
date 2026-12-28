import Contracts
import CoreGraphics
import Foundation
import Synchronization
import Words

/// 一次会话：先后可能有几代拦截器，同一时刻只有一代，各用各的线程（规格第 7 节）。
///
/// 两层标志不能合成一个。`isStopped` 是会话级的「不再开始」，只有 `cancel()` 置；`Turn.isCut` 是那一代的「已断开」，看护和重开限制也会置。
/// 都在锁里置、永不清；回调不取锁，直接读。
///
/// 停用谁都可以做，失效只由建它的滚动线程做。端口放在 `Gate.port`（端口盒）里不外传，除了还没进盒子的那一个，对它的每次调用都在锁里；
/// 锁只包住那一次系统调用，持锁时不调用组件的代码、不等任何线程。
final class ScrollRun: ScrollSession {
    /// 滚动线程上一件事最多做多久，超过就算卡死。重开前等旧线程退出也是这么久。
    static let patience = 250
    /// 重新启用与重新开始合在一起，60 秒内最多几次。
    static let reopenings = 3, window: UInt64 = 60_000_000_000
    /// 收尾最多等几秒。
    static let farewell = 1.0

    /// 一代。
    final class Turn: Sendable {
        let thread: ScrollThread, isCut = Atomic(false)
        init(time: any ScrollTime) { thread = ScrollThread(time: time) }
    }
    private struct Watch { let timer: any DispatchSourceTimer, hold: Hold }
    private struct Gate {
        /// 最近的一代，和它的端口盒。
        var turn: Turn?, port: (any ScrollPort)?
        /// 有一条滚动线程还没退出，正在起的也算。
        var isAlive = false
        var state = ScrollState.starting, reopened: [UInt64] = [], waiters: [UUID: CheckedContinuation<Bool, Never>] = [:], watch: Watch?
    }

    let queue = DispatchQueue(label: "local.popdo.scroll.watch", qos: .userInitiated), timings = ScrollTimings()
    private let owner: Owner, kit: ScrollKit
    /// 目标进程是哪个应用。
    let directory: ScrollDirectory
    /// 一格怎么处理。换代时接着用同一份，直通的原因与投递标志都跟着它。
    let drive: ScrollDrive
    private let gate = Mutex(Gate()), isStopped = Atomic(false)
    /// 醒来以后还没核对过。
    private let isRebasing = Atomic(false)
    /// 醒来后从这时起重新算。只在看护队列上碰。
    private nonisolated(unsafe) var floor: UInt64 = 0
    @MainActor private var onChange: (@MainActor (ScrollState) -> Void)?, told: ScrollState?
    private let onGone: @MainActor (ScrollRun) -> Void

    @MainActor init(_ policy: ScrollPolicy, owner: Owner, kit: ScrollKit, onChange: @escaping @MainActor (ScrollState) -> Void, onGone: @escaping @MainActor (ScrollRun) -> Void) {
        self.owner = owner; self.kit = kit; directory = ScrollDirectory(kit.apps); drive = ScrollDrive(policy, kit: kit, directory: directory); self.onChange = onChange; self.onGone = onGone
    }

    // MARK: 给外面看的

    var state: ScrollState {
        let state = gate.withLock { $0.state }
        return state == .running ? drive.trouble.map(ScrollState.passthrough) ?? .running : state
    }
    /// 已经关闭，滚动线程也退出了。
    var isGone: Bool { gate.withLock { !$0.isAlive } && isStopped.load(ordering: .acquiring) }
    /// 盒子里的端口与现在这一代，只供测试核对。
    var boxed: (any ScrollPort)? { gate.withLock { $0.port } }
    var turn: Turn? { gate.withLock { $0.turn } }
    /// 改写后读回不对、小步写不上标记的次数。
    var faults: Int { drive.faults }

    // MARK: 开始

    @MainActor func open() {
        // 没授权、只放行了部分应用时不去建：没有线程，也没有看护。
        if let state = denial { return finishEarly(state) }
        directory.start()
        startWatch()
        startTurn()
    }
    /// 不在主线程隔离里：定时器在看护队列上叫，闭包若带着主线程隔离，运行时会当场退出。
    private func startWatch() {
        guard let pace = kit.pace else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + pace.every, repeating: pace.every, leeway: pace.leeway)
        timer.setEventHandler { [weak self] in self?.check() }
        let watch = Watch(timer: timer, hold: owner.ledger.hold(label: tr("滚动定时核对"), for: owner))
        gate.withLock { $0.watch = watch }
        timer.resume()
    }
    private func finishEarly(_ state: ScrollState) {
        gate.withLock { if !isStopped.load(ordering: .relaxed) { $0.state = state } }
        announce()
    }
    /// 系统说用不了时该是什么状态；用得了为 nil。
    private var denial: ScrollState? {
        if !kit.trust.isGranted { return .needsPermission }
        return kit.trust.coversEveryApp ? nil : .refused(.partial)
    }
    /// 起新的一代。调用前旧的一代已经退出。
    private func startTurn() {
        let turn = Turn(time: kit.time)
        let isOn = gate.withLock { gate in
            guard !isStopped.load(ordering: .relaxed), !gate.isAlive else { return false }
            gate.turn = turn; gate.port = nil; gate.isAlive = true
            return true
        }
        guard isOn else { return }
        announce()
        let hold = owner.ledger.hold(label: tr("滚动处理线程"), for: owner)
        turn.thread.start { [self] in
            live(turn)
            hold.release()
            let waiters = gate.withLock { gate in
                gate.isAlive = false
                defer { gate.waiters = [:] }
                return gate.waiters
            }
            for waiter in waiters.values { waiter.resume(returning: true) }
            announce()
        }
    }
    /// 滚动线程从头到尾。`port` 留到这里结束才放手：回调要用的东西跟着它，卡住的回调醒来还会用到。
    private func live(_ turn: Turn) {
        guard let port = turn.thread.perform({ build(turn) }) else { return }
        let loop = CFRunLoopGetCurrent()!
        let hold = turn.thread.perform {
            drive.begin(on: turn.thread, isLive: { [self] in isLive(turn) }, onChange: { [self] in announce() }, askForClocks: { [self] in requestClocks(isRepair: true) })
            requestClocks(isRepair: false)
            port.attach(to: loop)
            gate.withLock { if isLive(turn) { $0.state = .running } }
            announce()
            return owner.ledger.hold(label: tr("滚轮事件拦截"), for: owner)
        }
        turn.thread.run()
        turn.thread.perform { drive.end() }
        turn.thread.perform {
            gate.withLock { gate in
                port.invalidate()
                gate.port = nil
            }
            port.detach(from: loop)
        }
        hold.release()
    }
    /// 建的时候不持锁：系统可能建得很慢，拿着锁，主线程上的 `cancel()` 就得跟着等。
    /// - Returns: 已经放进盒子的端口。
    private func build(_ turn: Turn) -> (any ScrollPort)? {
        guard gate.withLock({ _ in !isStopped.load(ordering: .relaxed) }) else { return nil }
        guard let port = kit.taps.make({ [self] type, event in receive(type, event, turn) }) else {
            queue.async { [self] in explainRefusal(of: turn) }
            return nil
        }
        let isIn = gate.withLock { gate in
            guard isLive(turn) else { return false }
            gate.port = port
            return true
        }
        if isIn { return port }
        // 建好之前已经断开。只有这条线程知道这个端口，不用锁。
        port.disable()
        port.invalidate()
        return nil
    }
    /// 没建成。为什么没成要问系统，滚动线程不问，由看护队列来问。
    private func explainRefusal(of turn: Turn) {
        let state = denial ?? .refused(.blocked)
        cut(turn) { _ in state }
    }
    /// 会话没关、这一代没断开。在锁里问才作数。
    private func isLive(_ turn: Turn) -> Bool { !isStopped.load(ordering: .acquiring) && !turn.isCut.load(ordering: .acquiring) }

    // MARK: 断开与收尾

    func cancel() {
        let turn = gate.withLock { gate in
            isStopped.store(true, ordering: .releasing)
            gate.state = .off
            if let turn = gate.turn, !turn.isCut.load(ordering: .relaxed) {
                gate.port?.disable()
                turn.isCut.store(true, ordering: .releasing)
            }
            // 这一代早就断开了也接着往下走：看护可能正要起新的一代，靠上面的 `isStopped` 拦住。
            return gate.turn
        }
        turn?.thread.leave()
        endWatch()
        announce()
    }
    /// 从外面断开一代，不置会话级标志。`state` 在锁里算，只能是自己的代码。
    /// - Returns: 假是它已经断开过，或者会话已经关了。
    @discardableResult private func cut(_ turn: Turn, _ state: (inout Gate) -> ScrollState) -> Bool {
        let new = gate.withLock { gate -> ScrollState? in
            guard isLive(turn) else { return nil }
            gate.port?.disable()
            turn.isCut.store(true, ordering: .releasing)
            gate.state = state(&gate)
            return gate.state
        }
        guard let new else { return false }
        turn.thread.leave()
        if new != .starting { endWatch() }
        announce()
        return true
    }
    private func endWatch() {
        let watch = gate.withLock { gate in defer { gate.watch = nil }; return gate.watch }
        watch?.timer.cancel()
        watch?.hold.release()
    }
    func finish() async -> Bool {
        await withCheckedContinuation { waiter in
            let id = UUID()
            let isAlive = gate.withLock { gate in
                if gate.isAlive { gate.waiters[id] = waiter }
                return gate.isAlive
            }
            guard isAlive else { return waiter.resume(returning: true) }
            // 不用看护队列计时，它可能正等着旧线程。
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + Self.farewell) { [self] in
                gate.withLock { $0.waiters.removeValue(forKey: id) }?.resume(returning: false)
            }
        }
    }

    // MARK: 看护，都在 `queue` 上

    /// 醒来了。可能比看护晚到主线程，所以时长还要靠休眠时停走的时钟。
    func wake() { isRebasing.store(true, ordering: .releasing) }

    func check() {
        // 醒来后的第一次只重新起算，不下结论。
        if isRebasing.exchange(false, ordering: .acquiringAndReleasing) { floor = kit.time.now(); return }
        guard let turn = gate.withLock({ $0.turn }), isLive(turn) else { return }
        if let since = turn.thread.busySince {
            let start = max(since, floor), now = kit.time.now()
            if now > start, now - start > UInt64(Self.patience) * 1_000_000 { cut(turn) { _ in .failed }; return }
        }
        if let state = denial { cut(turn) { _ in state }; return }
        judgePosting(isNews: false)
        let isOpen = gate.withLock { gate in
            guard isLive(turn), let port = gate.port else { return true }   // 还在建，或刚刚断开
            return port.isEnabled
        }
        if !isOpen { reopen(after: turn) }
    }
    private func reopen(after turn: Turn) {
        let now = kit.time.now()
        guard cut(turn, { Self.admit(now, in: &$0) ? .starting : .failed }), state == .starting else { return }
        // 旧线程没退出就不重开：同一时刻只有一代线程活着。
        if turn.thread.waitForExit(.milliseconds(Self.patience)) { return startTurn() }
        gate.withLock { if !isStopped.load(ordering: .relaxed) { $0.state = .failed } }
        endWatch()
        announce()
    }
    /// 还能不能再开一次；能就记上一笔。
    private static func admit(_ now: UInt64, in gate: inout Gate) -> Bool {
        gate.reopened.removeAll { now &- $0 >= window }
        guard gate.reopened.count < reopenings else { return false }
        gate.reopened.append(now)
        return true
    }

    // MARK: 规则、余量、时钟与投递

    func update(_ policy: ScrollPolicy) {
        drive.offer(policy)
        nudge()
    }
    func clear() {
        drive.unprove()
        nudge()
    }
    /// 滚动线程碰下一件事之前本来就会先办，这一声是让它现在就办，把时钟和定时器停掉。
    private func nudge() {
        guard !isStopped.load(ordering: .acquiring) else { return }
        turn?.thread.post { [drive] in drive.settle() }
    }
    /// 屏幕变了，或者刚醒来：整批换新，不改旧的。
    @MainActor func renewClocks() {
        clear()
        supplyClocks(isRepair: false)
    }
    private func requestClocks(isRepair: Bool) { Task { @MainActor in supplyClocks(isRepair: isRepair) } }
    /// 时钟只能在主线程建，建好交给滚动线程，之后主线程不再碰。
    @MainActor private func supplyClocks(isRepair: Bool) {
        guard let turn, isLive(turn) else { return }
        let clocks = kit.clocks.make()
        turn.thread.post { [drive] in drive.adopt(clocks, isRepair: isRepair) }
    }
    /// 宿主说授权可能变了。
    @MainActor func reviewPosting() {
        if let turn, isLive(turn) { judgePosting(isNews: true) }
    }
    /// 离开「不能投递」时时钟要重新证明；先留话再改标志，中间来的一格才不会被吞。
    /// - Parameter isNews: 宿主报来的，不是看护自己问的。
    private func judgePosting(isNews: Bool) {
        let canPost = kit.trust.canPost, posting = drive.posting, isLeaving = posting.standing == .refused && (canPost || isNews)
        if isLeaving { drive.unprove() }
        if isNews { posting.judgeAgain(canPost) } else { posting.hear(canPost) }
        if isLeaving { nudge(); announce() }
    }

    // MARK: 回调，在滚动线程上

    /// 不写日志，不碰主线程，除了重新启用时的端口锁不取别的锁。
    /// - Returns: 吞不吞。
    private func receive(_ type: CGEventType, _ event: CGEvent?, _ turn: Turn) -> Bool {
        turn.thread.perform(ended: { timings.record($0); drive.took($0) }) {
            guard isLive(turn) else { return false }
            switch type {
            case .tapDisabledByTimeout, .tapDisabledByUserInput: enableAgain(turn)
            case .scrollWheel: if let event { return drive.receive(event) }
            default: break
            }
            return false
        }
    }
    /// 系统把拦截器停了。次数用完就断开，免得反复冻住用户的滚轮。
    private func enableAgain(_ turn: Turn) {
        let now = kit.time.now()
        let isOver = gate.withLock { gate in
            guard isLive(turn), let port = gate.port else { return false }
            if Self.admit(now, in: &gate) { port.enable(); return false }
            port.disable()
            turn.isCut.store(true, ordering: .releasing)
            gate.state = .failed
            return true
        }
        guard isOver else { return }
        turn.thread.leave()
        endWatch()
        announce()
    }

    // MARK: 告诉组件

    /// 只说「变了」，到主线程上再读现在是什么，所以先后不会颠倒，中间一闪而过的也不报。
    private func announce() { Task { @MainActor in tell() } }
    @MainActor private func tell() {
        let state = state
        if state != told {
            told = state
            onChange?(state)
        }
        // 关掉以后不再有变化，不留着组件，也不再看有哪些应用。
        if state == .off { onChange = nil; directory.stop() }
        if isGone { onGone(self) }
    }
}
