import AppKit
import Contracts
@testable import LiveCapture
import Selection
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 会话 {
    let studio = Studio()

    @Test func 首帧到了才算开始_只能开始一次() async throws {
        studio.engine.state.withLock { $0.sendsFirstFrame = false }
        let session = try await studio.ready(), tape = Tape(), started = Task { await thrown { try await session.start(delivering: tape) } }
        #expect(await eventually { studio.engine.takes.count == 1 })
        #expect(session.state == .ready && session.clock == SessionClock())
        studio.engine.frame(.idle)   // 首帧之前的都不算
        studio.engine.sound(.system)
        studio.engine.frame()
        #expect(await started.value == nil)
        #expect(session.state == .running && session.clock.runningSince == studio.now && tape.times == [0] && tape.sounds.withLock { $0.isEmpty })
        #expect(await thrown { try await session.start(delivering: tape) } == .stale)
        await session.stop()
    }

    @Test func 引擎拿到的范围与格式() async throws {
        let odd = ScreenTarget.region(CGRect(x: 20, y: 10, width: 121, height: 81), on: studio.screens[0].display)
        let (session, _) = try await studio.running(odd, mic: true, system: true)
        #expect(studio.engine.last.target == odd)
        #expect(studio.engine.last.config == EngineConfig(width: 120, height: 80, source: CGRect(x: 10, y: 5, width: 60, height: 40), fps: 30, pixelFormat: .video420,
                                                          showsCursor: true, recordsSystemAudio: true, microphone: "mic"))
        #expect(session.audio == LiveAudio(system: "全部应用", microphone: "内建麦克风"))
        await session.stop()
    }

    @Test func 暂停后不再送帧_时间轴扣掉暂停() async throws {
        let (session, tape) = try await studio.running()
        studio.pass(5); studio.engine.frame(); studio.engine.frame(.idle)
        let first = studio.engine.last
        await session.pause()
        #expect(session.state == .paused(.byUser) && session.clock == SessionClock(elapsed: .seconds(5)))
        #expect(studio.engine.log == ["建流", "停流"])   // 真的停了流，不是收了再丢
        studio.pass(3); studio.engine.frame(from: 0)
        #expect(tape.times == [0, 5, 5])
        try await session.resume()
        #expect(session.state == .running && studio.engine.takes.count == 2)
        first.output.frame(EngineFrame(buffer: nil, time: .zero, status: .complete, shape: FakeEngine.shape))   // 旧流迟到
        studio.pass(5); studio.engine.frame(); studio.engine.sound(.microphone)
        #expect(tape.times == [0, 5, 5, 5, 10] && tape.sounds.withLock { $0.map(\.time) } == [10])
        let ending = await session.stop()
        #expect(ending == LiveEnding(.stopped, elapsed: .seconds(10)) && studio.isClean)
    }

    /// 四种声音组合都一样：停着的时候两路声音都不收，继续以后旧流迟到的也不收。
    @Test(arguments: [false, true], [false, true]) func 暂停期间的声音不送_旧流迟到的也不送(_ system: Bool, _ mic: Bool) async throws {
        let (session, tape) = try await studio.running(mic: mic, system: system), engine = studio.engine
        let sources: [LiveSource] = (system ? [.system] : []) + (mic ? [.microphone] : [])
        func hum(from index: Int? = nil) { for source in [LiveSource.system, .microphone] { engine.sound(source, from: index) } }
        #expect(engine.last.config.recordsSystemAudio == system && engine.last.config.microphone == (mic ? "mic" : nil))
        studio.pass(5); for source in sources { engine.sound(source) }
        await session.pause()
        studio.pass(1); hum(); studio.pass(2); hum()
        #expect(tape.heard == sources.map { _ in 5 })
        try await session.resume()
        studio.pass(1); hum(from: 0)
        #expect(engine.takes.count == 2 && tape.heard == sources.map { _ in 5 })
        #expect(engine.last.config.recordsSystemAudio == system && engine.last.config.microphone == (mic ? "mic" : nil))   // 继续时没有多开一路
        for source in sources { engine.sound(source) }
        #expect(tape.heard == sources.map { _ in 5 } + sources.map { _ in 6 })
        await session.stop(); hum()
        #expect(tape.heard.count == sources.count * 2 && studio.isClean)
    }
    @Test func 暂停期间仍占着席位与麦克风_结束后可再次采集() async throws {
        let (session, _) = try await studio.running(mic: true)
        await session.pause()
        #expect(studio.microphoneUser?.title == "录屏" && studio.center.occupancy != nil)
        #expect(await thrown { _ = try await studio.prepare(Studio.plan("录动图")) }.map { if case .busy("test.record", _) = $0 { true } else { false } } == true)
        await session.pause()   // 重复的不影响
        await session.stop()
        #expect(studio.microphoneUser == nil && studio.isClean)
        _ = try await studio.running()
    }

    @Test func 重复停止只收尾一次_旧会话的停止碰不到新会话() async throws {
        let (old, _) = try await studio.running(mic: true)
        async let one = old.stop(), two = old.stop(), three = old.ended()
        let all = await [one, two, three]
        #expect(all.allSatisfy { $0 == all[0] } && studio.engine.log == ["建流", "停流"])
        let (new, tape) = try await studio.running()
        #expect(await old.stop() == all[0])
        await old.pause()
        #expect(await thrown { try await old.resume() } == .stale)
        #expect(await !old.reconfirm())
        old.setFrame(.hidden); old.attach(NSView(), at: .below); old.reveal()
        studio.engine.frame(from: 0)
        #expect(new.state == .running && tape.times == [0] && studio.center.occupancy != nil && studio.surface.attached == nil && studio.surface.outlines.count == 1)
        await new.stop()
    }

    @Test func 停止优先于正在开的流_开成了也停掉再放席位() async throws {
        let (session, tape) = try await studio.running(mic: true)
        await session.pause()
        let gate = Gate()
        studio.engine.state.withLock { $0.gate = gate }
        let resuming = Task { await thrown { try await session.resume() } }
        #expect(await eventually { gate.arrivals == 1 })
        let stopping = Task { await session.stop() }
        #expect(await resuming.value == .cancelled)
        #expect(session.state == .ended(.stopped))
        #expect(studio.center.occupancy != nil && studio.microphoneUser != nil)   // 流还没停下，不能让给别人
        gate.open()
        #expect(await stopping.value.reason == .stopped)
        #expect(studio.engine.log == ["建流", "停流", "建流", "停流"] && studio.isClean && tape.times == [0])
    }

    @Test func 暂停顶掉正在进行的继续() async throws {
        let (session, _) = try await studio.running()
        await session.pause()
        studio.engine.state.withLock { $0.sendsFirstFrame = false }
        let resuming = Task { await thrown { try await session.resume() } }
        #expect(await eventually { studio.engine.takes.count == 2 })
        await session.pause()
        #expect(await resuming.value == .cancelled)
        #expect(session.state == .paused(.byUser) && studio.center.occupancy != nil)
        await session.stop()
    }

    @Test func 上一段还在停时连点继续_只开一段() async throws {
        let (session, tape) = try await studio.running(mic: true), gate = Gate()
        studio.engine.state.withLock { $0.stopGate = gate }
        let pausing = Task { await session.pause() }
        #expect(await eventually { gate.arrivals == 1 })
        let first = Task { await thrown { try await session.resume() } }, second = Task { await thrown { try await session.resume() } }
        await studio.settle()
        #expect(await !session.reconfirm() && studio.surface.confirming.isEmpty)
        #expect(studio.engine.takes.count == 1)   // 上一段停完才开
        gate.open()
        #expect(await first.value == nil)
        #expect(await second.value == nil)
        await pausing.value; await studio.settle()
        #expect(session.state == .running && studio.engine.takes.count == 2)
        await session.stop()
        let count = tape.times.count
        for index in studio.engine.takes.indices { studio.pass(1); studio.engine.frame(from: index) }
        #expect(tape.times.count == count && studio.engine.log == ["建流", "停流", "建流", "停流"] && studio.isClean)
    }
    @Test func 上一段还在停时继续又暂停_不再录起来() async throws {
        let (session, tape) = try await studio.running(mic: true), gate = Gate()
        studio.engine.state.withLock { $0.stopGate = gate }
        let pausing = Task { await session.pause() }
        #expect(await eventually { gate.arrivals == 1 })
        let resuming = Task { await thrown { try await session.resume() } }
        await studio.settle()
        let again = Task { await session.pause() }
        await studio.settle()
        gate.open()
        #expect(await resuming.value == .cancelled)
        await pausing.value; await again.value; await studio.settle()
        #expect(session.state == .paused(.byUser) && studio.engine.takes.count == 1 && tape.times == [0])
        try await session.resume()   // 作废的那次不挡着下一次
        #expect(session.state == .running && studio.engine.takes.count == 2)
        await session.stop()
    }
    @Test func 上一段还在停时取消继续_不再开流() async throws {
        let (session, _) = try await studio.running(), gate = Gate()
        studio.engine.state.withLock { $0.stopGate = gate }
        let pausing = Task { await session.pause() }
        #expect(await eventually { gate.arrivals == 1 })
        let resuming = Task { await thrown { try await session.resume() } }
        await studio.settle()
        resuming.cancel(); gate.open()
        #expect(await resuming.value == .cancelled)
        await pausing.value
        #expect(await session.ended().reason == .stopped)
        #expect(studio.engine.takes.count == 1 && studio.isClean)
    }
    /// 写入器遇到倒退的时间会失败。帧的时间可以早于开始计时的那一刻，也可以走得比计时快。
    @Test func 多段之间时间不倒退() async throws {
        let (session, tape) = try await studio.running()
        for _ in 0..<3 {
            studio.engine.clock.withLock { $0 += 0.5 }   // 只有帧往前走，计时还没跟上
            studio.engine.frame()
            await session.pause()
            #expect(session.clock.elapsed >= .seconds(tape.times.last!))
            try await session.resume()
        }
        #expect(tape.times == [0, 0.5, 0.5, 1, 1, 1.5, 1.5])
        #expect(await session.stop().elapsed == .seconds(1.5))
    }
    /// 首帧到了、主线程还没放行就停下：这一帧没有送出去，时长也不算它。
    @Test func 放行之前停下_一帧都不送() async throws {
        studio.engine.state.withLock { $0.sendsFirstFrame = false }
        let session = try await studio.ready(), tape = Tape(), starting = Task { await thrown { try await session.start(delivering: tape) } }
        #expect(await eventually { studio.engine.takes.count == 1 })
        studio.engine.frame(); studio.pass(0.5); studio.engine.frame()
        #expect(tape.times.isEmpty)
        #expect(await session.stop() == LiveEnding(.stopped, elapsed: .zero))
        #expect(await starting.value == .cancelled)
        await studio.settle()
        #expect(tape.times.isEmpty && studio.isClean)
    }

    @Test func 等首帧时取消即结束() async throws {
        studio.engine.state.withLock { $0.sendsFirstFrame = false }
        let session = try await studio.ready(), starting = Task { await thrown { try await session.start(delivering: Tape()) } }
        #expect(await eventually { studio.engine.takes.count == 1 })
        starting.cancel()
        #expect(await starting.value == .cancelled)
        #expect(await session.ended().reason == .stopped)
        #expect(studio.isClean)
    }

    @Test func 控制条与黄框交给屏幕那一侧() async throws {
        let (session, _) = try await studio.running(), view = NSView()
        session.attach(view, at: .trailing)
        session.setFrame(.dashed); session.reveal()
        #expect(studio.surface.attached?.view === view && studio.surface.attached?.anchor == .trailing && studio.surface.reveals == 1)
        #expect(studio.surface.outlines.map(\.style) == [.solid, .dashed])
        await session.stop()
        #expect(studio.surface.isClosed)
    }

    @Test func 实时会话期间选区拿到占用者() async throws {
        let bench = Studio(), capture = FakeStillCapture()
        let selection = SelectionCenter(capture: capture, curtain: Curtain(), events: bench.events, liveSession: { bench.center.occupancy.map { .busy($0.component, $0.invocation) } })
        let (session, _) = try await bench.running(), shot = Owner(component: "test.shot", ledger: bench.ledger), id = try #require(bench.center.occupancy?.invocation)
        for _ in 0..<2 {
            #expect(await thrown { _ = try await selection.service(for: shot).begin(SelectionOptions(mode: .region)) } == .busy("test.record", id))
            await session.pause()
        }
        #expect(capture.now.captured.isEmpty)
        await session.stop()
    }
}

