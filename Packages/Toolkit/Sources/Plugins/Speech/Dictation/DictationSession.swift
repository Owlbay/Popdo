import Contracts
import MicrophoneAccess
import SpeechCommon
import Words

/// 听写用到的外界。
@MainActor struct DictationTools {
    let owner: Owner
    let microphone: any MicrophoneService, preferences: any Preferences, events: any SystemEvents, permissions: any PermissionGate
    let insertion: (any TextInsertion)?, transcription: (any ClipTranscription)?
}

/// 外接转写用的录音，记在账本上。发送失败后由组件留着，等用户重新发送或关掉提示。
@MainActor final class Recording {
    let clip: AudioClip
    /// 收音为什么中途停了：重新发送得到的文字同样不能插入（MIC-03）。
    let interruption: Interruption?
    private let hold: Hold
    init(_ clip: AudioClip, _ interruption: Interruption?, hold: Hold) { self.clip = clip; self.interruption = interruption; self.hold = hold }
    func release() { hold.release() }
}

/// 一次听写，从占下麦克风到拿到文字。不碰窗口，也不直接碰系统框架。
///
/// 松手、停止、到时、中断、识别结果都排进同一条信号，一次只处理一个，先到的算数。
/// 收场以后这条信号没人听了，迟到的回调因此碰不到下一次听写（MIC-03）。
@MainActor final class DictationSession {
    enum Outcome {
        case review(String, Interruption?, InsertionTicket?)
        case notice(Tip, Recording? = nil)
        /// 误触：没有声音，也没有什么要交代的。
        case quiet
        /// 确认框里点了「重录」。
        case redo
    }
    /// 提前收场：给出结果，或抛错。
    private enum Halt: Error { case outcome(Outcome), failed(ActionError) }
    private enum Signal {
        /// 有人改了 `wantsStop`、`isCancelled` 或 `interruption`。
        case wake
        case sound(Double), tick, speech(SpeechUpdate), timeout, noSample
        case choiceChanged, reply(Result<TranscriptionOutcome, ActionError>)
    }
    /// 片段比这还静就当没有声音，不发给外接服务。约 −45 dBFS，待真机调整。
    static let silence = 0.006
    /// 停止后最多等最终结果这么久。
    static let patience = Duration.seconds(5)
    /// 设备打开后最多等第一块样本这么久：蓝牙耳机要一两秒，虚拟设备可能永远不来。
    static let warmup = Duration.seconds(5)

    let id: InvocationID
    private let call: Invocation, tools: DictationTools, environment: DictationEnvironment, key: String?
    private let show: (PanelState.Strip) -> Void
    private let signals: AsyncStream<Signal>, signal: AsyncStream<Signal>.Continuation
    private var isHold: Bool { call.trigger == .hold }
    /// 收场后结束，给 `shutdown()` 等。
    let ended: AsyncStream<Never>, end: AsyncStream<Never>.Continuation

    private var wantsStop = false, isCancelled = false, interruption: Interruption?
    private var hasAsked = false, isResending = false
    private var microphone: Hold?, capture: (any AudioCapture)?, speech: (any SpeechTask)?
    private var aim: Task<InsertionTicket, Never>?
    /// 收音期间才有的几样，停下即撤。
    private var clock: Task<Void, Never>?, watch: Subscription?
    private var settled: SpeechUpdate?, draft = ""

    init(_ call: Invocation, tools: DictationTools, environment: DictationEnvironment, key: String?, show: @escaping (PanelState.Strip) -> Void) {
        id = call.id
        self.call = call; self.tools = tools; self.environment = environment; self.key = key; self.show = show
        (signals, signal) = AsyncStream.makeStream()
        (ended, end) = AsyncStream.makeStream()
    }

    /// 松手、再按一次、菜单或浮条上的停止。转写期间再来一次不理会。
    func finish() { wantsStop = true; signal.yield(.wake) }
    /// 浮条上的 ×。
    func cancel() { isCancelled = true; signal.yield(.wake) }

