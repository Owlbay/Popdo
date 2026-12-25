import AppKit
import Contracts
import CoreMedia
import LiveCapture
import Look
import RecordCommon
import Words
import Synchronization

/// 为什么停的，用在询问里。用户自己停的、录满了的没有。
enum Ended: Equatable {
    case live(LiveEnding.Reason, Duration), writer(ClipWriter.Failure, Duration)
    init?(_ ending: LiveEnding, _ failure: ClipWriter.Failure?) {
        if let failure { self = .writer(failure, ending.elapsed) } else if ending.reason != .stopped { self = .live(ending.reason, ending.elapsed) } else { return nil }
    }
    var title: String {
        let what: String? = switch self {
        case .live(.targetClosed, _): tr("窗口关闭")
        case .live(.locked, _): tr("屏幕已锁定")
        case .live(.sleeping, _): tr("电脑睡眠")
        case .live(.permissionRevoked, _): tr("录屏权限被关闭")
        case .live(.displayRemoved, _): tr("显示器断开")
        case .writer(.overloaded, _): tr("处理不过来")
        case .writer(.diskFull, _): tr("磁盘已满")
        case .live, .writer(.broken, _): nil
        }
        // 说不出原因的整句另写：把「录制出错」套进插值，英文会把同一件事说两遍。
        return what.map { tr("\($0)，录制停了") } ?? tr("录制出错，录制停了")
    }
    var detail: String {
        let elapsed = switch self { case .live(_, let elapsed), .writer(_, let elapsed): elapsed }
        return if case .writer(.overloaded, _) = self { tr("前 \(elapsed.clockText) 已保留。缩小范围可避免。") } else { tr("前 \(elapsed.clockText) 已保留。") }
    }
}

/// 还没录完时的名字；录完的那一份叫「动图」。
var gifRecording: String { tr(key: .init("recording.gif", defaultValue: "录动图", comment: "正在录、还没录完的那一份的名字，不是命令")) }

/// 只收上限以内的画面，头一次超出时说一声。
private final class Capped: LiveSink {
    private let sink: any LiveSink, limit: CMTime, onFull: @MainActor @Sendable () -> Void, isFull = Mutex(false)
    init(_ sink: any LiveSink, limit: Duration, onFull: @escaping @MainActor @Sendable () -> Void) { self.sink = sink; self.limit = limit.media; self.onFull = onFull }
    func video(_ frame: LiveFrame) {
        if frame.time < limit { return sink.video(frame) }
        if isFull.withLock({ let was = $0; $0 = true; return !was }) { Task { @MainActor [onFull] in onFull() } }
    }
    func audio(_ samples: LiveSamples) {}   // 动图没有声音
}

/// 录一段无声的视频，从准备条收起到文件封装好。到上限自己停。
@MainActor final class GIFTake {
    let call: Invocation, session: any LiveSession, source = ContentSource()
    private let library: ClipLibrary, prompts: any Prompts
    private(set) var clip: UUID?
    /// 写入一方要求停下的原因，或采集自己断了、录好的读不出来。
    private(set) var failure: ClipWriter.Failure?
    /// 结尾缺了什么。
    private(set) var gap: String?
    /// 起步了，首帧还没到。
    private(set) var isStarting = true
    /// 首帧已经写进去，算一段录制了。
    private(set) var isLive = false
    /// 写入的一方已经备好；此后开始不了就是没有画面。
    private(set) var isReady = false
    /// 到上限自己停的。
    private(set) var isFull = false
    private var isUnwanted = false, isDiscarded = false, isReconfirming = false
    private var writer: ClipWriter?, bar: RecordBar?, minutes: Int?, asking: Task<Void, Never>?, limit: Task<Void, Never>?, watch: Subscription?, place: CGRect?

    init(_ call: Invocation, _ session: any LiveSession, _ library: ClipLibrary, _ prompts: any Prompts) {
        self.call = call; self.session = session; self.library = library; self.prompts = prompts
    }
    var elapsed: Duration { min(session.clock.elapsed + (session.clock.runningSince?.duration(to: .now) ?? .zero), GIFExport.longest) }