@MainActor @Suite struct 被动结束 {
    let studio = Studio()

    @Test(arguments: [(SystemEvent.locked, LiveEnding.Reason.locked), (.willSleep, .sleeping)], [false, true])
    func 锁屏与休眠立即停_只收尾一次_解锁不续录(_ event: (SystemEvent, LiveEnding.Reason), isPaused: Bool) async throws {
        let (session, tape) = try await studio.running(mic: true)
        studio.pass(2)
        if isPaused { await session.pause() }
        let waiting = Task { await session.ended() }
        var told = 0
        let watch = session.changes.observe { told += 1 }
        studio.events.send(event.0); studio.events.send(.willSleep)
        #expect(session.state == .ended(event.1))
        studio.engine.frame()
        #expect(tape.times == [0])
        #expect(await waiting.value == LiveEnding(event.1, elapsed: .seconds(2)))
        #expect(await session.stop() == LiveEnding(event.1, elapsed: .seconds(2)))
        studio.events.send(.unlocked); studio.events.send(.didWake)
        #expect(told == 1 && studio.engine.log == ["建流", "停流"] && studio.isClean)
        watch.cancel()
    }

    @Test func 窗口关了() async throws {
        let (session, _) = try await studio.running(studio.window)
        studio.windows.removeFirst()   // 后面还有别的窗口，不换
        await studio.look()
        #expect(await session.ended().reason == .targetClosed)
        #expect(studio.isClean && studio.engine.takes.count == 1)
    }
    @Test func 显示器断开() async throws {
        let (session, _) = try await studio.running(.display(studio.screens[0].display))
        studio.screens = [Studio.screen(2)]
        studio.events.send(.displaysChanged)
        #expect(await session.ended().reason == .displayRemoved)
    }
    @Test func 组件停用() async throws {
        let (session, _) = try await studio.running(mic: true)
        studio.owner.revoke()
        #expect(await session.ended().reason == .ownerDeactivated)
        #expect(studio.isClean)
    }
    /// 使用者没留住会话，中心也要替它撑到收完尾。
    @Test func 没人留着会话时停用照样收走() async throws {
        do { _ = try await studio.running(mic: true) }
        #expect(studio.center.occupancy != nil)
        studio.owner.revoke()
        #expect(await eventually { studio.isClean })
    }

