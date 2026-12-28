import Contracts
import CoreGraphics
import Foundation
@testable import ScrollEvents
import Synchronization
import Testing
import ToolkitTestSupport

/// 简单的曲线：每帧走剩下的一半，进位到整数。60 像素走 30、15、8、4、2、1。真正的曲线在组件里。
struct Half: ScrollGlide {
    struct Axis {
        var left = 0.0
        mutating func add(_ value: Double) { if left * value < 0 { left = 0 }; left += value }
        mutating func step() -> Double { let out = (left.magnitude / 2).rounded(.up) * (left < 0 ? -1 : 1); left -= out; return out }
    }
    var vertical = Axis(), horizontal = Axis()
    /// 卡在出帧里用。
    var before: @Sendable () -> Void = {}
    mutating func add(_ sample: ScrollSample, flip: ScrollAxes) -> Bool {
        guard sample.pixels != .zero else { return false }
        vertical.add(sample.pixels.vertical * (flip.contains(.vertical) ? -1 : 1))
        horizontal.add(sample.pixels.horizontal * (flip.contains(.horizontal) ? -1 : 1))
        return true
    }
    mutating func step(_ seconds: Double) -> (pixels: ScrollVector, isLast: Bool) {
        before()
        let out = ScrollVector(vertical: vertical.step(), horizontal: horizontal.step())
        return (out, vertical.left == 0 && horizontal.left == 0)
    }
    mutating func rest() -> ScrollVector { defer { clear() }; return ScrollVector(vertical: vertical.left, horizontal: horizontal.left) }
    mutating func clear() { vertical = Axis(); horizontal = Axis() }
}
/// 什么也不改，只记下每帧隔了多久。
private struct Paced: ScrollGlide {
    let seen: Mutexed<[Double]>
    mutating func add(_ sample: ScrollSample, flip: ScrollAxes) -> Bool { true }
    mutating func step(_ seconds: Double) -> (pixels: ScrollVector, isLast: Bool) { seen.set(seen.value + [seconds]); return (.zero, false) }
    mutating func rest() -> ScrollVector { .zero }
    mutating func clear() {}
}
extension ScrollPolicy {
    /// 两个轴都反，也平滑；带 ⌘ 的不平滑。
    static let smooth = ScrollPolicy(glide: Half()) { ScrollDecision(flip: [.vertical, .horizontal], animate: !$0.modifiers.contains(.command)) }
}
/// 竖向滚这么多像素的一格，行数至少 1。
func tick(_ pixels: Int64 = 60, to pid: Int32 = 42, at point: CGPoint = CGPoint(x: 10, y: 10), _ flags: CGEventFlags = []) -> CGEvent {
    let event = ScrollWheel.make(lines: (pixels < 0 ? -1 : 1, 0), target: pid)!
    event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: pixels)
    event.location = point
    event.flags = flags
    return event
}
/// 与这个小步一样，只是没有标记。标记写过一次就改不掉，所以另造一条，不能在副本上抹。
private func bare(_ step: FakePoster.Step, from source: Int64 = 0) -> CGEvent {
    let event = tick(0)
    step.deltas.write(to: event)
    event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    event.setIntegerValueField(.eventSourceUnixProcessID, value: source)
    return event
}

@MainActor @Suite struct 平滑 {
    let rig = Rig()
    private var steps: [FakePoster.Step] { rig.poster.steps }

    /// 开始，等时钟送到滚动线程。目标 42、43 都认得。
    private func start(_ policy: ScrollPolicy = .smooth) async throws -> (run: ScrollRun, port: FakePort) {
        await rig.apps.set([RunningApp(pid: 42, bundleID: "test.a", path: nil), RunningApp(pid: 43, bundleID: "test.b", path: nil)])
        let (run, port) = try await rig.running(policy)
        try #require(await eventually { rig.clocks.all.last?.now.loop != nil && run.isIdle })
        return (run, port)
    }
    /// 开始，并让第一格把时钟证明好。
    private func ready(_ policy: ScrollPolicy = .smooth) async throws -> (run: ScrollRun, port: FakePort, clock: FakeClock) {
        let (run, port) = try await start(policy), clock = try #require(rig.clocks.all.last)
        try prove(port, clock)
        return (run, port, clock)
    }
    /// 滚一格只为试时钟，来一帧。
    private func prove(_ port: FakePort, _ clock: FakeClock) throws {
        try #require(!port.swallows(tick()))
        try #require(clock.isRunning)
        clock.beat()
        try #require(!clock.isRunning)
    }
    /// 等留给滚动线程的话都办完。
    private func settle(_ run: ScrollRun) {
        let done = DispatchSemaphore(value: 0)
        run.turn?.thread.post { done.signal() }
        #expect(done.wait(timeout: .now() + 5) == .success)
    }
    private func close(_ run: ScrollRun) async {
        run.cancel()
        #expect(await run.finish())
        #expect(rig.taps.alive == 0 && rig.ledger.entries().isEmpty)
        #expect(rig.clocks.all.allSatisfy { !$0.isRunning && $0.now.thread == nil || $0.now.invalidated == [$0.now.thread] })
        #expect(rig.alarms.pending(.frame).isEmpty && rig.alarms.pending(.echo).isEmpty)
    }
    private func echo(_ port: FakePort) { rig.poster.state.withLock { $0.echo = { port.send(.scrollWheel, $0) } } }

    // MARK: 一段滚动

