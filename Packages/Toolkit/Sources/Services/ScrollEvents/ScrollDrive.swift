import CoreGraphics
import Synchronization

/// 把一格变成一串小步：吞不吞、出帧、投递、核对投递，以及哪样坏了转直通（规格第 2 至 6、8 节）。会话里一份，换代时接着用。
///
/// `@unchecked`：除了标明「任何线程」的，都只有滚动线程碰；同一时刻只有一条，换代时前一条已经退出。
///
/// 「有时钟」不等于「在出帧」：每块屏的 `proof` 只看最近一次放开后真的来没来过一帧。吞掉一格之前要先有这个证明，
/// 证明只由下一格想平滑的滚动去触发，没人滚就什么也不做。
final class ScrollDrive: @unchecked Sendable {
    /// 没来帧以后隔多久才再试，纳秒。
    static let pause: UInt64 = 1_000_000_000
    /// 单次回调超过这么久记一次；`window` 里满 `enough` 次就不再平滑。
    static let slowness: UInt64 = 20_000_000, window: UInt64 = 60_000_000_000
    /// 连着几次才算数。
    static let enough = 3

    private final class Screen {
        enum Proof { case none, good, failed }
        let clock: any ScrollClock
        var proof: Proof
        init(_ clock: any ScrollClock, _ proof: Proof) { self.clock = clock; self.proof = proof }
    }
    private final class PolicyBox: Sendable { let policy: ScrollPolicy; init(_ policy: ScrollPolicy) { self.policy = policy } }
    /// 这一代的几样，线程退出时放掉。
    private struct Turn { let thread: ScrollThread, isLive: () -> Bool, onChange: () -> Void, askForClocks: () -> Void }

    private let kit: ScrollKit, directory: ScrollDirectory
    let posting: ScrollPosting

    // MARK: 任何线程

    /// 还没被滚动线程取走的新规则。谁换出来归谁放掉，所以不用锁。
    private let incoming = Atomic<Unmanaged<PolicyBox>?>(nil), isUnproving = Atomic(false), faultCount = Atomic(0), troubles = Atomic<UInt8>(0)

    init(_ policy: ScrollPolicy, kit: ScrollKit, directory: ScrollDirectory) {
        self.policy = policy; glide = policy.glide; self.kit = kit; self.directory = directory; posting = ScrollPosting(kit.trust.canPost)
    }
    deinit { incoming.exchange(nil, ordering: .acquiringAndReleasing)?.release() }

    /// 换规则，连带清余量。滚动线程碰下一件事之前就会先换上。
    func offer(_ policy: ScrollPolicy) {
        // 换出来的是滚动线程还没取走的那份，没人用过，当场放掉。
        incoming.exchange(Unmanaged.passRetained(PolicyBox(policy)), ordering: .acquiringAndReleasing)?.release()
    }
    /// 清余量，时钟回到「未证明」。同样在碰下一件事之前先办。
    func unprove() { isUnproving.store(true, ordering: .releasing) }
    /// 改写后读回不对、小步写不上标记、探针做不出来的次数。
    var faults: Int { faultCount.load(ordering: .relaxed) }
    /// 该告诉用户的直通；几种同时成立只报最前面的。
    var trouble: ScrollState.Reason? {
        if posting.isRefused { return .post }
        let bits = troubles.load(ordering: .acquiring)
        return [ScrollState.Reason.slow, .clock, .mark].first { bits & Self.bit($0) != 0 }
    }
    private static func bit(_ reason: ScrollState.Reason) -> UInt8 {
        switch reason { case .post: 0; case .slow: 1; case .clock: 2; case .mark: 4 }
    }

    // MARK: 只在滚动线程上

    private var turn: Turn?, policy: ScrollPolicy, glide: any ScrollGlide
    private var screens: [Screen] = []
    /// 放开着的那一块；`isTrying` 是只为看它来不来帧，没有吞过东西。
    private var active: Screen?, isTrying = false, lastFrame: Double?, waiting: (any ScrollAlarm)?
    /// 正在走的这一段：做好标记的样本、给谁、行的余数。`sample` 为空就是没有在走的。
    private var sample: CGEvent?, pid: Int32 = 0, owed: (vertical: Int64, horizontal: Int64) = (0, 0)
    /// 核对投递的定时器，有它就是探针已经发出去、还在等。清余量、走完都不撤它。
    private var checking: (any ScrollAlarm)?
    /// 上次放开时钟的时刻；连着几次没来帧（`dry` 来一帧就清，`misses` 平滑成功一段才清）；连着几格写不上标记。
    private var triedAt: UInt64 = 0, dry = 0, misses = 0, unmarked = 0, isAsking = false
    private var slowTimes: [UInt64] = [], wasWanted = false