    /// - Parameter resending: 上次没发成的录音；有它就不再收音。
    func run(resending: Recording? = nil) async throws(ActionError) -> Outcome {
        defer { end.finish() }
        interruption = resending?.interruption
        isResending = resending != nil
        var result: Result<Outcome, ActionError>
        do throws(Halt) {
            result = .success(try await resending == nil ? record() : send(resending!, language: language(DictationSettings.load(tools.preferences))))
        } catch {
            switch error { case .outcome(let outcome): result = .success(outcome); case .failed(let error): result = .failure(error) }
        }
        await stopListening()
        speech?.cancel()
        signal.finish()
        if Task.isCancelled || isCancelled || !tools.owner.isActive { result = .failure(.cancelled) }
        var isAimed = false, isKept = false
        if case .success(.review(_, _, .some)) = result { isAimed = true }
        if case .success(.notice(_, .some)) = result { isKept = true }
        if !isAimed, let aim { tools.insertion?.discard(await aim.value) }
        if !isKept { recording?.release(); resending?.release() }
        return try result.get()
    }

    // MARK: 准备与收音

    private var recording: Recording?

    private func record() async throws(Halt) -> Outcome {
        do throws(ActionError) { microphone = try tools.microphone.acquire(as: Wording.title, for: id) } catch {
            if case .busy = error { return .notice(.busy(tools.microphone.user?.title ?? tr(key: .init("recording.screen", defaultValue: "录屏", comment: "占着麦克风的那件事，认不出是谁时的叫法")))) }
            throw .failed(error)
        }
        let settings = DictationSettings.load(tools.preferences)
        // 目标要在用户动手之前记下，又不能拖慢开始，所以和后面几步同时进行。
        if settings.insertsIntoOtherApps, let insertion = tools.insertion { aim = Task { await insertion.capture() } }

        let isSystem = tools.transcription.map { $0.choice == .system } ?? true
        // 首选的服务用不了，要在开口之前说，不能等录完。
        if !isSystem, let tip = chosen.problem { throw .outcome(.notice(tip)) }
        try await allow(.microphone)
        if isSystem { try await allow(.speechRecognition) }
        if wantsStop { throw .outcome(hasAsked && isHold ? .notice(.pressAgain(key)) : .quiet) }

        // 仅用外接时不碰系统识别器（MIC-02）。
        if isSystem { try openSpeech(settings) }
        let tap = SampleTap(speech: speech) { [signal] in signal.yield(.sound($0)) }
        let held = isSystem ? nil : tools.owner.ledger.hold(label: tr("听写录音"), bytes: AudioClip.maximumSamples * 2, for: tools.owner)
        defer { if recording == nil { held?.release() } }
        try await listen(tap, settings)
        if !isSystem, let held { recording = Recording(tap.drain(), interruption, hold: held) }

        guard let recording else { return try await settle() }
        if recording.clip.peak < Self.silence { throw .outcome(silent) }
        if let interruption { throw .outcome(.notice(.unsent(interruption), recording)) }
        return try await send(recording, language: language(settings))
    }

    /// 收到停止、到时、中断或识别器自己结束为止。返回时麦克风已经放开。
    private func listen(_ tap: SampleTap, _ settings: DictationSettings) async throws(Halt) {
        watch = tools.events.observe { [weak self] event in
            switch event {
            case .locked: self?.interrupt(.locked)
            case .willSleep: self?.interrupt(.asleep)
            default: break
            }
        }
        let capture = environment.capture()
        self.capture = capture
        do throws(CaptureFailure) {
            try await capture.start(device: settings.microphone?.id, samples: { tap.take($0) }, lost: { [weak self] in Task { @MainActor in self?.lose() } })
        } catch { throw .outcome(.notice(.noMicrophone)) }
        try checkAlive()

        let warmup = Task { [signal, environment] in await environment.wait(Self.warmup); if !Task.isCancelled { signal.yield(.noSample) } }
        defer { warmup.cancel() }
        var strip = PanelState.Listening(isHold: isHold, key: key), began: ContinuousClock.Instant?
        if !shouldStop { for await signal in signals {
            try checkAlive()
            switch signal {
            case .sound(let level):
                if began == nil {
                    // 采集真的在进行了才算开始：菜单、发起方都以首次报告为准。
                    began = .now
                    warmup.cancel()
                    call.report(SessionStatus(tr("正在听"), clock: SessionClock(runningSince: began)))
                    startClock()
                }
                strip.levels = (strip.levels + [level]).suffix(PanelState.Listening.bars)
                show(.listening(strip))
            case .noSample: if began == nil { throw .outcome(.notice(.noMicrophone)) }
            case .tick:
                strip.seconds += 1
                if strip.seconds >= Wording.limit { wantsStop = true } else { show(.listening(strip)) }
            case .speech(.draft(let text)):
                draft = text; strip.draft = text
                if began != nil { show(.listening(strip)) }
            case .speech(let update): settled = update
            default: break
            }
            if shouldStop { break }
        } }
        try checkAlive()
        // 先换成「正在转写」再停：停设备要等一会儿，这期间不该还显示正在听，菜单也不该还给「停止」。
        if let began {
            show(.transcribing(draft: draft))
            call.report(SessionStatus(tr("正在转写"), clock: SessionClock(elapsed: ContinuousClock.now - began), isFinishing: true))
        }
        await stopListening()
        guard began != nil else {
            if settled != nil, !wantsStop, interruption == nil { throw .outcome(.notice(.noSound)) }   // 识别器一开始就出错
            // 松手早于第一块样本是误触；设备当场就断了则要交代。
            throw .outcome(interruption == .disconnected ? .notice(.noMicrophone) : interruption == .revoked ? .notice(.denied(.microphone)) : .quiet)
        }
        try checkAlive()
    }
    private var shouldStop: Bool { wantsStop || interruption != nil || settled != nil }