    /// 停用就发生在准备收完、会话刚建的那一刻：不留订阅，也不留定时核对。
    @Test func 会话建好时已经停用_当场收尾() async throws {
        studio.owner.revoke()
        let surface = HeadlessSurface(), kit = LiveKit(engine: studio.engine, environment: studio.environment, events: studio.events, permissions: studio.permissions)
        let seat = LiveSeat(owner: studio.owner, session: InvocationID(), surface: surface) {}, place = try #require(studio.environment.place(studio.region))
        let session = ActiveLive(kit: kit, seat: seat, spec: LiveFrameSpec(fps: 30), target: studio.region, place: place,
                                 geometry: LiveGeometry(width: 120, height: 80, scale: 2, fps: 30), audio: LiveAudio(), microphone: nil)
        #expect(await session.ended().reason == .ownerDeactivated)
        await studio.settle()
        #expect(studio.events.observerCount == 0 && !studio.isLooking && surface.isClosed && seat.isFree)
    }

    @Test(arguments: [(EngineFailure.permission, LiveEnding.Reason.failed("录制出错")), (.microphone, .microphoneLost), (.targetGone, .targetClosed),
                      (.stoppedByUser, .stopped), (.other(-3821), .failed("录制出错"))])
    func 流被系统停掉(_ failure: EngineFailure, _ reason: LiveEnding.Reason) async throws {
        let (session, tape) = try await studio.running(mic: true)
        studio.pass(1)
        studio.engine.last.output.stopped(failure)
        studio.engine.last.output.stopped(.other(1))
        studio.engine.frame()
        #expect(await session.ended() == LiveEnding(reason, elapsed: .seconds(1)))
        #expect(session.fault == (reason == .failed("录制出错") ? .broken : nil))
        #expect(tape.times == [0] && studio.isClean)
    }
    @Test func 录着时系统声音断了_与流断了分得开() async throws {
        let (session, _) = try await studio.running(system: true)
        studio.engine.last.output.stopped(.systemAudio)
        #expect(await session.ended().reason == .failed("系统声音中断") && session.fault == .systemAudio && studio.isClean)
    }
    /// 撤权时的错误码没有承诺，按预检的结果算。
    @Test(arguments: [EngineFailure.permission, .other(-3821), .other(-3805)]) func 流停时权限已收回算撤权(_ failure: EngineFailure) async throws {
        let (session, _) = try await studio.running()
        studio.permissions.granted = []
        studio.engine.last.output.stopped(failure)
        #expect(await session.ended().reason == .permissionRevoked)
    }
    @Test func 建流时系统说没有权限_照它说的算() async throws {
        let session = try await studio.ready()
        studio.engine.state.withLock { $0.failures = [.permission] }
        #expect(await thrown { try await session.start(delivering: Tape()) } == .needsPermission(.screenCapture))
        #expect(await session.ended().reason == .permissionRevoked)
    }
    @Test func 窗口关闭时流先报错也认得出来() async throws {
        let (session, _) = try await studio.running(studio.window)
        studio.windows = []
        studio.engine.last.output.stopped(.other(-3815))
        #expect(await session.ended().reason == .targetClosed)
    }
    @Test func 就绪后开始前目标没了就不开始() async throws {
        let session = try await studio.ready(studio.window)
        studio.windows = []
        #expect(await thrown { try await session.start(delivering: Tape()) } == .stale)
        #expect(await session.ended() == LiveEnding(.targetClosed, elapsed: .zero))
        #expect(studio.engine.takes.isEmpty && studio.isClean)
    }
}