    @Test func 第一格只改方向_来过一帧才开始平滑() async throws {
        let (run, port) = try await start(), clock = try #require(rig.clocks.all.first), first = tick()
        #expect(!clock.isRunning && rig.alarms.made(.frame) == 0)       // 没人滚就不去试
        #expect(!port.swallows(first) && ScrollDeltas(first).pixels.vertical == -60)
        #expect(clock.isRunning)
        let second = tick()
        #expect(!port.swallows(second) && ScrollDeltas(second).pixels.vertical == -60)   // 还没来帧
        clock.beat()
        #expect(!clock.isRunning && rig.alarms.pending(.frame).isEmpty && steps.isEmpty)
        #expect(port.swallows(tick()) && clock.isRunning)
        clock.beat(6)
        #expect(!clock.isRunning && rig.poster.total == -60 && steps.count == 6 && rig.alarms.pending(.frame).isEmpty)
        #expect(rig.alarms.made(.echo) == 0 && rig.poster.probes.isEmpty && run.state == .running)   // 系统答「能」时从不核对
        await close(run)
    }
    @Test func 小步的样子() async throws {
        let (run, port, clock) = try await ready()
        #expect(port.swallows(tick(60, at: CGPoint(x: 12, y: 34), .maskShift)))
        for _ in 0..<6 { rig.time.pass(16); clock.beat() }
        #expect(steps.map(\.deltas.pixels.vertical) == [-30, -15, -8, -4, -2, -1])
        #expect(steps.map(\.deltas.lines.vertical) == [-3, -1, -1, 0, 0, -1])
        #expect(steps.reduce(0) { $0 + $1.deltas.lines.vertical } == -6)
        #expect(abs(steps.reduce(0) { $0 + $1.deltas.fixed.vertical } + 6) < 0.001)   // 定点只有 1/65536 的精度
        for step in steps {
            let event = step.event
            #expect(step.pid == 42 && event.location == CGPoint(x: 12, y: 34) && event.flags.contains(.maskShift))
            #expect(event.getIntegerValueField(.eventSourceUserData) == ScrollWheel.mark && event.getIntegerValueField(.scrollWheelEventIsContinuous) == 1)
            #expect(event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0 && event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0)
            #expect(step.deltas.pixels.horizontal == 0 && step.deltas.lines.horizontal == 0)
        }
        let times = steps.map(\.event.timestamp)
        #expect(times == times.sorted() && times.last == rig.time.now() && Set(times).count == 6)
        await close(run)
    }
    /// 真的事件字段。四个只认小数：按整数读总是 0，拿它断言等于没测。
    @Test(arguments: 0..<3) func 小步里整格的四个字段都是零_六个位移与标记不受影响(_ way: Int) async throws {
        func totals(_ event: CGEvent) -> [Double] { ScrollWheel.totals.map(event.getDoubleValueField) }
        #expect(ScrollWheel.totals.map(\.rawValue).sorted() == [175, 176, 177, 178])
        func full() -> CGEvent {
            let event = tick(60)
            for (index, field) in ScrollWheel.totals.enumerated() { event.setDoubleValueField(field, value: Double(index) + 4.5) }
            return event
        }
        let (run, port, clock) = try await ready(), first = full()
        rig.markings.set([ScrollWheel.markings[way]])
        #expect(totals(first) == [4.5, 5.5, 6.5, 7.5] && port.swallows(first))
        #expect(totals(first) == [4.5, 5.5, 6.5, 7.5])                      // 原来那一格不动
        clock.beat(6)
        #expect(steps.count == 6 && steps.allSatisfy { totals($0.event) == [0, 0, 0, 0] && ScrollWheel.kind(of: $0.event) == .marked })
        #expect(steps.map(\.deltas.pixels.vertical) == [-30, -15, -8, -4, -2, -1] && steps.map(\.deltas.lines.vertical) == [-3, -1, -1, 0, 0, -1])
        #expect(zip(steps, [-3, -1.5, -0.8, -0.4, -0.2, -0.1]).allSatisfy { abs($0.deltas.fixed.vertical - $1) < 0.001 })
        // 只反转就放行的那一格也不动。
        run.clear()
        let passed = full()
        #expect(!port.swallows(passed) && ScrollDeltas(passed).pixels.vertical == -60 && totals(passed) == [4.5, 5.5, 6.5, 7.5])
        await close(run)
    }
    @Test(arguments: [(25, 3), (8, 1), (4, 0), (100, 10)] as [(Int64, Int64)]) func 行的余数收尾时四舍五入(_ pixels: Int64, _ lines: Int64) async throws {
        let (run, port, clock) = try await ready()
        #expect(port.swallows(tick(-pixels)))
        clock.beat(12)
        #expect(rig.poster.total == pixels && steps.reduce(0) { $0 + $1.deltas.lines.vertical } == lines)
        await close(run)
    }
    @Test func 第一帧按这块屏的一帧算_之后看实际间隔() async throws {
        let seen = Mutexed<[Double]>([])
        let (run, port, clock) = try await ready(ScrollPolicy(glide: Paced(seen: seen)) { _ in ScrollDecision(animate: true) })
        #expect(port.swallows(tick()))
        clock.beat(); clock.beat(after: 0.03); clock.beat(after: 0.005)
        #expect(zip(seen.value, [1.0 / 60, 0.03, 0.005]).allSatisfy { abs($0 - $1) < 1e-9 } && seen.value.count == 3)
        #expect(rig.alarms.pending(.frame).map { $0.pushes.load(ordering: .relaxed) } == [3])   // 每来一帧往后推
        await close(run)
    }
    @Test func 两块屏按位置选时钟_中途换屏不换() async throws {
        rig.clocks.screens.set([(CGRect(x: 0, y: 0, width: 1000, height: 1000), 1.0 / 60), (CGRect(x: 1000, y: 0, width: 1000, height: 1000), 1.0 / 144)])
        let seen = Mutexed<[Double]>([]), right = CGPoint(x: 1500, y: 10)
        let (run, port) = try await start(ScrollPolicy(glide: Paced(seen: seen)) { _ in ScrollDecision(animate: true) }), a = rig.clocks.all[0], b = rig.clocks.all[1]
        try prove(port, a)
        // 另一块没证明过，不吞。
        #expect(!port.swallows(tick(at: right)) && b.isRunning && !a.isRunning)
        b.beat()
        #expect(port.swallows(tick(at: right)) && b.isRunning && !a.isRunning)
        b.beat()
        #expect(abs((seen.value.last ?? 0) - 1.0 / 144) < 1e-9)
        #expect(port.swallows(tick()) && b.isRunning && !a.isRunning)       // 走到一半指针到了左边
        run.update(ScrollPolicy(glide: Paced(seen: seen)) { _ in ScrollDecision(animate: true) })
        #expect(port.swallows(tick()) && a.isRunning && !b.isRunning)       // 新的一段才换
        a.beat()
        #expect(abs((seen.value.last ?? 0) - 1.0 / 60) < 1e-9)
        await close(run)
    }

