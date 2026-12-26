import Contracts
import Foundation
import MicrophoneAccess
import SpeechCommon
import Words

/// 听写：按键说话，松开得到文字，校对后复制或写进原来的应用。
/// 一次听写是一次 `perform`，到结果面板或提示出现为止；面板之后由组件自己拿着。
public final class DictationComponent: Component {
    static let start: ActionID = "speech.dictation.start"
    static let scope: ScopeID = "speech.result"
    public nonisolated static let manifest = ComponentManifest(
        id: "speech.dictation", title: name("听写"), enabledByDefault: false,
        actions: [
            ActionDescriptor(id: "speech.dictation.start", title: name("听写"), aliases: synonyms("按住说话、语音输入、说话转文字、语音转文字"), symbol: "mic",
                             entries: [.menu, .search, .hotkey, .resultPanel], triggers: [.press, .hold],
                             requires: [Capability.microphone.id, Capability.clipboard.id, Capability.preferences.id, Capability.systemEvents.id],
                             onRepeat: .finish, controls: [.finish, .reveal], effects: [.recordsAudio, .writesClipboard], prefersHold: true),
            .fixedKey("speech.dictation.key.deliver", tr("复制或插入"), in: "speech.result", KeyCombo(36)),
            .fixedKey("speech.dictation.key.discard", tr("放弃"), in: "speech.result", KeyCombo(53)),
        ],
        optional: [Capability.handoff.id, Capability.textInsertion.id, Capability.clipTranscription.id,
                   Capability.permissions.id, Capability.shortcuts.id, Capability.reveal.id],
        permissions: [.microphone: tr("听写时用麦克风收音，说完就停"), .speechRecognition: tr("在这台电脑上把你说的话转成文字"),
                      .accessibility: tr("把听写的文字写进你正在用的输入框")],
        symbol: "mic", scopeTitles: ["speech.result": tr("听写结果")], optionalPermissions: [.speechRecognition, .accessibility])

    var environment = DictationEnvironment.system { didSet { surface = nil } }

    private let owner: Owner
    private let microphone: any MicrophoneService, clipboard: any Clipboard, preferences: any Preferences, events: any SystemEvents
    private let handoff: (any ActionHandoff)?, permissions: (any PermissionGate)?, shortcuts: (any Shortcuts)?, revealer: (any Revealing)?
    private let insertion: (any TextInsertion)?, transcription: (any ClipTranscription)?

    private var surface: (any PanelSurface)?
    private(set) var state = PanelState()
    private var session: DictationSession?
    /// 组件自己起的工作：交付、复核、翻译、重来。停用时逐个取消并等完。
    private var jobs: [UUID: Task<Void, Never>] = [:]

    // 提示
    private var recording: Recording?, occupant: MicrophoneUser?
    private var tips = 0
    /// 一条提示和它留着的录音。
    private struct Unsent { let tip: Tip, recording: Recording? }
    /// 没发成的录音和它的提示。又按了一次听写时先收在这里，真的开始收音了才丢；没录成就放回去。
    private var unsent: Unsent? { didSet { if let old = oldValue?.recording, old !== unsent?.recording, old !== recording { old.release() } } }
    /// 下一次从结果面板或提示进来的 `perform` 是自己发起的，带着这些来意。`from` 是点的那条提示，被拒绝时放回去。
    private struct Again { let id = UUID(); var drops = false, from: Unsent? }
    private var again: Again?, isAgain: Subscription?

    // 校对
    private var ticket: InsertionTicket?
    /// 这些文字不能再插入：录音中断过，或已经写过一次。到面板关闭为止。
    private var lock: Note?
    private var block: InsertionBlock?
    /// 刚才的操作没成。做别的事就撤下。
    private var mishap: Note?
    private var delivery: Task<Void, Never>?
    private var checks = 0
    private var watches: [Subscription] = []

    public init(context: ComponentContext) throws(ActionError) {
        owner = context.owner
        microphone = try context.service(.microphone); clipboard = try context.service(.clipboard)
        preferences = try context.service(.preferences); events = try context.service(.systemEvents)
        handoff = try? context.service(.handoff); permissions = try? context.service(.permissions)
        shortcuts = try? context.service(.shortcuts); revealer = try? context.service(.reveal)
        insertion = try? context.service(.textInsertion); transcription = try? context.service(.clipTranscription)
    }