@MainActor @Suite struct 取景变化 {
    let studio = Studio()
    private func resize(_ size: CGSize) { studio.windows[0].frame.size = size }

    @Test func 不匹配的那一帧不送_停流等确认_改回原样确认后继续() async throws {
        let (session, tape) = try await studio.running(studio.window, mic: true, system: true)
        studio.pass(2)
        studio.engine.frame(shape: .init(content: CGRect(x: 0, y: 0, width: 60, height: 40), scale: 0.8))   // 窗口拖大，系统缩小了塞进来
        #expect(await eventually { session.state == .paused(.framingChanged) })
        studio.engine.frame(); studio.engine.sound(.system); studio.engine.sound(.microphone)
        #expect(tape.times == [0] && tape.heard.isEmpty && studio.microphoneUser != nil)
        #expect(await eventually { studio.engine.log == ["建流", "停流"] })
        studio.engine.sound(.system); studio.engine.sound(.microphone)
        #expect(tape.heard.isEmpty)
        #expect(await thrown { try await session.resume() } == .stale)

        resize(CGSize(width: 150, height: 100))   // 尺寸对不上，不必问
        #expect(await !session.reconfirm() && studio.surface.confirming.isEmpty)
        resize(CGSize(width: 120, height: 80))
        #expect(await thrown { try await session.resume() } == .stale)   // 回来了也要用户看过
        let asking = Task { await session.reconfirm() }
        #expect(await eventually { studio.surface.confirming == ["120 × 80"] })
        studio.surface.reply(true)
        #expect(await asking.value && session.state == .running)
        studio.pass(1); studio.engine.frame(); studio.engine.sound(.system); studio.engine.sound(.microphone)
        #expect(tape.times == [0, 2, 3] && tape.heard == [3, 3])
        await session.stop()
    }
    /// 点数没变，像素却对不上了。
    @Test func 录着的窗口移到缩放不同的屏上_停下等确认_搬回来才能继续() async throws {
        studio.screens.append(Studio.screen(2, name: "外接显示器", width: 400, height: 300, scale: 1, x: 100))
        let (session, tape) = try await studio.running(studio.window, mic: true, system: true)
        studio.homes[7] = 1
        studio.pass(1); await studio.look()
        #expect(session.state == .paused(.framingChanged))
        studio.engine.frame(); studio.engine.sound(.system); studio.engine.sound(.microphone)
        #expect(tape.times == [0] && tape.heard.isEmpty)
        #expect(await thrown { try await session.resume() } == .stale)
        #expect(await !session.reconfirm() && studio.surface.confirming.isEmpty)
        studio.homes[7] = 0
        #expect(await thrown { try await session.resume() } == .stale)   // 搬回来也要用户看过
        let asking = Task { await session.reconfirm() }
        #expect(await eventually { studio.surface.confirming == ["120 × 80"] })
        studio.surface.reply(true)
        #expect(await asking.value && session.state == .running)
        studio.pass(1); studio.engine.frame(); studio.engine.sound(.microphone)
        #expect(tape.times == [0, 1, 2] && tape.heard == [2])
        await session.stop()
        #expect(studio.isClean)
    }
    /// 同样缩放的屏之间搬来搬去不算变。
    @Test func 移到缩放相同的屏上_照常录() async throws {
        studio.screens.append(Studio.screen(2, name: "外接显示器", width: 400, height: 300, scale: 2, x: 100))
        let (session, _) = try await studio.running(studio.window)
        studio.homes[7] = 1; await studio.look()
        #expect(session.state == .running && studio.surface.outlines.last?.place.screen == studio.screens[1])
        await session.stop()
    }
    /// 第一段没有可比的样子，点开始到首帧之间窗口变了，也不能送出去。
    @Test(arguments: [false, true]) func 开始后首帧前就变了_不送也不当成基准(_ isPolled: Bool) async throws {
        studio.engine.state.withLock { $0.sendsFirstFrame = false }
        let session = try await studio.ready(studio.window, mic: true), tape = Tape(), starting = Task { await thrown { try await session.start(delivering: tape) } }
        #expect(await eventually { studio.engine.takes.count == 1 })
        resize(CGSize(width: 150, height: 100))
        if isPolled { await studio.look() } else { studio.engine.frame(shape: .init(content: CGRect(x: 0, y: 0, width: 60, height: 40), scale: 0.8)) }
        #expect(await starting.value == .failed(.capture, "窗口大小变了"))
        #expect(await session.ended() == LiveEnding(.failed("窗口大小变了"), elapsed: .zero) && session.fault == .framingChanged)
        #expect(tape.times.isEmpty && studio.engine.log == ["建流", "停流"] && studio.isClean)
    }
    /// 目标此刻的大小没变，只有帧的样子不同：靠比对样子拦下。
    @Test(arguments: [0, 1, 2]) func 继续的首帧就变了_停住并返回_确认后照样能继续(_ way: Int) async throws {
        let (session, tape) = try await studio.running(studio.window)
        studio.pass(1)
        await session.pause()
        studio.engine.state.withLock { $0.sendsFirstFrame = false }
        let resuming = Task { await thrown { try await session.resume() } }
        #expect(await eventually { studio.engine.takes.count == 2 })
        let other = EngineFrame.Shape(content: CGRect(x: 0, y: 0, width: 60, height: 40), scale: 0.8)
        if way > 0 { resize(CGSize(width: 150, height: 100)) }
        if way == 2 { await studio.look() } else { studio.engine.frame(shape: other) }
        #expect(await resuming.value == .stale)
        #expect(session.state == .paused(.framingChanged) && tape.times == [0])
        #expect(await eventually { studio.engine.log == ["建流", "停流", "建流", "停流"] })
        resize(CGSize(width: 120, height: 80))
        // 用户看过的才是基准，哪怕帧的样子与第一段不同。
        let asking = Task { await session.reconfirm() }
        #expect(await eventually { studio.surface.confirming.count == 1 })
        studio.surface.reply(true)
        #expect(await eventually { studio.engine.takes.count == 3 })
        studio.engine.frame(shape: other)
        #expect(await asking.value && session.state == .running && tape.times == [0, 1])
        studio.engine.frame()
        #expect(await eventually { session.state == .paused(.framingChanged) })
        #expect(tape.times == [0, 1])
        await session.stop()
        #expect(studio.isClean)
    }
    @Test func 确认后首帧又变了就返回不能继续() async throws {
        let (session, tape) = try await studio.running(studio.window)
        resize(CGSize(width: 130, height: 80)); await studio.look(); resize(CGSize(width: 120, height: 80))
        studio.engine.state.withLock { $0.sendsFirstFrame = false }
        let asking = Task { await session.reconfirm() }
        #expect(await eventually { studio.surface.confirming.count == 1 })
        studio.surface.reply(true)
        #expect(await eventually { studio.engine.takes.count == 2 })
        resize(CGSize(width: 130, height: 80)); studio.engine.frame()
        #expect(await !asking.value)
        #expect(session.state == .paused(.framingChanged) && tape.times == [0])
        await session.stop()
        #expect(studio.isClean)
    }
    @Test func 确认时画实线_之后恢复使用者设的样子() async throws {
        let original = studio.screens, (session, _) = try await studio.running()
        session.setFrame(.corners)
        studio.screens[0].display.pixelWidth = 160; studio.events.send(.displaysChanged)
        studio.screens = original
        for (step, answer) in [false, true].enumerated() {
            let asking = Task { await session.reconfirm() }
            #expect(await eventually { studio.surface.confirming.count == step + 1 })
            #expect(studio.surface.outlines.last?.style == .solid)
            studio.surface.reply(answer)
            #expect(await asking.value == answer && studio.surface.outlines.last?.style == .corners)
        }
        await session.stop()
    }
    @Test func 用户点停止_确认期间又变了_锁屏_都不继续() async throws {
        let (session, _) = try await studio.running(studio.window)
        studio.windows[0].frame.size = CGSize(width: 130, height: 80)
        await studio.look()   // 帧没报出来也查得到
        #expect(session.state == .paused(.framingChanged))
        resize(CGSize(width: 120, height: 80))
        for step in 0..<3 {
            let asking = Task { await session.reconfirm() }
            #expect(await eventually { studio.surface.confirming.count == step + 1 })
            switch step {
            case 0: studio.surface.reply(false)
            case 1: resize(CGSize(width: 90, height: 80)); studio.surface.reply(true); resize(CGSize(width: 90, height: 80))
            default: studio.events.send(.locked)
            }
            #expect(await !asking.value)
            if step == 1 { resize(CGSize(width: 120, height: 80)) }
        }
        #expect(await session.ended().reason == .locked)
        #expect(studio.engine.takes.count == 1 && studio.isClean)
    }
    @Test func 窗口挪位置不算变_黄框跟过去() async throws {
        let (session, _) = try await studio.running(studio.window)
        studio.windows[0].frame.origin = CGPoint(x: 60, y: 10)
        await studio.look()
        #expect(session.state == .running && studio.surface.outlines.last?.place.rect.origin == CGPoint(x: 60, y: 10))
        await session.stop()
    }
    @Test func 显示器换了分辨率先停住_换回来才能确认() async throws {
        let original = studio.screens, (session, _) = try await studio.running(.display(studio.screens[0].display))
        studio.screens[0].display.pixelWidth = 160
        studio.events.send(.displaysChanged)
        #expect(session.state == .paused(.framingChanged))
        #expect(await !session.reconfirm())
        studio.screens = original
        let asking = Task { await session.reconfirm() }
        #expect(await eventually { studio.surface.confirming.count == 1 })
        studio.surface.reply(true)
        #expect(await asking.value)
        await session.stop()
    }
    @Test func 上一段还在停时窗口变了_不再开流() async throws {
        let (session, _) = try await studio.running(studio.window), gate = Gate()
        studio.engine.state.withLock { $0.stopGate = gate }
        let pausing = Task { await session.pause() }
        #expect(await eventually { gate.arrivals == 1 })
        let resuming = Task { await thrown { try await session.resume() } }
        await studio.settle()
        resize(CGSize(width: 90, height: 80))
        gate.open()
        #expect(await resuming.value == .stale)
        await pausing.value
        #expect(session.state == .paused(.framingChanged) && studio.engine.log == ["建流", "停流"])
        await session.stop()
    }
    @Test func 暂停期间变的_继续时才发现() async throws {
        let (session, _) = try await studio.running(studio.window)
        await session.pause()
        resize(CGSize(width: 90, height: 80))
        await studio.look()
        #expect(session.state == .paused(.byUser))
        #expect(await thrown { try await session.resume() } == .stale)
        #expect(session.state == .paused(.framingChanged))
        await session.stop()
    }
}

