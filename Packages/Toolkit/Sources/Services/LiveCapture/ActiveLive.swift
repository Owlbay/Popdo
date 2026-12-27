import AppKit
import Contracts
import CoreGraphics
import Words

/// 一次会话的状态机。每一段（开始、每次继续）各用一个新的流与 `LivePipe`：旧的一段关上以后，它迟到的帧、错误与首帧都不算数。
@MainActor final class ActiveLive: LiveSession {
    let target: ScreenTarget, geometry: LiveGeometry
    private(set) var audio: LiveAudio
    private(set) var state = LiveState.ready
    private(set) var clock = SessionClock()
    let changes = ChangeSignal()
    private(set) var fault: LiveFault?

    /// 正在开或开着的一段。
    private struct Run {
        let turn: Int, pipe: LivePipe, opening: Task<Result<any EngineStream, EngineFailure>, Never>
        /// 首帧到了、没开成，或被停下。
        let arrive: AsyncStream<Arrival>.Continuation
    }
    /// 一次「开始」或「继续」，从等上一段停完、询问音源到首帧放行都算。`attempt` 不再是它，它就作废了。
    private final class Attempt { var asking: Task<String, Never>? }
    private enum Arrival: Sendable { case running, failed(EngineFailure), superseded }
    private let kit: LiveKit, seat: LiveSeat, spec: LiveFrameSpec
    /// 开始时目标在它的屏上占多大、那块屏每点多少像素。之后每一帧都要对得上（VID-01）。
    private let original: LivePlace
    private var place: LivePlace
    private var microphone: String?
    private var sink: (any LiveSink)?, attempt: Attempt?, run: Run?, turn = 0, shape: EngineFrame.Shape?
    /// 上一段的流还在停。下一段与收尾都要等它停完，否则麦克风会被自己占着。
    private var draining: Task<Void, Never>?
    private var closing: Task<LiveEnding, Never>?
    private var waiters: [CheckedContinuation<LiveEnding, Never>] = [], ending: LiveEnding?
    private var watches: [Subscription] = [], looking: Task<Void, Never>?
    private var style = LiveFrameStyle.solid

    init(kit: LiveKit, seat: LiveSeat, spec: LiveFrameSpec, target: ScreenTarget, place: LivePlace, geometry: LiveGeometry, audio: LiveAudio, microphone: String?) {
        self.kit = kit; self.seat = seat; self.spec = spec; self.target = target; self.geometry = geometry; self.audio = audio
        original = place; self.place = place; self.microphone = microphone
        seat.holder = self
        watches = [
            kit.events.observe { [weak self] event in
                switch event {
                case .locked: self?.finish(.locked)
                case .willSleep: self?.finish(.sleeping)
                case .displaysChanged: self?.check()
                case .unlocked, .didWake: break   // 解锁后不续录（SES-03）
                }
            },
            seat.owner.onRevoke { [weak self] in self?.finish(.ownerDeactivated) },
        ]
        // Owner 已经停用时上面那句当场就收了尾，那时 `watches` 还没赋值，清不到。
        guard ending == nil else { watches = []; return }
        looking = Task { [weak self, environment = kit.environment] in
            while !Task.isCancelled {
                await environment.sleep(environment.check)
                guard let self, !Task.isCancelled else { return }
                check()
            }
        }
    }

    // MARK: 目标还是不是原来那样

    private enum Look { case same(LivePlace), changed, gone(LiveEnding.Reason) }
    private func look() -> Look {
        let now = kit.environment.place(target)
        switch target {
        case .window:
            guard let now else { return .gone(.targetClosed) }
            // 挪了位置不算变；换到缩放不同的屏上，像素就对不上了。
            return now.rect.size == original.rect.size && now.screen.display.scale == original.screen.display.scale ? .same(now) : .changed
        case .display(let display), .region(_, let display):
            if let now { return .same(now) }
            return kit.environment.screens().contains { $0.display.uuid == display.uuid } ? .changed : .gone(.displayRemoved)
        }
    }
    private func check() {
        guard ending == nil else { return }
        switch look() {
        case .same(let now): if now != place { place = now; showOutline() }
        case .changed: if run != nil { reframe() }   // 没有流开着的不改，继续时再核对
        case .gone(let reason): finish(reason)
        }
    }
    /// 取景变了：停在这里，等 `reconfirm()`。第一段还没有首帧就变了，没有可留的，直接结束。
    private func reframe() {
        if state == .ready { finish(.failed(tr("窗口大小变了")), .framingChanged) } else { abandon(); enter(.paused(.framingChanged)) }
    }

    // MARK: 一段的开与停