    func begin(on thread: ScrollThread, isLive: @escaping () -> Bool, onChange: @escaping () -> Void, askForClocks: @escaping () -> Void) {
        turn = Turn(thread: thread, isLive: isLive, onChange: onChange, askForClocks: askForClocks)
    }
    /// 线程退出前：丢余量，撤定时器，时钟失效。
    func end() {
        drop()
        checking?.cancel()
        checking = nil
        for screen in screens { screen.clock.invalidate() }
        screens = []; isAsking = false; turn = nil
    }
    /// 办掉别的线程留的话。每件事开头都先叫它，所以换了规则、清了余量之后，旧余量一步也走不出去。
    func settle() {
        if let new = incoming.exchange(nil, ordering: .acquiringAndReleasing) {
            drop()
            policy = new.takeRetainedValue().policy; glide = policy.glide
        }
        if isUnproving.exchange(false, ordering: .acquiringAndReleasing) {
            drop()
            for screen in screens { screen.proof = .none }
        }
    }
    /// 主线程送来新的一整套时钟，旧的失效。
    /// - Parameter isRepair: 因为没来帧才重建的，仍要隔够时间、来过一帧才算数。
    func adopt(_ clocks: [any ScrollClock], isRepair: Bool) {
        guard let thread = turn?.thread else { return }
        settle()
        if isRepair {
            isAsking = false
            // 送来得太晚，旧的已经又在试了：先用旧的，再不来帧会再要一套。
            if active != nil { return clocks.forEach { $0.invalidate() } }
        }
        drop()
        for screen in screens { screen.clock.invalidate() }
        screens = clocks.map { clock in
            let screen = Screen(clock, isRepair ? .failed : .none)
            clock.attach { [unowned self, unowned screen] time in thread.perform { frame(of: screen, at: time) } }
            return screen
        }
    }

    // MARK: 一格

    /// - Returns: 吞不吞。不吞的已经改好，直接放行。
    func receive(_ event: CGEvent) -> Bool {
        settle()
        switch ScrollWheel.kind(of: event) {
        case .probe: hear(); return true          // 不管在不在核对，都不让它到自己的窗口里
        case .marked, .own, .foreign, .empty: return false
        case .gesture: drop(); return false       // 让位给触控板
        case .notch: break
        }
        let sample = ScrollWheel.sample(event, for: directory.target(of: ScrollWheel.pid(of: event))), decision = policy.decide(sample)
        wasWanted = decision.animate
        let isWritten = decision.flip.isEmpty || ScrollWheel.flip(event, decision.flip)
        if !isWritten { faultCount.wrappingAdd(1, ordering: .relaxed) }
        // 不平滑的（带 ⌘ 或 ⌃、排除的应用、Dock 等）和还没查到是谁的，都先清掉没走完的。
        guard decision.animate, sample.target.pid > 0, sample.target.isKnown else { drop(); return false }
        if pid != sample.target.pid { forget(); pid = sample.target.pid }
        let isTaken = isWritten && take(event, sample, decision.flip)
        // 换了应用，旧的已经丢掉，新的又没接过来：没有东西可走了。
        if self.sample == nil, !isTrying { rest() }
        return isTaken
    }
    /// 吞掉之前的几个条件，缺一个就放行。曲线最后问：前面有一条不成立就不动它。
    private func take(_ event: CGEvent, _ sample: ScrollSample, _ flip: ScrollAxes) -> Bool {
        guard isLive else { return false }
        let standing = posting.standing
        if standing == .pending || standing == .retrying { check() }
        // 「待证实」时接着往下试时钟，两件事一起做，不多耽误一格。
        guard standing != .refused, standing != .retrying, !has(.slow), !isTrying else { return false }
        // 一段滚动中途不换屏。
        guard let screen = (self.sample == nil ? nil : active) ?? screen(at: event.location) else { return false }
        guard screen.proof == .good else {
            if screen.proof == .none || kit.time.now() &- triedAt >= Self.pause { release(screen); isTrying = true }
            return false
        }
        guard standing != .pending else { return false }
        guard let marked = ScrollWheel.marked(event, by: kit.markings) else {
            unmarked += 1
            if unmarked >= Self.enough { set(.mark, true) }
            return false
        }
        unmarked = 0
        set(.mark, false)
        guard glide.add(sample, flip: flip) else { return false }
        self.sample = marked
        if active !== screen { release(screen) }
        return true
    }
    /// 回调用了多久。只算想平滑的那些：没开平滑的人不该看到「平滑停了」。
    func took(_ nanoseconds: UInt64) {
        defer { wasWanted = false }
        guard wasWanted, nanoseconds > Self.slowness, !has(.slow) else { return }
        let now = kit.time.now()
        slowTimes.removeAll { now &- $0 >= Self.window }
        slowTimes.append(now)
        if slowTimes.count >= Self.enough { set(.slow, true) }
    }

    // MARK: 时钟