@MainActor @Suite struct 音源起不来 {
    let studio = Studio()

    @Test func 用户点了才少录一路() async throws {
        let session = try await studio.ready(mic: true, system: true)
        studio.engine.state.withLock { $0.failures = [.systemAudio, .systemAudio, .microphone] }
        var answers = ["other", "refuse", "refuse"]
        studio.prompts.answer = { _ in Answer(button: answers.removeFirst()) }
        try await session.start(delivering: Tape())
        #expect(studio.prompts.asked.map(\.title) == ["系统声音无法录制", "系统声音无法录制", "麦克风用不了"])
        #expect(studio.prompts.asked[0].buttons.map(\.title) == ["不录系统声音", "重试"])
        #expect(studio.prompts.asked.map(\.icon?.symbol) == ["speaker.slash", "speaker.slash", "mic.slash"] && studio.prompts.asked.allSatisfy { $0.icon?.tone == .plain })
        #expect(session.state == .running && session.audio.isSilent && studio.microphoneUser == nil)
        #expect(studio.engine.last.config.microphone == nil && !studio.engine.last.config.recordsSystemAudio)
        await session.stop()
    }
    @Test func 问的时候锁屏就结束_不当成用户点了不录() async throws {
        let session = try await studio.ready(system: true)
        studio.engine.state.withLock { $0.failures = [.systemAudio] }
        studio.prompts.window = Gate()
        let starting = Task { await thrown { try await session.start(delivering: Tape()) } }
        #expect(await eventually { studio.prompts.asked.count == 1 })
        studio.events.send(.locked)
        #expect(await starting.value == .stale)   // 没有人去点，窗口自己收起
        #expect(studio.engine.takes.isEmpty && studio.isClean)
    }
    @Test func 问的时候停止_取消_都不用等用户点() async throws {
        for isCancelled in [false, true] {
            let studio = Studio(), session = try await studio.ready(system: true)
            studio.engine.state.withLock { $0.failures = [.systemAudio] }
            studio.prompts.window = Gate()
            let starting = Task { await thrown { try await session.start(delivering: Tape()) } }
            #expect(await eventually { studio.prompts.asked.count == 1 })
            if isCancelled { starting.cancel() } else { await session.stop() }
            #expect(await starting.value == .cancelled)
            #expect(await session.ended().reason == .stopped)
            #expect(studio.engine.takes.isEmpty && studio.isClean)
        }
    }
    @Test func 继续时正在问_再点继续不另开一段_再点暂停收起询问() async throws {
        let (session, tape) = try await studio.running(system: true)
        await session.pause()
        studio.engine.state.withLock { $0.failures = [.systemAudio] }
        let window = Gate()
        studio.prompts.window = window; studio.prompts.answer = { _ in Answer(button: "other") }
        var resuming = Task { await thrown { try await session.resume() } }
        #expect(await eventually { studio.prompts.asked.count == 1 })
        try await session.resume()
        #expect(studio.engine.log == ["建流", "停流", "建流"])
        await session.pause()
        #expect(await resuming.value == .cancelled)
        #expect(session.state == .paused(.byUser) && session.audio.system != nil)

        studio.engine.state.withLock { $0.failures = [.systemAudio] }
        resuming = Task { await thrown { try await session.resume() } }
        #expect(await eventually { studio.prompts.asked.count == 2 })
        try await session.resume()
        window.open()
        #expect(await resuming.value == nil)
        #expect(session.state == .running && studio.engine.takes.count == 2)
        await session.stop()
        let count = tape.times.count
        for index in studio.engine.takes.indices { studio.engine.frame(from: index) }
        #expect(tape.times.count == count && studio.isClean)
    }
    @Test func 别的原因起不来直接结束() async throws {
        let session = try await studio.ready()
        studio.engine.state.withLock { $0.failures = [.other(-3802)] }
        #expect(await thrown { try await session.start(delivering: Tape()) } == .failed(.capture, "录制出错"))
        #expect(session.state == .ended(.failed("录制出错")) && session.fault == .broken && studio.isClean)
    }
}