    private func startClock() {
        let ticks = environment.ticks()
        clock = Task { [signal] in for await _ in ticks { signal.yield(.tick) } }
    }
    private func interrupt(_ why: Interruption) {
        if interruption == nil { interruption = why }
        signal.yield(.wake)
    }
    private func lose() { interrupt(tools.permissions.isGranted(.microphone) ? .disconnected : .revoked) }

    /// 顺序固定：停采集，放麦克风，之后才等文字（MIC-03）。可重复调用。
    private func stopListening() async {
        clock?.cancel(); clock = nil
        watch = nil
        if let capture { await capture.stop() }
        capture = nil
        microphone?.release(); microphone = nil
    }

    // MARK: 权限与识别器

    private func checkAlive() throws(Halt) { if Task.isCancelled || isCancelled || !tools.owner.isActive { throw .failed(.cancelled) } }

    /// 没问过就请求；问过没给只提示，不再弹窗。
    private func allow(_ permission: Permission) async throws(Halt) {
        if tools.permissions.isGranted(permission) { return }
        if tools.permissions.wasAsked(permission) { throw .outcome(.notice(.denied(permission))) }
        hasAsked = true
        let isGranted: Bool
        do throws(ActionError) { isGranted = try await tools.permissions.request(permission) } catch { throw .failed(error) }
        try checkAlive()
        if !isGranted { throw .outcome(.notice(.denied(permission))) }
    }
    private func openSpeech(_ settings: DictationSettings) throws(Halt) {
        let engine = environment.engine
        guard let language = settings.language ?? Languages.standard(environment.preferredLanguages(), engine) else { throw .outcome(.notice(.unsupported)) }
        switch engine.support(language) {
        case .unsupported: throw .outcome(.notice(.unsupported))
        case .unavailable: throw .outcome(.notice(.unavailable))
        case .ready: break
        }
        do throws(ActionError) { speech = try engine.begin(language) { [signal] in signal.yield(.speech($0)) } } catch { throw .outcome(.notice(.unavailable)) }
    }
    private func language(_ settings: DictationSettings) -> String { settings.language ?? Languages.plain(environment.preferredLanguages().first) }

    // MARK: 等文字