    // MARK: 吞之前的七个条件

    @Test(arguments: ["都齐", "正在关闭", "时钟没证明", "待证实", "不能投递", "标记写不上", "应用没查到", "回调变慢", "曲线没收下"]) func 缺一个就改好放行(_ missing: String) async throws {
        let stop = Mutexed<ScrollRun?>(nil)
        let (run, port, _) = try await ready(ScrollPolicy(glide: Half()) { _ in stop.value?.cancel(); return ScrollDecision(flip: .vertical, animate: true) })
        var event = tick()
        switch missing {
        case "正在关闭": stop.set(run)
        case "时钟没证明": run.clear()
        case "待证实":
            rig.trust.canPost = false
            run.review()
        case "不能投递":
            rig.trust.canPost = false
            run.review()
            #expect(!port.swallows(tick()))
            rig.alarms.fire(.echo)
            #expect(run.state == .passthrough(.post))
        case "标记写不上": rig.markings.set([])
        case "应用没查到": event = tick(to: 99)
        case "回调变慢": try slow(port)
        case "曲线没收下":
            event = tick(0)
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 1)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 0)
        default: break
        }
        let old = ScrollDeltas(event), count = steps.count
        #expect(port.swallows(event) == (missing == "都齐"))
        #expect(ScrollDeltas(event) == old.flipped(.vertical))
        #expect(steps.count == count)
        stop.set(nil)
        await close(run)
    }
    /// 三次超过 20 毫秒的回调。只在平滑的规则里才算。
    private func slow(_ port: FakePort) throws {
        // 时刻由定时跳着走：在标记那一步里过去 21 毫秒。
        let time = rig.time, real = rig.markings.value
        rig.markings.set([{ event in time.pass(21); return real[0](event) }])
        for _ in 0..<3 { #expect(port.scroll(tick())) }
        rig.markings.set(real)
    }

    // MARK: 什么时候清余量

    enum Clearing: String, CaseIterable { case 反方向, 换应用, 带命令键, 触控板, 换规则, 清一次, 锁屏, 休眠, 唤醒, 换屏, 关闭 }
    @Test(arguments: Clearing.allCases) func 清余量(_ way: Clearing) async throws {
        await rig.apps.set([RunningApp(pid: 42, bundleID: "test.a", path: nil), RunningApp(pid: 43, bundleID: "test.b", path: nil)])
        let events = FakeSystemEvents(), center = ScrollCenter(kit: rig.kit, events: events)
        let run = try #require(try center.begin(.smooth, for: rig.ledger.host) { _ in } as? ScrollRun)
        try #require(await eventually { rig.clocks.all.last?.now.loop != nil && run.state == .running && run.isIdle })
        let port = try #require(rig.taps.ports.last), clock = try #require(rig.clocks.all.last)
        try prove(port, clock)
        #expect(port.swallows(tick(-60)))
        clock.beat()                       // 走了 30，行的账上没有余数
        clock.beat()                       // 走了 15，欠 5
        #expect(rig.poster.total == 45 && clock.isRunning)
        let before = steps.count
        /// 停下以后旧余量一步也没有，时钟与定时器也停了。
        func expectNothingLeft() {
            #expect(!clock.isRunning && rig.alarms.pending(.frame).isEmpty)
            for clock in rig.clocks.all { clock.beat(3) }
            #expect(steps.count == before)
        }
        switch way {
        case .反方向:
            #expect(port.swallows(tick(8)) && clock.isRunning)
            clock.beat(6)
            #expect(rig.poster.total == 45 - 8)
            #expect(steps.dropFirst(before).reduce(0) { $0 + $1.deltas.lines.vertical } == -1)   // 旧的 5 没有混进来
        case .换应用:
            #expect(port.swallows(tick(-8, to: 43)) && clock.isRunning)
            clock.beat(6)
            let new = steps.dropFirst(before)
            #expect(new.allSatisfy { $0.pid == 43 } && new.reduce(0) { $0 + $1.deltas.pixels.vertical } == 8 && new.reduce(0) { $0 + $1.deltas.lines.vertical } == 1)
        case .带命令键:
            #expect(!port.swallows(tick(60, to: 42, at: .zero, .maskCommand)))
            expectNothingLeft()
            #expect(port.swallows(tick()))
        case .触控板:
            let touch = tick()
            touch.setIntegerValueField(.scrollWheelEventScrollPhase, value: 1)
            #expect(!port.swallows(touch) && ScrollDeltas(touch).pixels.vertical == 60)
            expectNothingLeft()
            #expect(port.swallows(tick()))
        case .换规则:
            run.update(.smooth)
            settle(run)
            expectNothingLeft()
            #expect(port.swallows(tick()))
        case .清一次, .锁屏, .休眠:
            if way == .清一次 { run.clear() } else { events.send(way == .锁屏 ? .locked : .willSleep) }
            settle(run)
            expectNothingLeft()
            #expect(rig.clocks.sets.value.count == 1)
            events.send(.unlocked)
            settle(run)
            #expect(!clock.isRunning)                       // 不等解锁，也不主动去试
            #expect(!port.swallows(tick()) && clock.isRunning)
        case .唤醒, .换屏:
            events.send(way == .唤醒 ? .didWake : .displaysChanged)
            settle(run)
            expectNothingLeft()
            let new = try #require(rig.clocks.all.last)
            #expect(rig.clocks.sets.value.count == 2 && !clock.now.isValid && new.now.resumes == 0)
            #expect(!port.swallows(tick()) && new.isRunning)
            new.beat()
            #expect(port.swallows(tick()))
        case .关闭:
            run.cancel()
            clock.beat(3)
            #expect(steps.count == before)
        }
        await close(run)
    }
    @Test func 自己的小步和别的软件平滑过的不清余量() async throws {
        let (run, port, clock) = try await ready()
        #expect(port.swallows(tick(-60)))
        clock.beat()
        #expect(!port.swallows(steps[0].event))
        let foreign = tick()
        foreign.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        #expect(!port.swallows(foreign))
        clock.beat(6)
        #expect(rig.poster.total == 60)
        await close(run)
    }

    // MARK: 时钟坏了

    @Test func 第一帧不来_后来的都放行_来一帧后恢复() async throws {
        let (run, port, clock) = try await ready()
        var passed: Int64 = 0
        #expect(port.swallows(tick()) && port.swallows(tick()))
        rig.alarms.fire(.frame)
        #expect(steps.map(\.deltas.pixels.vertical) == [-120] && steps[0].deltas.lines.vertical == -12 && !clock.isRunning)   // 一次补完
        for _ in 0..<3 {
            let event = tick()
            #expect(!port.swallows(event) && !clock.isRunning)      // 不到 1 秒，不去试
            passed += ScrollDeltas(event).pixels.vertical
        }
        rig.time.pass(1000)
        #expect(!port.swallows(tick()) && clock.isRunning)
        clock.beat()
        #expect(port.swallows(tick()))
        clock.beat(6)
        #expect(passed == -180 && rig.poster.total == -180 && run.state == .running)
        await close(run)
    }
    @Test func 中途停帧_剩下的一次补完_目标退出了就丢掉() async throws {
        let (run, port, clock) = try await ready()
        #expect(port.swallows(tick()))
        clock.beat(2)
        rig.alarms.fire(.frame)
        #expect(steps.map(\.deltas.pixels.vertical) == [-30, -15, -15] && steps.reduce(0) { $0 + $1.deltas.lines.vertical } == -6)
        rig.time.pass(1000)
        try prove(port, clock)
        #expect(port.swallows(tick()))
        clock.beat()
        await rig.apps.set([])
        rig.alarms.fire(.frame)
        #expect(steps.count == 4 && !clock.isRunning)
        await close(run)
    }
    /// 整段不让出主线程，等于主线程卡住：新时钟建不出来，沿用旧的，一格也不吞。
    @Test func 要重建时主线程卡住() async throws {
        let (run, port, old) = try await ready()
        #expect(port.swallows(tick()))
        func blocked() throws {
            rig.alarms.fire(.frame)
            #expect(rig.poster.total == -60)
            for _ in 0..<3 {
                rig.time.pass(1000)
                #expect(!port.swallows(tick()) && old.isRunning)
                rig.alarms.fire(.frame)
            }
            #expect(rig.clocks.sets.value.count == 1 && old.now.isValid && run.state == .passthrough(.clock))
        }
        try blocked()
        #expect(await eventually { rig.clocks.sets.value.count == 2 && rig.clocks.all[1].now.loop != nil })   // 只要了一套
        let new = rig.clocks.all[1]
        #expect(!old.now.isValid && new.now.resumes == 0)
        #expect(!port.swallows(tick()) && !new.isRunning)       // 新的也要隔够时间
        rig.time.pass(1000)
        try prove(port, new)
        #expect(run.state == .running && port.swallows(tick()))
        new.beat(6)
        #expect(rig.poster.total == -120)
        await close(run)
    }
    /// 新的送到时旧的正在试：先用旧的，它来了帧就一直用它。
    @Test func 新时钟送得太晚就不要() async throws {
        let (run, port, old) = try await ready()
        func late() throws {
            #expect(port.swallows(tick()))
            rig.alarms.fire(.frame)
            rig.time.pass(1000)
            #expect(!port.swallows(tick()))
            rig.alarms.fire(.frame)          // 连着第二次，要一套新的
            rig.time.pass(1000)
            #expect(!port.swallows(tick()) && old.isRunning)
        }
        try late()
        #expect(await eventually { rig.clocks.sets.value.count == 2 && rig.clocks.all[1].now.invalidated.count == 1 })
        #expect(old.isRunning && old.now.isValid && rig.clocks.all[1].now.thread == nil)
        old.beat()
        #expect(port.swallows(tick()))
        old.beat(6)
        #expect(rig.poster.total == -120)
        await close(run)
    }
    @Test func 连着三次没来帧才报_来一帧就消失() async throws {
        let (run, port) = try await start()
        for round in 1...4 {
            #expect(!port.swallows(tick()))
            let clock = try #require(rig.clocks.all.last { $0.isRunning })
            rig.alarms.fire(.frame)
            #expect(!clock.isRunning && run.state == (round < 3 ? .running : .passthrough(.clock)))
            rig.time.pass(1000)
            settle(run)
            await Task.yield()
            #expect(await eventually { rig.clocks.all.last?.now.loop != nil && run.isIdle })
        }
        #expect(!port.swallows(tick()))
        #expect(run.state == .passthrough(.clock))
        try #require(rig.clocks.all.last { $0.isRunning }).beat()
        #expect(run.state == .running)
        await close(run)
    }
    @Test func 熄屏十分钟没人滚_什么也不做() async throws {
        await rig.apps.set([RunningApp(pid: 42, bundleID: "test.a", path: nil)])
        let events = FakeSystemEvents(), center = ScrollCenter(kit: rig.kit, events: events)
        var states: [ScrollState] = []
        let run = try #require(try center.begin(.smooth, for: rig.ledger.host) { states.append($0) } as? ScrollRun)
        #expect(await eventually { states.last == .running && rig.clocks.all.last?.now.loop != nil && run.isIdle })
        let old = states
        events.send(.locked)
        settle(run)
        for _ in 0..<300 { rig.time.pass(2000); run.review() }
        #expect(rig.clocks.all.allSatisfy { $0.now.resumes == 0 } && rig.alarms.made(.frame) == 0 && states == old && run.state == .running)
        await close(run)
    }

    // MARK: 另外三种直通

    @Test func 标记写不上时换来源再新建_都不行才放行_连着三格才报() async throws {
        let real = ScrollWheel.markings, bare: ScrollWheel.Marking = { $0.copy() }
        let (run, port, clock) = try await ready()
        for ways in [real, [bare, real[1]], [bare, bare, real[2]]] {
            rig.markings.set(ways)
            let before = steps.count
            #expect(port.swallows(tick(60, at: CGPoint(x: 5, y: 6), .maskShift)))
            clock.beat(6)
            let new = steps.dropFirst(before)
            #expect(new.reduce(0) { $0 + $1.deltas.pixels.vertical } == -60 && new.count == 6)
            #expect(new.allSatisfy { $0.event.getIntegerValueField(.eventSourceUserData) == ScrollWheel.mark && $0.event.location == CGPoint(x: 5, y: 6) && $0.event.flags.contains(.maskShift) })
        }
        // 走到一半写不上了：在走的照常走完，后来的放行。
        #expect(port.swallows(tick()))
        clock.beat()
        for round in 1...3 {
            rig.markings.set([bare, bare, { _ in nil }])
            let event = tick()
            #expect(!port.swallows(event) && ScrollDeltas(event).pixels.vertical == -60)
            rig.markings.set(real)
            #expect(run.state == (round < 3 ? .running : .passthrough(.mark)))
        }
        clock.beat(5)
        #expect(rig.poster.total == -240 && run.state == .passthrough(.mark))
        #expect(port.swallows(tick()) && run.state == .running)        // 下一格写上了就好
        await close(run)
    }
    /// 真的事件字段。别人写过标记的一格，再写不生效也不报错，靠读回才发现，换成自己的来源就行。
    @Test func 别人写过标记的也做得出样本() async throws {
        let event = tick(60, at: CGPoint(x: 7, y: 8), [.maskShift, .maskAlternate])
        event.setIntegerValueField(.eventSourceUserData, value: 0x1234)
        let direct = try #require(ScrollWheel.markings[0](event))
        #expect(direct.getIntegerValueField(.eventSourceUserData) == 0x1234)
        for ways in [ScrollWheel.markings, [ScrollWheel.markings[1]], [ScrollWheel.markings[2]]] {
            let new = try #require(ScrollWheel.marked(event, by: ways))
            #expect(new.getIntegerValueField(.eventSourceUserData) == ScrollWheel.mark && new.getIntegerValueField(.eventTargetUnixProcessID) == 42)
            #expect(ScrollDeltas(new) == ScrollDeltas(event) && new.location == event.location && new.flags.contains([.maskShift, .maskAlternate]))
        }
        #expect(event.getIntegerValueField(.eventSourceUserData) == 0x1234)      // 原来那一格没动
        let (run, port, clock) = try await ready()
        #expect(port.swallows(event))
        clock.beat(6)
        #expect(steps.count == 6 && steps.allSatisfy { $0.event.getIntegerValueField(.eventSourceUserData) == ScrollWheel.mark })
        await close(run)
    }
    @Test func 回调变慢三次就不再平滑_在走的走完() async throws {
        let (run, port, clock) = try await ready()
        #expect(port.swallows(tick()))
        clock.beat()
        let time = rig.time, real = rig.markings.value
        rig.markings.set([{ event in time.pass(21); return real[0](event) }])
        #expect(port.swallows(tick()) && port.swallows(tick()) && run.state == .running)
        rig.time.pass(60_000)                                            // 隔了 60 秒的不算
        #expect(port.swallows(tick()) && port.swallows(tick()) && run.state == .running)
        #expect(port.swallows(tick()) && run.state == .passthrough(.slow))
        rig.markings.set(real)
        #expect(!port.swallows(tick()))
        clock.beat(12)
        #expect(rig.poster.total == -360 && !clock.isRunning)
        rig.time.pass(120_000)
        run.review(); run.clear()
        #expect(!port.swallows(tick()) && !clock.isRunning && run.state == .passthrough(.slow))    // 只有重新开始才出得来
        await close(run)
    }
    @Test func 只反转时回调再慢也不说平滑停了() async throws {
        let time = rig.time, (run, port) = try await start(ScrollPolicy { _ in time.pass(30); return ScrollDecision(flip: .vertical) })
        for _ in 0..<5 { #expect(port.scroll(tick())) }
        #expect(run.state == .running)
        // 系统答「不能」也与它无关：没有想平滑的格，从不发探针。
        rig.trust.canPost = false
        run.review()
        for _ in 0..<5 { #expect(!port.swallows(tick())) }
        #expect(run.state == .running && run.drive.posting.standing == .pending && rig.poster.probes.isEmpty && rig.alarms.made(.echo) == 0)
        await close(run)
    }
    @Test func 四种同时成立时只报投递() async throws {
        let (run, port) = try await start()
        for _ in 0..<3 {     // 先连着三次没来帧
            #expect(!port.swallows(tick()))
            rig.alarms.fire(.frame)
            rig.time.pass(1000)
            await Task.yield()
            #expect(await eventually { rig.clocks.all.last?.now.loop != nil && run.isIdle })
        }
        #expect(run.state == .passthrough(.clock))
        #expect(!port.swallows(tick()))
        let clock = try #require(rig.clocks.all.last { $0.isRunning })
        clock.beat()
        #expect(port.swallows(tick()))
        clock.beat()
        // 标记三次写不上，每次回调都超过 20 毫秒。
        let time = rig.time, real = rig.markings.value
        rig.markings.set([{ _ in time.pass(21); return nil }])
        for _ in 0..<2 { #expect(!port.swallows(tick())) }
        #expect(run.state == .running)
        #expect(!port.swallows(tick()))
        #expect(run.state == .passthrough(.slow))        // slow 排在 mark 前
        rig.markings.set(real)
        rig.alarms.fire(.frame)
        #expect(run.state == .passthrough(.slow))        // 也排在 clock 前
        rig.trust.canPost = false
        run.review()
        #expect(!port.swallows(tick()) && rig.alarms.pending(.echo).count == 1 && run.state == .passthrough(.slow))
        rig.alarms.fire(.echo)
        #expect(run.state == .passthrough(.post))
        await close(run)
    }

    // MARK: 能不能投递

    private var probes: [FakePoster.Step] { rig.poster.probes }
    /// 探针绕回来了。不管在不在核对，它总被吞掉。
    private func hear(_ port: FakePort) throws { #expect(port.swallows(try #require(probes.last).event)) }
    /// 系统答「不能」，第一格把时钟证明好，也发出了探针，还没等到。
    private func pending() async throws -> (run: ScrollRun, port: FakePort, clock: FakeClock) {
        rig.trust.canPost = false
        let (run, port, clock) = try await ready()
        #expect(run.drive.posting.standing == .pending && probes.count == 1 && rig.alarms.pending(.echo).count == 1 && run.state == .running)
        return (run, port, clock)
    }
    private func refused() async throws -> (run: ScrollRun, port: FakePort, clock: FakeClock) {
        let (run, port, clock) = try await pending()
        rig.alarms.fire(.echo)
        #expect(run.state == .passthrough(.post) && run.drive.posting.standing == .refused)
        try expectPassed(port)
        #expect(!clock.isRunning && probes.count == 1)
        return (run, port, clock)
    }
    /// 改好放行，一格不吞，也没有小步。
    private func expectPassed(_ port: FakePort) throws {
        let event = tick(), count = steps.count
        #expect(!port.swallows(event) && ScrollDeltas(event).pixels.vertical == -60 && steps.count == count)
    }
    @Test func 探针的样子() async throws {
        let (run, _, _) = try await pending(), probe = try #require(probes.first), event = probe.event
        #expect(probe.pid == getpid() && ScrollWheel.probeMark != ScrollWheel.mark && event.getIntegerValueField(.eventSourceUserData) == ScrollWheel.probeMark)
        #expect(event.getIntegerValueField(.scrollWheelEventIsContinuous) == 1 && event.timestamp == rig.time.now())
        #expect(probe.deltas.pixels == (1, 0) && event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0 && event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0)
        await close(run)
    }
    @Test func 待证实_核对通过之前不吞_探针绕回来就照常平滑_不再核对() async throws {
        let (run, port, clock) = try await pending()
        for _ in 0..<3 { try expectPassed(port) }
        #expect(steps.isEmpty && probes.count == 1 && rig.alarms.made(.echo) == 1 && run.state == .running)     // 同时最多一个
        try hear(port)
        #expect(run.drive.posting.standing == .verified && rig.alarms.pending(.echo).isEmpty && run.state == .running)
        for _ in 0..<3 {
            run.review()                                 // 系统仍答「不能」：核对通过过的不变
            #expect(port.swallows(tick()))
            clock.beat(6)
        }
        #expect(rig.poster.total == -180 && probes.count == 1 && rig.alarms.made(.echo) == 1 && run.state == .running)
        rig.trust.canPost = true; run.review(); rig.trust.canPost = false; run.review()
        #expect(run.drive.posting.standing == .verified)
        try hear(port)                                   // 没在核对，也不放它过去
        #expect(port.swallows(tick()))
        await close(run)
    }
    @Test func 待证实_没绕回来就停掉_核对多少次都不重试() async throws {
        let (run, port, clock) = try await refused(), resumes = clock.now.resumes
        for _ in 0..<20 { rig.time.pass(2000); run.review(); try expectPassed(port) }
        #expect(run.state == .passthrough(.post) && clock.now.resumes == resumes && rig.alarms.made(.echo) == 1 && probes.count == 1 && steps.isEmpty)
        // 到点以后才到的不算，照样吞掉。
        try hear(port)
        #expect(run.state == .passthrough(.post) && run.drive.posting.standing == .refused)
        await close(run)
    }
    @Test func 清了余量又换了规则_核对仍在() async throws {
        let (run, _, clock) = try await pending()
        run.clear()
        settle(run)
        run.update(.smooth)
        settle(run)
        #expect(!clock.isRunning && rig.alarms.pending(.echo).count == 1 && run.state == .running)
        rig.alarms.fire(.echo)
        #expect(run.state == .passthrough(.post))
        await close(run)
    }
    /// 别的应用的小步绕不绕回来没有试过，所以小步一概不算数。
    @Test func 只有探针算数_小步和来源是自己的都不算() async throws {
        let (run, port, clock) = try await ready()
        #expect(port.swallows(tick()))
        clock.beat()
        rig.trust.canPost = false
        run.review()
        try expectPassed(port)
        #expect(!port.swallows(steps[0].event) && !port.swallows(bare(steps[0], from: Int64(getpid()))))
        #expect(rig.alarms.pending(.echo).count == 1 && run.drive.posting.standing == .pending)
        rig.alarms.fire(.echo)
        #expect(run.state == .passthrough(.post))
        await close(run)
    }
    @Test(arguments: ["做不出来", "标记写不上"]) func 探针发不成时记一次故障_下一格再试(_ why: String) async throws {
        rig.trust.canPost = false
        let unmarked: @Sendable () -> CGEvent? = { tick(1) }, none: @Sendable () -> CGEvent? = { nil }
        rig.makeProbe.set(why == "做不出来" ? none : unmarked)
        let (run, port, _) = try await ready()
        #expect(run.faults == 1 && probes.isEmpty && steps.isEmpty && rig.alarms.made(.echo) == 0 && run.drive.posting.standing == .pending && run.state == .running)
        rig.makeProbe.set(ScrollWheel.makeProbe)
        try expectPassed(port)
        #expect(run.faults == 1 && probes.count == 1)
        try hear(port)
        #expect(port.swallows(tick()))
        await close(run)
    }
    @Test func 核对途中断开_定时器撤掉_状态不再变() async throws {
        await rig.apps.set([RunningApp(pid: 42, bundleID: "test.a", path: nil)])
        rig.trust.canPost = false
        var states: [ScrollState] = []
        let run = rig.open(.smooth) { states.append($0) }
        try #require(await eventually { rig.clocks.all.last?.now.loop != nil && run.state == .running && run.isIdle })
        let port = try #require(rig.taps.ports.last), clock = try #require(rig.clocks.all.last)
        try prove(port, clock)
        let alarm = try #require(rig.alarms.pending(.echo).first)
        run.cancel()
        alarm.body()                                     // 就算恰好这时到点
        #expect(run.drive.posting.standing == .pending)
        #expect(await run.finish())
        #expect(rig.alarms.pending(.echo).isEmpty)
        #expect(await eventually { states.last == .off })
        for _ in 0..<20 { await Task.yield() }
        #expect(states == [.running, .off] || states == [.starting, .running, .off])
        #expect(run.drive.posting.standing == .pending)
    }
    @Test func 看护发现系统改答能就恢复_时钟重新证明() async throws {
        let (run, port, clock) = try await refused()
        rig.trust.canPost = true
        run.review()
        #expect(run.state == .running && run.drive.posting.standing == .granted)
        try prove(port, clock)
        #expect(port.swallows(tick()))
        clock.beat(6)
        #expect(rig.alarms.made(.echo) == 1 && probes.count == 1)
        await close(run)
    }
    /// 从「能」改答「不能」：没核对过的变「待证实」。不再吞新的，正在走的照常走完。
    @Test(arguments: ["没绕回来", "系统又改口"]) func 看护发现系统从能变不能_下一格去核对(_ then: String) async throws {
        let (run, port, clock) = try await ready()
        #expect(port.swallows(tick()))
        clock.beat()
        rig.trust.canPost = false
        run.review()
        #expect(run.state == .running && run.drive.posting.standing == .pending && probes.isEmpty && clock.isRunning)   // 没人滚就不去试
        try expectPassed(port)
        #expect(probes.count == 1 && clock.isRunning)
        clock.beat()
        if then == "系统又改口" {                          // 核对没完就改口：到点也不停
            rig.trust.canPost = true
            run.review()
        }
        rig.alarms.fire(.echo)
        #expect(run.state == (then == "没绕回来" ? .passthrough(.post) : .running) && clock.isRunning)
        if then == "没绕回来" { try expectPassed(port) }
        clock.beat(4)
        #expect(rig.poster.total == -60 && !clock.isRunning)
        #expect(port.swallows(tick()) == (then != "没绕回来"))
        await close(run)
    }
    @Test(arguments: ["答能", "仍答不能_绕回来", "仍答不能_没绕回来"]) func 宿主报授权变化就重新定(_ then: String) async throws {
        await rig.apps.set([RunningApp(pid: 42, bundleID: "test.a", path: nil)])
        rig.trust.canPost = false
        var states: [ScrollState] = []
        let signal = ChangeSignal(), center = ScrollCenter(kit: rig.kit, events: FakeSystemEvents(), trustChanges: { signal })
        let run = try #require(try center.begin(.smooth, for: rig.ledger.host) { states.append($0) } as? ScrollRun)
        try #require(await eventually { rig.clocks.all.last?.now.loop != nil && run.state == .running && run.isIdle })
        let port = try #require(rig.taps.ports.last), clock = try #require(rig.clocks.all.last)
        try prove(port, clock)
        signal.send()
        #expect(run.drive.posting.standing == .pending)              // 另外两种不变
        rig.alarms.fire(.echo)
        #expect(run.state == .passthrough(.post))
        #expect(await eventually { states.last == .passthrough(.post) })
        let old = states
        if then == "答能" {
            rig.trust.canPost = true
            signal.send()
            #expect(run.state == .running && run.drive.posting.standing == .granted)
            signal.send()
            #expect(run.drive.posting.standing == .granted)
        } else {
            signal.send(); signal.send()
            run.review()
            // 状态不变，也不主动去试；下一格发一个新的，还是不碰时钟。
            #expect(run.state == .passthrough(.post) && probes.count == 1 && rig.alarms.pending(.echo).isEmpty)
            try expectPassed(port); try expectPassed(port)
            #expect(run.state == .passthrough(.post) && probes.count == 2 && !clock.isRunning)
            if then == "仍答不能_绕回来" {
                try hear(port)
                #expect(run.state == .running && run.drive.posting.standing == .verified)
            } else {
                rig.alarms.fire(.echo)
                try expectPassed(port)                               // 只准许这一次
                for _ in 0..<20 { await Task.yield() }
                #expect(run.state == .passthrough(.post) && states == old && probes.count == 2)
                await close(run)
                return
            }
        }
        try prove(port, clock)                                       // 时钟要重新证明
        #expect(port.swallows(tick()))
        clock.beat(6)
        #expect(rig.poster.total == -60 && probes.count == (then == "答能" ? 1 : 2))
        await close(run)
    }
    /// 换一代时没核对完的作废，下一格重新发。
    @Test func 核对途中看护重开_下一格重新核对() async throws {
        let (run, old, _) = try await pending()
        old.breakDown()
        run.review()
        #expect(await eventually { rig.taps.ports.count == 2 && run.state == .running && rig.clocks.all.last?.now.loop != nil && rig.clocks.all.count == 2 && run.isIdle })
        #expect(rig.alarms.pending(.echo).isEmpty && run.drive.posting.standing == .pending)
        let port = try #require(rig.taps.ports.last), clock = rig.clocks.all[1]
        try prove(port, clock)
        #expect(probes.count == 2)
        try hear(port)
        #expect(port.swallows(tick()))
        await close(run)
    }
    @Test func 重新开始从头定_看护自己重开不变() async throws {
        let (run, old, _) = try await refused()
        old.breakDown()
        run.review()
        #expect(await eventually { rig.taps.ports.count == 2 && run.state == .passthrough(.post) })
        await close(run)
        let (new, port, clock) = try await ready()
        #expect(new.state == .running && probes.count == 2)
        try hear(port)
        #expect(port.swallows(tick()))
        clock.beat(6)
        #expect(rig.poster.total == -60)
        await close(new)
    }

    // MARK: 循环、卡住、断开

    @Test func 自己的小步喂回一千次也不生出新的() async throws {
        let (run, port, clock) = try await ready()
        #expect(port.swallows(tick()))
        clock.beat(6)
        for event in [steps[0].event, bare(steps[0])] {
            let before = ScrollDeltas(event), resumes = clock.now.resumes
            for _ in 0..<1000 { port.send(.scrollWheel, event) }
            settle(run)
            #expect(port.deliver(.scrollWheel, event))
            clock.beat(3)
            #expect(steps.count == 6 && clock.now.resumes == resumes && ScrollDeltas(event) == before)
        }
        await close(run)
    }
    /// 自己的窗口与别的应用一样处理：反转、平滑照做，绕回来的小步认得出是自己发的，不再接一遍。
    @Test func 目标是自己时照常平滑_小步绕回来放行() async throws {
        let (run, port, clock) = try await ready()
        await rig.apps.set([RunningApp(pid: getpid(), bundleID: "local.popdo", path: nil)])
        echo(port)
        let first = tick(60, to: getpid())
        #expect(port.swallows(first) && ScrollDeltas(first).pixels.vertical == -60)
        clock.beat(6)
        #expect(await eventually { port.now.passed == 7 })     // 证明时钟的那一格，加六个小步
        #expect(steps.count == 6 && steps.allSatisfy { $0.pid == getpid() && ScrollWheel.kind(of: $0.event) == .marked } && rig.poster.total == -60)
        #expect(port.now.swallowed == 1 && !clock.isRunning)
        // 标记没了、只剩来源是自己，也认得出。
        let own = bare(steps[0], from: Int64(getpid()))
        #expect(ScrollWheel.kind(of: own) == .own && !port.swallows(own) && ScrollDeltas(own) == steps[0].deltas && steps.count == 6)
        await close(run)
    }
    @Test(arguments: ["出帧", "投递"]) func 卡在出帧或投递里_看护从外面断开(_ place: String) async throws {
        let latch = Latch(), isOn = Mutexed(false)
        var glide = Half()
        if place == "出帧" { glide.before = { if isOn.value { latch.wait() } } }
        let (run, port, clock) = try await ready(ScrollPolicy(glide: glide) { _ in ScrollDecision(animate: true) })
        if place == "投递" { rig.poster.state.withLock { $0.before = { latch.wait() } } }
        #expect(port.swallows(tick()))
        isOn.set(true)
        clock.send()
        #expect(latch.arrived())
        rig.time.pass(251)
        run.review()
        #expect(run.state == .failed && !port.now.isEnabled && port.now.isValid)
        latch.open()
        await close(run)
        #expect(steps.count <= 1)
    }
    @Test func 正在走时断开_之后一步也没有() async throws {
        let (run, port, clock) = try await ready()
        #expect(port.swallows(tick(600)))
        clock.beat()
        run.cancel()
        clock.beat(5)
        rig.alarms.fire(.frame)
        #expect(steps.count == 1)
        await close(run)
        #expect(steps.count == 1)
    }
    /// 断开返回以后，最多只有当时正在投的那一个投完。
    @Test func 断开与出帧对撞() async throws {
        var midway = 0
        for round in 0..<1000 {
            let rig = Rig()
            await rig.apps.set([RunningApp(pid: 42, bundleID: "test.a", path: nil)])
            let (run, port) = try await rig.running(.smooth)
            try #require(await eventually { rig.clocks.all.last?.now.loop != nil && run.isIdle })
            let clock = try #require(rig.clocks.all.last), entered = Mutexed(0)
            try prove(port, clock)
            try #require(port.swallows(tick(4000)))
            rig.poster.state.withLock { $0.before = { entered.set(entered.value + 1); usleep(.random(in: 0...30)) } }
            for _ in 0..<8 { clock.send() }
            usleep(.random(in: 0...200))
            run.cancel()
            let begun = entered.value, done = rig.poster.steps.count
            #expect(await run.finish(), "第 \(round) 轮")
            // 断开那一刻看过标志、还没走进投递的，也是正在投的那一个。
            try #require(entered.value - done <= 1 && rig.poster.steps.count == entered.value, "第 \(round) 轮：断开时投完 \(done)，走进 \(begun)，最后 \(entered.value)")
            if entered.value > done { midway += 1 }
            try #require(!clock.isRunning && clock.now.invalidated == [clock.now.thread], "第 \(round) 轮")
        }
        print("断开与出帧对撞：\(midway) 轮撞在投递途中")
    }
    @Test func 看护重开以后换新的时钟_重新证明() async throws {
        let (run, old, clock) = try await ready()
        #expect(old.swallows(tick()))
        clock.beat()
        old.breakDown()
        run.review()
        #expect(await eventually { rig.taps.ports.count == 2 && rig.clocks.sets.value.count == 2 && rig.clocks.all[1].now.loop != nil && run.isIdle })
        #expect(!clock.now.isValid && steps.count == 1)
        let port = try #require(rig.taps.ports.last)
        try prove(port, rig.clocks.all[1])
        #expect(port.swallows(tick()))
        rig.clocks.all[1].beat(6)
        #expect(steps.count == 7)
        await close(run)
    }

    // MARK: 系统那一份里不碰滚动的部分

    /// 真的定时器，100 毫秒。
    @Test func 正式的定时器到点一次_推后与撤掉() async throws {
        let time = FakeTime(), thread = ScrollThread(time: time), fired = Mutexed<[String]>([])
        thread.start { thread.run() }
        let clock = SuspendingClock(), start = clock.now
        let took = Mutexed<Duration?>(nil)
        thread.post {
            let alarms = SystemAlarms()
            _ = alarms.set(.frame, on: thread) { took.set(clock.now - start); fired.set(fired.value + ["到点"]) }
            alarms.set(.echo, on: thread) { fired.set(fired.value + ["撤掉的"]) }.cancel()
        }
        #expect(await eventually { !fired.value.isEmpty })
        try? await Task.sleep(for: .milliseconds(150))
        #expect(fired.value == ["到点"] && (took.value ?? .zero) >= .milliseconds(95))
        thread.leave()
        #expect(thread.waitForExit(.seconds(5)))
    }
}
