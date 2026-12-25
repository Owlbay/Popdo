import AppKit
import Contracts
import LiveCapture
import Look
import RecordCommon

/// 为什么停的，用在询问里。用户自己停的没有。
enum Ended: Equatable {
    case live(LiveEnding.Reason, Duration), writer(ClipWriter.Failure, Duration)
    init?(_ ending: LiveEnding, _ failure: ClipWriter.Failure?) {
        if let failure { self = .writer(failure, ending.elapsed) } else if ending.reason != .stopped { self = .live(ending.reason, ending.elapsed) } else { return nil }
    }
    var elapsed: Duration { switch self { case .live(_, let elapsed), .writer(_, let elapsed): elapsed } }
    var isFull: Bool { if case .writer(.diskFull, _) = self { true } else { false } }
    var title: String {
        let what = switch self {
        case .live(.targetClosed, _): "窗口关闭"
        case .live(.locked, _): "屏幕已锁定"
        case .live(.sleeping, _): "电脑睡眠"
        case .live(.microphoneLost, _): "麦克风断开"
        case .live(.permissionRevoked, _): "录屏权限被关闭"
        case .live(.displayRemoved, _): "显示器断开"
        case .writer(.overloaded, _): "处理不过来"
        case .writer(.diskFull, _): "磁盘已满"
        case .live, .writer(.broken, _): "录制出错"
        }
        return "\(what)，录制停了"
    }
    var detail: String {
        let kept = "前 \(elapsed.clockText) 已保留。"
        return if case .writer(.overloaded, _) = self { kept + "缩小范围可避免。" } else { kept }
    }
}

/// 一次录制，从准备条收起到文件封装好。
@MainActor final class Take {
    let call: Invocation, session: any LiveSession, source = ContentSource()
    private let library: ClipLibrary, prompts: any Prompts
    /// 恢复目录里的编号；没留下东西时为 nil。
    private(set) var clip: UUID?
    /// 写入一方要求停下的原因，或采集自己断了。
    private(set) var failure: ClipWriter.Failure?
    /// 起步了，首帧还没到。
    private(set) var isStarting = true
    /// 首帧已经写进去，算一段录制了。
    private(set) var isLive = false
    /// 写入的一方已经备好；此后开始不了就是没有画面。
    private(set) var isReady = false
    /// 用户不要了：点了「放弃」，或还没开始就停。
    private(set) var isUnwanted = false
    /// 结尾缺了什么。
    private(set) var gap: String?
    private var writer: ClipWriter?, bar: RecordBar?, minutes: Int?, asking: Task<Void, Never>?, isReconfirming = false
    private var watch: Subscription?, place: CGRect?, isDiscarded = false

    init(_ call: Invocation, _ session: any LiveSession, _ library: ClipLibrary, _ prompts: any Prompts) {
        self.call = call; self.session = session; self.library = library; self.prompts = prompts
    }
    var elapsed: Duration { session.clock.elapsed + (session.clock.runningSince?.duration(to: .now) ?? .zero) }

    /// 开始录，直到会话结束。抛错时会话可能还在，调用方去停。
    func run(workload: any Workload) async throws(ActionError) -> LiveEnding {
        let id = try library.begin(session.geometry, session.target, hasAudio: !session.audio.isSilent)
        clip = id
        do throws(ActionError) {
            let job = try workload.begin("录屏", .recording), folder = library.movie(id).deletingLastPathComponent()
            do throws(ActionError) {
                writer = try await ClipWriter(url: library.movie(id), geometry: session.geometry, sources: { [session] in session.audio.sources }, job: job,
                                              room: { await ClipWriter.room(at: folder, workload) }) { [weak self] in self?.receive($0) }
            } catch { job.finish(); throw error }
            isReady = true
            if Task.isCancelled || isUnwanted { throw .cancelled }
            try await session.start(delivering: writer!)
        } catch {
            isStarting = false
            if session.fault == .broken { failure = .broken }
            await writer?.cancel()
            drop()
            throw isUnwanted ? .cancelled : error
        }
        isStarting = false; isLive = true
        let bar = RecordBar(content) { [weak self] in self?.obey($0) }
        self.bar = bar
        session.attach(bar, at: .below)
        watch = session.changes.observe { [weak self] in self?.sync() }
        report()
        sync()
        return await withTaskCancellationHandler { await session.ended() } onCancel: { Task { @MainActor in await self.stop() } }
    }
    /// 封装。放弃的删掉并抛 `.cancelled`；一帧都没有的也不留。
    func finish(_ ending: LiveEnding) async throws(ActionError) -> Clip {
        watch = nil
        asking?.cancel()   // 已经停了，「放弃这段录制？」没得选了
        call.report(SessionStatus("正在生成视频", clock: SessionClock(elapsed: ending.elapsed)))
        guard let writer, let clip else { throw .failed(.internalError, "录制出错") }
        if isDiscarded { await writer.cancel(); drop(); throw .cancelled }
        let waiting = Task { [place] in await RecordFinishing.show(at: place) }
        defer { waiting.cancel() }
        let summary: ClipWriter.Summary
        do throws(ActionError) { summary = try await writer.finish(at: ending.elapsed) } catch { drop(); throw error }
        let done = try await library.finish(clip)
        gap = summary.gap(in: done)
        return done
    }
    private func drop() { if let clip { try? library.remove(clip) }; clip = nil }