    // MARK: 一次听写

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        guard call.action == Self.start, session == nil else { throw .notAccepted }
        guard let permissions else { throw .missing(Capability.permissions.id) }
        var intent = Again()
        if call.source == .resultPanel, let again { intent = again; self.again = nil }
        if case .notice(let tip, _) = state.strip, let recording { unsent = Unsent(tip: tip, recording: recording); self.recording = nil }
        clearTip()
        render()
        var isListening = false
        let tools = DictationTools(owner: owner, microphone: microphone, preferences: preferences, events: events, permissions: permissions,
                                   insertion: insertion, transcription: transcription)
        let session = DictationSession(call, tools: tools, environment: environment, key: shortcuts?.combo(for: Self.start)?.displayText) { [weak self] strip in
            guard let self else { return }
            // 「重录」要丢的那段，等真的开始收音了再丢：麦克风用不了时文字还在。
            // 上次没发成的录音也一样。
            if case .listening = strip, !isListening {
                isListening = true
                if intent.drops { closeReview() }
                unsent = nil
            }
            state.strip = strip
            render()
        }
        self.session = session
        defer { self.session = nil; bringBack(); render() }
        state.review?.canRedo = false
        let outcome: DictationSession.Outcome
        do throws(ActionError) { outcome = try await session.run(resending: intent.from?.recording) } catch { state.strip = .none; throw error }
        switch outcome {
        case .review(let text, let why, let ticket):
            try await receive(text, why, ticket)
            return .empty
        case .notice(let tip, let recording):
            show(tip, keeping: recording)
            throw tip.error
        case .quiet: state.strip = .none
        case .redo:
            state.strip = .none
            // 这一次收场以后才能再发起，否则会被当成「再按一次即停」。
            isAgain = handoff?.changes.observe { [weak self] in
                guard let self, self.session == nil else { return }
                isAgain = nil
                restart(Again())
            }
        }
        throw .cancelled
    }
    public func control(_ control: SessionControl, session id: InvocationID) {
        switch control {
        case .finish: if session?.id == id { session?.finish() }
        case .reveal: surface?.bringForward()
        default: break
        }
    }

    /// 得到文字。上一段还没处理时接在它后面，绝不丢。
    private func receive(_ text: String, _ why: Interruption?, _ ticket: InsertionTicket?) async throws(ActionError) {
        var block: InsertionBlock?
        // 上一段正在写出去，等它有了结果，免得连新的一起收走。复核期间用户也可能按下回车，所以复核完再看一次。
        repeat {
            while let delivery { await delivery.value }
            if let ticket { block = await insertion?.check(ticket) }
        } while delivery != nil
        if Task.isCancelled || !owner.isActive {
            if let ticket { insertion?.discard(ticket) }
            state.strip = .none
            throw .cancelled
        }
        if let old = self.ticket { insertion?.discard(old) }
        self.ticket = ticket; self.block = block
        checks += 1
        mishap = nil
        if let why { lock = Note(text: why.text) }
        let isNew = state.review == nil
        state.strip = .none
        state.review = PanelState.Review(text: SpokenText.join(state.review?.text ?? "", text), note: nil, target: nil)
        if isNew || watches.isEmpty { watch() }
        render()
        // 接在上一段后面时键盘可能早回到别的应用了，与第一次出结果一样拿回来。
        if !isNew { surface?.bringForward() }
    }

    private func render() {
        if state.review != nil { fill() }
        if state.isEmpty, surface == nil { return }
        let surface = surface ?? environment.surface()
        self.surface = surface
        surface.send = { [weak self] in self?.receive($0) }
        surface.show(state)
    }

    // MARK: 浮条与面板上的操作

    func receive(_ command: PanelCommand) {
        guard owner.isActive else { return }
        switch command {
        case .stop: session?.finish()
        case .cancel: session?.cancel()
        case .act: act()
        case .dismiss: dropTip(); render()
        case .edit(let text): if state.review?.isBusy == false { state.review?.text = text; render() }
        case .deliver: deliver()
        case .copy: deliver(copies: true)
        case .translate: translate()
        case .redo: if state.review?.canRedo == true { mishap = nil; restart(Again(drops: true)) }
        case .discard: closeReview(); render()
        case .allow: revealer?.reveal(.permission(.accessibility))
        case .focusChanged: recheck()
        }
    }

    // MARK: 提示

    private func show(_ tip: Tip, keeping recording: Recording?) {
        tips += 1
        if case .busy = tip { occupant = microphone.user }
        let hasButton = switch tip {
        case .busy: occupant != nil
        case .noSound, .noResult: handoff != nil
        case .unsent: handoff != nil && recording != nil
        case .failed(_, _, let canResend): handoff != nil && (!canResend || recording != nil)
        case .pressAgain: false
        default: revealer != nil
        }
        // 没有能重新发送的按钮，就没有理由留着录音。
        if hasButton { self.recording = recording } else { recording?.release() }
        state.strip = .notice(tip, hasButton: hasButton)
        render()
        guard case .pressAgain = tip else { return }
        let turn = tips
        work { [weak self, environment] in
            await environment.wait(.seconds(4))
            guard let self, turn == tips, case .notice = state.strip else { return }
            dropTip(); render()
        }
    }
    /// 关掉提示，留着的录音随之释放。底下还压着没发成的那段时让它回来。
    private func dropTip() { clearTip(); bringBack() }
    private func clearTip() {
        guard case .notice = state.strip else { return }
        state.strip = .none
        recording?.release(); recording = nil
        occupant = nil
    }
    private func bringBack() {
        guard owner.isActive, session == nil, state.strip == .none, let unsent else { return }
        tips += 1
        recording = unsent.recording
        self.unsent = nil
        state.strip = .notice(unsent.tip, hasButton: true)
    }
    private func act() {
        guard case .notice(let tip, hasButton: true) = state.strip else { return }
        if let place = tip.place {
            revealer?.reveal(place)
            // 去允许、去添加服务时录音还留着，回来就能发。
            if let recording { show(.unanswered, keeping: recording) } else { dropTip(); render() }
            return
        }
        let user = occupant, kept = recording
        recording = nil   // 交给下一次，不随提示释放
        dropTip()
        render()
        if case .busy = tip { if let user { microphone.reveal(user) } } else { restart(Again(from: Unsent(tip: tip, recording: kept))) }
    }
    /// 经交接重新发起自己的动作：菜单、停止、账本因此与平常一样。
    private func restart(_ intent: Again) {
        guard let handoff else { return }   // 没有交接就没有这些按钮
        again = intent
        work { [weak self] in
            do throws(ActionError) { _ = try await handoff.perform(Self.start, at: .resultPanel, input: .empty, version: nil, target: nil) } catch {}
            // 来意没人领走：还没进 `perform` 就被拒绝，没有别处会交代。留着它会被下一次听写误领。
            guard let self, let left = again, left.id == intent.id else { return }
            again = nil
            guard owner.isActive else { left.from?.recording?.release(); return }
            // 点的那条提示连同录音放回去；正有一次听写在进行时，等它收场再回来。
            if let from = left.from, from.recording != nil || session == nil && state.strip == .none { unsent = from }
            if left.drops, state.review != nil { mishap = .redoFailed }
            bringBack()
            render()
        }
    }

    // MARK: 校对

    /// 面板开着时才听这些。
    private func watch() {
        watches = [handoff?.changes.observe { [weak self] in self?.render() }].compactMap(\.self)
        if insertion != nil {
            watches.append(environment.frontChanges { [weak self] in self?.recheck() })
            if let permissions { watches.append(permissions.changes.observe { [weak self] in self?.recheck() }) }
        }
    }
    /// 按钮与警告条由这几样得出。
    private func fill() {
        let isOpen = ticket != nil && lock == nil && block == nil
        state.review?.target = isOpen ? ticket?.appName ?? "" : nil
        var note = mishap ?? lock ?? block.map(Note.blocked)
        if revealer == nil { note?.hasAllow = false }
        state.review?.note = note
        state.review?.hasCopyFailed = mishap == .copyFailed
        state.review?.canTranslate = handoff?.actions(at: .resultPanel, for: .text, target: nil).contains { $0.id == "translate.text" } ?? false
        state.review?.canRedo = handoff != nil && session == nil
    }
    private func closeReview() {
        guard state.review != nil else { return }
        state.review = nil
        watches = []
        if let ticket { insertion?.discard(ticket) }
        ticket = nil; lock = nil; block = nil; mishap = nil
        checks += 1
    }

    /// 目标可能变了，再看一次。不轮询。
    private func recheck() {
        guard let ticket, let insertion, lock == nil, state.review?.isBusy == false else { return }
        checks += 1
        let turn = checks
        work { [weak self] in
            let block = await insertion.check(ticket)
            guard let self, turn == checks, state.review?.isBusy == false else { return }
            self.block = block
            render()
        }
    }

    /// 主按钮与回车。
    private func deliver(copies: Bool = false) {
        guard let review = state.review, review.canDeliver, delivery == nil else { return }
        let text = Wording.oneLine(review.text), inserts = !copies && !review.hasCopyFailed && review.target != nil
        mishap = nil
        checks += 1
        state.review?.isBusy = true
        render()
        delivery = work { [weak self] in
            guard let self else { return }
            let isDone = if inserts, let ticket, let insertion { await insert(text, into: ticket, insertion) } else { await copy(text) }
            delivery = nil
            state.review?.isBusy = false; state.review?.isHidden = false
            if isDone { closeReview() }
            render()
            if !isDone { recheck() }
        }
    }
    /// 只写文字框里现在的字。回车还按着时面板不关：键盘一回到别的应用，连发的回车就落在那里。
    private func copy(_ text: String) async -> Bool {
        do throws(ActionError) { try await clipboard.write(.text(text)) } catch { mishap = .copyFailed; return false }
        _ = await surface?.keyReleased()
        return true
    }
    /// 只写一次。除了「复核没过、没有写」，别的结果都当作可能已写进去，不再试。
    private func insert(_ text: String, into ticket: InsertionTicket, _ insertion: any TextInsertion) async -> Bool {
        // 每次等完都要看：面板可能已经被放弃，那就不写，也不给下一次听写留下原因。
        var isOpen: Bool { self.ticket == ticket && owner.isActive }
        let found = await insertion.check(ticket)
        guard isOpen else { return false }
        block = found
        if found != nil { return false }
        // 等键抬起再让开，连发的回车才不会落进目标。没等到抬起就不写：键盘已经给了别处，目标也重新看一次。
        let isReleased = await surface?.keyReleased() ?? true
        if !isReleased, isOpen { let found = await insertion.check(ticket); if isOpen { block = found } }
        guard isOpen, isReleased else { return false }
        state.review?.isHidden = true
        render()
        do throws(ActionError) {
            if try await insertion.insert(text, into: ticket) == .inserted { return true }
            if isOpen { lock = .unverified(ticket.appName) }
        } catch .stale {
            let found = await insertion.check(ticket) ?? .changed
            if isOpen { block = found }
        } catch { if isOpen { lock = .unverified(ticket.appName) } }
        return false
    }
    private func translate() {
        guard let review = state.review, review.canTranslate, review.canDeliver, let handoff else { return }
        mishap = nil
        render()
        work { [weak self] in
            do throws(ActionError) { _ = try await handoff.perform("translate.text", at: .resultPanel, input: .text(Wording.oneLine(review.text)), version: nil, target: nil) } catch {
                guard let self, state.review != nil else { return }
                switch error {
                case .cancelled, .failed(.told, _): return
                case .failed(_, let text): mishap = Note(text: text)
                default: mishap = .translateFailed
                }
                render()
            }
        }
    }

    // MARK: 收尾

    @discardableResult private func work(_ body: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let id = UUID(), task = Task { [weak self] in await body(); self?.jobs[id] = nil }
        jobs[id] = task
        return task
    }
    public func shutdown() async throws(ActionError) {
        isAgain = nil
        if let session { session.cancel(); for await _ in session.ended {} }
        let left = jobs.values
        left.forEach { $0.cancel() }
        for job in left { await job.value }
        again?.from?.recording?.release(); again = nil
        unsent = nil
        clearTip()
        closeReview()
        state = PanelState()
        surface?.show(state)
        surface = nil
    }
}