    private func screen(at point: CGPoint) -> Screen? { screens.first { $0.clock.bounds.contains(point) } ?? screens.first }
    private func release(_ screen: Screen) {
        rest()
        active = screen; lastFrame = nil; triedAt = kit.time.now()
        waiting = alarm(.frame) { [unowned self] in starve() }
        screen.clock.resume()
    }
    /// 暂停时钟，等帧的定时器一起撤。
    private func rest() {
        active?.clock.pause()
        active = nil; isTrying = false
        waiting?.cancel()
        waiting = nil
    }
    private func frame(of screen: Screen, at time: Double) {
        guard isLive else { return }
        settle()
        guard active === screen else { return }
        dry = 0
        set(.clock, false)
        if isTrying { screen.proof = .good; return rest() }
        let step = glide.step(lastFrame.map { time - $0 } ?? screen.clock.frame)
        lastFrame = time
        send(step.pixels, isLast: step.isLast)
        if step.isLast { misses = 0; sample = nil; owed = (0, 0); rest() } else { waiting?.push() }
    }
    /// 到点没来帧：吞过的一次补给原来的目标，之后的都放行。
    private func starve() {
        settle()
        guard let screen = active else { return }
        screen.proof = .failed
        rest()
        if sample != nil {
            let left = glide.rest()
            if directory.target(of: pid).isKnown { send(left, isLast: true) }   // 目标退出了就丢掉
            forget()
        }
        dry += 1; misses += 1
        if misses >= Self.enough { set(.clock, true) }
        if dry > 1, !isAsking { isAsking = true; turn?.askForClocks() }
    }

    // MARK: 小步

    private func send(_ pixels: ScrollVector, isLast: Bool) {
        let whole = (vertical: Self.whole(pixels.vertical), horizontal: Self.whole(pixels.horizontal))
        let lines = (vertical: Self.lines(whole.vertical, &owed.vertical, isLast), horizontal: Self.lines(whole.horizontal, &owed.horizontal, isLast))
        let deltas = ScrollDeltas(lines: lines, pixels: whole, fixed: (Double(whole.vertical) / 10, Double(whole.horizontal) / 10))
        guard !deltas.isZero, let sample else { return }
        guard let step = ScrollWheel.step(from: sample, deltas, at: kit.time.now(), by: kit.markings) else {
            faultCount.wrappingAdd(1, ordering: .relaxed)
            return
        }
        guard isLive else { return }
        kit.poster.post(step, to: pid)
    }
    /// 不信任曲线给的数：不是有限数的当零，太大的夹住，免得转整数时崩溃。
    private static func whole(_ value: Double) -> Int64 { value.isFinite ? Int64(min(max(value, -100_000), 100_000).rounded()) : 0 }
    /// 每满 10 像素一行，余数留账；换了方向余数作废；收尾那一步四舍五入后清零。
    private static func lines(_ pixels: Int64, _ owed: inout Int64, _ isLast: Bool) -> Int64 {
        if owed.signum() * pixels.signum() < 0 { owed = 0 }
        owed += pixels
        let lines = isLast ? Int64((Double(owed) / 10).rounded()) : owed / 10
        owed = isLast ? 0 : owed - lines * 10
        return lines
    }

    // MARK: 核对投递

    /// 给自己发一个探针，看它绕不绕得回来。同时最多一个；做不出来就等下一格再试。
    private func check() {
        guard checking == nil else { return }
        guard let probe = ScrollWheel.probe(by: kit.makeProbe, at: kit.time.now()) else {
            faultCount.wrappingAdd(1, ordering: .relaxed)
            return
        }
        checking = alarm(.echo) { [unowned self] in checked(false) }
        kit.poster.post(probe, to: getpid())
    }
    /// 自己的拦截器收到探针。没在核对时不作数，到点以后才到的也一样。
    private func hear() {
        guard let checking else { return }
        checking.cancel()
        checked(true)
    }
    private func checked(_ isHeard: Bool) {
        checking = nil
        let wasRefused = posting.isRefused
        posting.settle(isHeard)
        guard posting.isRefused != wasRefused else { return }
        // 没通过的，正在走的照常走完；离开「不能投递」的，时钟要重新证明。
        if wasRefused { unprove(); settle() }
        turn?.onChange()
    }

    // MARK: 零碎

    /// 清余量：距离、速度、各种小数差额和样本一起。
    private func forget() { sample = nil; owed = (0, 0); pid = 0; glide.clear() }
    private func drop() { forget(); rest() }

    private var isLive: Bool { turn?.isLive() ?? false }
    private func alarm(_ wait: ScrollWait, _ body: @escaping () -> Void) -> (any ScrollAlarm)? {
        turn.map { turn in kit.alarms.set(wait, on: turn.thread) { if turn.isLive() { body() } } }
    }
    private func has(_ reason: ScrollState.Reason) -> Bool { troubles.load(ordering: .relaxed) & Self.bit(reason) != 0 }
    private func set(_ reason: ScrollState.Reason, _ isOn: Bool) {
        guard has(reason) != isOn else { return }
        if isOn { troubles.bitwiseOr(Self.bit(reason), ordering: .releasing) } else { troubles.bitwiseAnd(~Self.bit(reason), ordering: .releasing) }
        turn?.onChange()
    }
}