    /// 开始录，直到会话结束。抛错时会话可能还在，调用方去停。
    func run(workload: any Workload) async throws(ActionError) -> LiveEnding {
        let id = try library.begin(session.geometry, session.target, hasAudio: false)
        clip = id
        do throws(ActionError) {
            let job = try workload.begin(gifRecording, .recording), folder = library.movie(id).deletingLastPathComponent()
            do throws(ActionError) {
                writer = try await ClipWriter(url: library.movie(id), geometry: session.geometry, sources: { [] }, job: job, room: { await ClipWriter.room(at: folder, workload) }) { [weak self] in self?.receive($0) }
            } catch { job.finish(); throw error }
            isReady = true
            if Task.isCancelled || isUnwanted { throw .cancelled }
            try await session.start(delivering: Capped(writer!, limit: GIFExport.longest) { [weak self] in self?.fill() })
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
        sync()
        return await withTaskCancellationHandler { await session.ended() } onCancel: { Task { @MainActor in await self.stop() } }
    }
    /// 封装。放弃的删掉并抛 `.cancelled`；一帧都没有的也不留。
    func finish(_ ending: LiveEnding) async throws(ActionError) -> Clip {
        watch = nil; limit?.cancel(); limit = nil
        asking?.cancel()   // 已经停了，「放弃这段录制？」没得选了
        let elapsed = min(ending.elapsed, GIFExport.longest)
        call.report(SessionStatus(tr("正在生成视频"), clock: SessionClock(elapsed: elapsed)))
        guard let writer, let clip else { throw .failed(.internalError, tr("录制出错")) }
        if isDiscarded { await writer.cancel(); drop(); throw .cancelled }
        let waiting = Task { [place] in await RecordFinishing.show(at: place) }
        defer { waiting.cancel() }
        let summary: ClipWriter.Summary
        do throws(ActionError) { summary = try await writer.finish(at: elapsed) } catch { drop(); throw error }
        do throws(ActionError) {
            let done = try await library.finish(clip)
            gap = summary.gap(in: done)
            return done
        } catch { drop(.broken); throw error }
    }
    /// 动图不做恢复，没用上的当场删。
    func drop(_ failure: ClipWriter.Failure? = nil) {
        if let failure { self.failure = failure }
        if let clip { try? library.remove(clip) }
        clip = nil
    }

    // MARK: 控制

    func pause() { Task { await session.pause() } }
    /// 取景变了会停在「窗口大小变了」，目标不在了会直接结束；两种都由 `state` 说，这里不用再报。
    func resume() {
        if session.state == .paused(.framingChanged) { reconfirm() } else { Task { do throws(ActionError) { try await session.resume() } catch { sync() } } }
    }
    func stop() async {
        if !isLive { isUnwanted = true }
        place = bar?.window?.frame ?? place
        await session.stop()
    }
    private func fill() { isFull = true; Task { await stop() } }
    /// 画面不动时一帧都不来，所以时间也自己看着。暂停的不算。
    private func watchLimit() {
        limit?.cancel()
        guard session.clock.runningSince != nil else { limit = nil; return }
        let left = GIFExport.longest - elapsed
        limit = Task { [weak self] in
            guard (try? await Task.sleep(for: left)) != nil, let self, session.clock.runningSince != nil else { return }
            fill()
        }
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
            let answer = await prompts.ask(Question(title: tr("放弃这段录制？"), detail: tr("已录 \(elapsed.clockText)，放弃后无法找回。"),
                                                    buttons: [.init(id: "discard", title: tr("放弃"), role: .destructive), .init(id: "keep", title: tr("继续录制"), role: .primary, isEscape: true)]))
            if answer.button == "discard", !Task.isCancelled { isUnwanted = true; isDiscarded = true; await stop() }
            asking = nil
        }
    }
    private func receive(_ event: ClipWriter.Event) {
        switch event {
        case .failed(let failure): self.failure = failure; Task { await stop() }
        case .room(let minutes): self.minutes = minutes; bar?.content = content
        case .level: break
        }
    }

    // MARK: 显示

    private var content: RecordBar.Content {
        let what = if case .window = session.target { tr("窗口大小变了") } else { tr("分辨率变了") }
        let phase: RecordBar.Phase = switch session.state {
        case .paused(.framingChanged): .reframed(what)
        case .paused: .paused
        default: .recording
        }
        return .init(phase, clock: session.clock, minutes: minutes, limit: GIFExport.longest)
    }
    private var reported: LiveState?
    private func sync() {
        place = bar?.window?.frame ?? place
        if case .ended = session.state { return }
        if case .paused = session.state { session.setFrame(.dashed) } else { session.setFrame(.solid) }
        bar?.content = content
        watchLimit()
        guard reported != session.state else { return }
        reported = session.state
        call.report(SessionStatus("", paused: session.clock.runningSince == nil, clock: session.clock))
    }

    // MARK: 停用时保存

    private(set) var result: GIFResult?
    private var isSettled = false, waiters: [CheckedContinuation<Void, Never>] = []
    /// 录制有了下文：打开了结果，或什么都没有。
    func settle(_ result: GIFResult?) {
        guard !isSettled else { return }
        isSettled = true; isLive = false
        self.result = result
        watch = nil; asking?.cancel(); limit?.cancel()
        waiters.forEach { $0.resume() }; waiters = []
    }
    func settled() async { if !isSettled { await withCheckedContinuation { waiters.append($0) } } }
    func save() async throws(ActionError) {
        await stop()
        await settled()
        guard let result else { throw .failed(.capture, tr("没有录到画面")) }
        try await result.saveNow()
    }
}