    private func open(_ mine: Attempt) async -> Arrival {
        await draining?.value
        // 等的时候可能又暂停了、结束了，或者另起了一次。
        guard attempt === mine, !Task.isCancelled, let sink else { return .superseded }
        switch look() {
        case .same: break
        case .changed: reframe(); return .superseded
        case .gone(let reason): finish(reason); return .superseded
        }
        turn += 1
        let (arrivals, arrive) = AsyncStream<Arrival>.makeStream(), turn = turn
        let pipe = LivePipe(sink: sink, base: clock.elapsed, shape: shape, followsShape: isWindow) { [weak self] event in
            // 用主队列而不用 Task：先后次序要与采集队列上一致。
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.received(event, in: turn) } }
        }
        let config = EngineConfig(width: geometry.width, height: geometry.height, source: FramingGeometry.source(target, original.rect, scale: original.screen.display.scale),
                                  fps: spec.fps, pixelFormat: spec.pixelFormat, showsCursor: spec.showsCursor, recordsSystemAudio: audio.system != nil, microphone: microphone)
        run = Run(turn: turn, pipe: pipe, opening: Task { [engine = kit.engine, target] in
            do throws(EngineFailure) { return .success(try await engine.start(target, config, output: pipe)) } catch {
                arrive.yield(.failed(error))
                return .failure(error)
            }
        }, arrive: arrive)
        for await arrival in arrivals { return arrival }
        return .superseded
    }
    /// `turn` 不对的，是已经关掉的那一段迟到的报告。
    private func received(_ event: LivePipe.Event, in turn: Int) {
        guard let run, run.turn == turn, ending == nil else { return }
        switch event {
        case .arrived(let shape):
            // 建流要一会儿，窗口可能在这期间变了；第一段又没有可比的样子，所以放行前先看目标本身。
            switch look() {
            case .changed: reframe()
            case .gone(let reason): finish(reason)
            case .same:
                guard run.pipe.admit() else { return }
                self.shape = shape
                clock.runningSince = kit.environment.now()
                enter(.running)
                run.arrive.yield(.running)
            }
        case .reframed: reframe()
        case .stopped(let failure): if state == .running { finish(for: failure) } else { run.arrive.yield(.failed(failure)) }
        }
    }
    /// 立即停：返回时不会再有一帧送出去，计时也停在这一刻。流本身稍后才停完，由 `draining` 记着。
    private func halt() {
        guard let run else { return }
        self.run = nil
        // 帧的时间略早于开始计时的那一刻，取较晚的，下一段才不会倒退。
        let sent = run.pipe.close(), ran = clock.runningSince?.duration(to: kit.environment.now()) ?? .zero
        clock = SessionClock(elapsed: max(clock.elapsed + ran, sent))
        run.arrive.yield(.superseded)
        draining = Task { [draining] in
            await draining?.value
            if case .success(let stream) = await run.opening.value { await stream.stop() }
        }
    }
    /// 停下，并作废正在进行的「开始」或「继续」，连同它的询问窗。
    private func abandon() {
        attempt?.asking?.cancel()
        attempt = nil
        halt()
    }
    private func enter(_ new: LiveState) { if new != state { state = new; changes.send() } }

    /// 开一段。音源起不来就问，用户点了才少录一路；其余失败都结束会话。
    private func openAsking() async throws(ActionError) {
        let mine = Attempt()
        attempt = mine
        while true {
            let arrival = await open(mine)
            if case .running = arrival { if attempt === mine { attempt = nil }; return }
            guard attempt === mine else { throw refusal }
            switch arrival {
            case .running, .superseded: finish(.stopped); throw refusal   // 没有人作废它，就是 Task 取消了
            case .failed(let failure):
                halt()
                let question: Question? = switch failure {
                case .systemAudio where audio.system != nil: .systemSoundFailed
                case .microphone where microphone != nil: .microphoneFailed
                default: nil
                }
                guard let question else { finish(for: failure); throw refusal }
                let asking = Task { [kit] in await kit.ask(question) }
                mine.asking = asking
                let answer = await withTaskCancellationHandler { await asking.value } onCancel: { asking.cancel() }
                // 问的时候可能锁屏、停用、又点了暂停或被取消，那时的「不录」不是用户点的。
                guard attempt === mine else { throw refusal }
                if Task.isCancelled { finish(.stopped); throw refusal }
                if answer != "other" { drop(failure) }
            }
        }
    }
    private func drop(_ failure: EngineFailure) {
        if failure == .systemAudio { audio.system = nil } else { audio.microphone = nil; microphone = nil; seat.releaseMicrophone() }
    }
    private func finish(for failure: EngineFailure) {
        let (reason, fault) = cause(of: failure)
        finish(reason, fault)
    }
    private func cause(of failure: EngineFailure) -> (LiveEnding.Reason, LiveFault?) {
        // 撤权时的错误码没有承诺，录制中途一律以再问一次系统的结果为准；建流时就说没有权限的，照它说的算。
        if !kit.permissions.isGranted(.screenCapture) || failure == .permission && state != .running { return (.permissionRevoked, nil) }
        if failure == .stoppedByUser { return (.stopped, nil) }
        if case .gone(let reason) = look() { return (reason, nil) }
        return switch failure {
        case .targetGone: (.targetClosed, nil)
        case .microphone: (.microphoneLost, nil)
        case .systemAudio: (.failed(tr("系统声音中断")), .systemAudio)
        case .permission, .stoppedByUser, .other: (.failed(tr("录制出错")), .broken)
        }
    }
    /// 会话已经结束时，等在 `start`、`resume` 里的一方收到什么。没有结束的，是取景变了，或被后来的暂停顶掉。
    private var refusal: ActionError {
        switch ending?.reason {
        case nil: state == .paused(.framingChanged) ? .stale : .cancelled
        case .stopped: .cancelled
        case .locked, .sleeping, .displayRemoved, .targetClosed: .stale
        case .permissionRevoked: .needsPermission(.screenCapture)
        case .microphoneLost: .failed(.capture, tr("麦克风断开"))
        case .ownerDeactivated: .disabled(seat.owner.component)
        case .failed(let text): .failed(.capture, text)
        }
    }

    // MARK: 会话

    func start(delivering sink: any LiveSink) async throws(ActionError) {
        guard ending == nil else { throw refusal }
        guard state == .ready, self.sink == nil else { throw .stale }
        self.sink = sink
        do throws(ActionError) { try await openAsking() } catch {
            _ = await closing?.value   // 抛出时席位已经放掉，调用方可以马上重来
            throw error
        }
    }
    func pause() async {
        guard ending == nil, state != .ready else { return }
        abandon()   // 正在继续的也顶掉
        if state == .running { enter(.paused(.byUser)) }
        await draining?.value
    }
    func resume() async throws(ActionError) {
        guard case .paused(let why) = state else { if state == .running { return }; throw .stale }
        guard attempt == nil else { return }   // 已经在继续，重复的一下不另开一段
        switch look() {
        case .gone(let reason): finish(reason); throw .stale
        case .changed: enter(.paused(.framingChanged)); throw .stale
        case .same: if why == .framingChanged { throw .stale }   // 尺寸回来了也要用户看过才继续
        }
        try await openAsking()
    }
    func reconfirm() async -> Bool {
        guard case .paused = state, attempt == nil, case .same(let now) = look() else { return false }
        place = now
        seat.surface.outline(.solid, at: now, isWindow: isWindow)
        let isConfirmed = await seat.surface.confirm(Framing.text(CGSize(width: geometry.width, height: geometry.height)))
        if ending == nil { showOutline() }
        guard isConfirmed, case .paused = state, attempt == nil, case .same = look() else { return false }
        shape = nil   // 用户看过的是现在的样子，从它重新比起
        do throws(ActionError) { try await openAsking(); return true } catch { return false }
    }

    private var isWindow: Bool { if case .window = target { true } else { false } }
    private func showOutline() { seat.surface.outline(style, at: place, isWindow: isWindow) }
    func attach(_ view: NSView, at anchor: LiveAnchor) { if ending == nil { seat.surface.attach(view, at: anchor) } }
    func setFrame(_ style: LiveFrameStyle) { if ending == nil { self.style = style; showOutline() } }
    func reveal() { if ending == nil { seat.surface.reveal() } }

    @discardableResult func stop() async -> LiveEnding { await finish(.stopped).value }
    func ended() async -> LiveEnding {
        if let closing { return await closing.value }
        return await withCheckedContinuation { waiters.append($0) }
    }
    /// 唯一的收尾。先到的原因算数，后来的只等同一个结果。
    @discardableResult private func finish(_ reason: LiveEnding.Reason, _ fault: LiveFault? = nil) -> Task<LiveEnding, Never> {
        if let closing { return closing }
        abandon()
        let ending = LiveEnding(reason, elapsed: clock.elapsed)
        self.ending = ending; self.fault = fault
        watches = []; looking?.cancel(); sink = nil
        let task = Task { [seat, draining] in
            // 流真的停了才放麦克风与席位，否则下一位会和它撞上。
            await draining?.value
            seat.free()
            waiters.forEach { $0.resume(returning: ending) }
            waiters = []
            return ending
        }
        closing = task
        enter(.ended(reason))
        return task
    }
}