    // MARK: 控制

    func pause() { Task { await session.pause() } }
    /// 取景变了会停在「窗口大小变了」，目标不在了会直接结束；两种都由 `state` 说，这里不用再报。
    func resume() {
        if session.state == .paused(.framingChanged) { reconfirm() } else { Task { do throws(ActionError) { try await session.resume() } catch { sync() } } }
    }
    /// 停止与放弃优先：不等暂停、继续做完。
    func stop() async {
        if !isLive { isUnwanted = true }
        place = bar?.window?.frame ?? place
        await session.stop()
    }
    private func reconfirm() {
        guard !isReconfirming else { return }
        isReconfirming = true
        Task { if !(await session.reconfirm()) { await stop() }; isReconfirming = false }
    }
    private func obey(_ command: RecordBar.Command) {
        switch command {
        case .pause: pause()
        case .resume: resume()
        case .stop: Task { await stop() }
        case .reconfirm: reconfirm()
        case .discard: discard()
        }
    }
    /// 问的时候照常录着。
    private func discard() {
        guard asking == nil else { return }
        asking = Task {
            let answer = await prompts.ask(Question(title: "放弃这段录制？", detail: "已录 \(elapsed.clockText)，放弃后无法找回。",
                                                    buttons: [.init(id: "discard", title: "放弃", role: .destructive), .init(id: "keep", title: "继续录制", role: .primary, isEscape: true)]))
            if answer.button == "discard", !Task.isCancelled { isUnwanted = true; isDiscarded = true; await stop() }
            asking = nil
        }
    }
    private func receive(_ event: ClipWriter.Event) {
        switch event {
        case .failed(let failure): self.failure = failure; Task { await stop() }
        case .room(let minutes): self.minutes = minutes; bar?.content = content
        case .level(let level): bar?.level = level
        }
    }

    // MARK: 显示

    private var content: RecordBar.Content {
        let what = if case .window = session.target { "窗口大小变了" } else { "分辨率变了" }
        let phase: RecordBar.Phase = switch session.state {
        case .paused(.framingChanged): .reframed(what)
        case .paused: .paused
        default: .recording
        }
        return .init(phase, clock: session.clock, audio: session.audio, minutes: minutes)
    }
    private var reported: LiveState?
    private func report() {
        guard reported != session.state else { return }
        reported = session.state
        call.report(SessionStatus("", paused: session.clock.runningSince == nil, clock: session.clock))
    }
    private func sync() {
        place = bar?.window?.frame ?? place
        if case .ended = session.state { return }
        if case .paused = session.state { session.setFrame(.dashed) } else { session.setFrame(.solid) }
        bar?.content = content
        report()
    }

    // MARK: 停用时保存

    private(set) var result: VideoResult?
    private var isSettled = false, waiters: [CheckedContinuation<Void, Never>] = []
    /// 录制有了下文：打开了结果，或什么都没有。
    func settle(_ result: VideoResult?) {
        guard !isSettled else { return }
        isSettled = true; isLive = false
        self.result = result
        watch = nil; asking?.cancel()
        waiters.forEach { $0.resume() }; waiters = []
    }
    func settled() async { if !isSettled { await withCheckedContinuation { waiters.append($0) } } }
    func save() async throws(ActionError) {
        await stop()
        await settled()
        guard let result else { throw .failed(.capture, "没有录到画面") }
        try await result.saveNow()
    }
}
extension LiveAudio { fileprivate var sources: Set<LiveSource> { Set([system.map { _ in .system }, microphone.map { _ in .microphone }].compactMap(\.self)) } }