    /// 等系统识别的最终结果。草稿不交付：等不到就说没有转写出来。
    /// - Parameter recording: 正在识别的是一段录好的；没转写出来时留着它。
    private func settle(_ recording: Recording? = nil) async throws(Halt) -> Outcome {
        let wait = tools.owner.ledger.hold(label: tr("听写转写"), for: tools.owner)
        defer { wait.release() }
        speech?.finish()
        if settled == nil {
            let timer = Task { [signal, environment] in await environment.wait(Self.patience); if !Task.isCancelled { signal.yield(.timeout) } }
            defer { timer.cancel() }
            loop: for await signal in signals {
                try checkAlive()
                switch signal {
                case .speech(.draft(let text)): draft = text; show(.transcribing(draft: text))
                case .speech(let update): settled = update; break loop
                case .timeout: settled = .failed; break loop
                default: break
                }
            }
        }
        try checkAlive()
        if case .final(let text) = settled { return try await review(text) }
        // 录好的那段已经量过音量，没有结果不等于没有声音。
        if let recording { return unsent(recording) }
        return draft.isEmpty ? silent : .notice(.noResult)
    }
    /// 没有文字。收音被打断的不多说；用户自己点了重新发送的，总要有个交代。
    private var silent: Outcome { interruption == nil || isResending ? .notice(.noSound) : .quiet }
    private func review(_ text: String) async throws(Halt) -> Outcome {
        let text = Wording.oneLine(text).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return silent }
        let ticket = interruption == nil ? await aim?.value : nil
        try checkAlive()
        return .review(text, interruption, ticket)
    }

    // MARK: 外接

    /// 首选的外接服务；用不了时给出该提示什么。
    private var chosen: (transcription: (any ClipTranscription)?, problem: Tip?) {
        guard let transcription = tools.transcription, case .service(let id) = transcription.choice, let service = transcription.services.first(where: { $0.id == id })
        else { return (nil, .noService) }
        return (transcription, service.problem.map { .blocked(service: service.title, reason: $0) })
    }
    /// 没转写出来，录音还在。
    private func unsent(_ recording: Recording) -> Outcome { .notice(.unanswered, recording) }
    /// 重新发送没有收音这一段，真的发出去才算开始，随即就是收尾。
    private func reportResending() { if isResending { call.report(SessionStatus(tr("正在转写"), isFinishing: true)) } }
    /// 确认、发送、等结果。期间换了识别方式就作废这一次，照新的重新走；旧结果不会再显示（XFR-05）。
    private func send(_ recording: Recording, language: String) async throws(Halt) -> Outcome {
        while true {
            if tools.transcription.map({ $0.choice == .system }) ?? true { return try await recognize(recording) }
            let (found, problem) = chosen
            if let problem { return .notice(problem, recording) }
            guard let transcription = found else { return .notice(.noService, recording) }
            let choice = transcription.choice
            let wait = tools.owner.ledger.hold(label: tr("听写转写"), for: tools.owner)
            defer { wait.release() }
            show(.none)   // 确认框是外接出口的，这期间浮条让开
            let watch = transcription.changes.observe { [signal] in if transcription.choice != choice { signal.yield(.choiceChanged) } }
            defer { watch.cancel() }
            var isCurrent = true
            let work = Task { [signal, show, reportResending] in
                let result: Result<TranscriptionOutcome, ActionError>
                do throws(ActionError) {
                    result = .success(try await transcription.transcribe(recording.clip, language: language) {
                        if isCurrent { show(.transcribing(draft: "")); reportResending() }
                    })
                } catch { result = .failure(error) }
                if isCurrent { signal.yield(.reply(result)) }
            }
            var reply: Result<TranscriptionOutcome, ActionError>?
            loop: for await signal in signals {
                if Task.isCancelled || isCancelled { break }
                switch signal {
                case .reply(let result): reply = result; break loop
                case .choiceChanged: break loop
                default: break
                }
            }
            isCurrent = false
            if reply == nil { work.cancel(); await work.value }
            try checkAlive()
            switch reply {
            case nil: continue
            case .success(.text(let text)): return try await review(text)
            case .success(.rerecord): return .redo
            case .success(.noService): return .notice(.noService, recording)
            case .success(.failed(let title, let detail, let canResend)):
                return .notice(.failed(title: title, detail: detail, canResend: canResend), canResend ? recording : nil)
            case .failure(.cancelled): throw .failed(.cancelled)
            case .failure: return unsent(recording)
            }
        }
    }
    /// 录完之后才改回系统识别：把这一段交给系统，不必重录。没有授权、不支持这种语言时录音留着，处理完还能再来。
    private func recognize(_ recording: Recording) async throws(Halt) -> Outcome {
        do throws(Halt) {
            try await allow(.speechRecognition)
            try openSpeech(DictationSettings.load(tools.preferences))
        } catch {
            switch error {
            case .outcome(.notice(let tip, _)): return .notice(tip, recording)
            case .failed(.cancelled), .outcome: throw error
            case .failed: return unsent(recording)
            }
        }
        show(.transcribing(draft: ""))
        reportResending()
        speech?.append(recording.clip.samples)
        return try await settle(recording)
    }
}
