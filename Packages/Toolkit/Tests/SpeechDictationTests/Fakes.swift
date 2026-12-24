import CommandRouting
import Contracts
import Hotkeys
import MicrophoneAccess
import SpeechCommon
@testable import SpeechDictation
import Synchronization
import Testing
import ToolkitTestSupport

/// 收音替身：由测试喂样本、报断开。
@MainActor final class FakeCapture: AudioCapture {
    var starts = 0, stops = 0, device: String?
    var failure: CaptureFailure?
    /// 设了就停在「正在打开设备」。
    var opening: Gate?
    /// 停下的那一刻看一眼别处。
    var onStop: () -> Void = {}
    private var samples: (@Sendable ([Int16]) -> Void)?, lost: (@Sendable () -> Void)?
    var isRunning: Bool { samples != nil }
    func start(device: String?, samples: @escaping @Sendable ([Int16]) -> Void, lost: @escaping @Sendable () -> Void) async throws(CaptureFailure) {
        starts += 1; self.device = device
        if let failure { throw failure }
        if let opening { await opening.wait() }
        self.samples = samples; self.lost = lost
    }
    func stop() async { if samples != nil { stops += 1; onStop() }; samples = nil; lost = nil }
    func feed(_ level: Int16 = 8000, count: Int = 1600) { samples?(Array(repeating: level, count: count)) }
    func lose() { lost?() }
}

/// 识别替身：由测试给草稿、最终结果、错误，或一直不回。
@MainActor final class FakeEngine: SpeechEngine {
    final class Work: SpeechTask {
        let taken = Mutex(0), log = Mutex<[String]>([])
        func append(_ samples: [Int16]) { taken.withLock { $0 += samples.count } }
        func finish() { log.withLock { $0.append("finish") } }
        func cancel() { log.withLock { $0.append("cancel") } }
    }
    var languages = ["en-US", "ja-JP", "zh-CN", "zh-TW"]
    var supports: [String: SpeechSupport] = ["en-US": .ready, "zh-CN": .ready]
    var asked: [String] = [], begun: [String] = [], works: [Work] = []
    private(set) var updates: [@MainActor (SpeechUpdate) -> Void] = []
    func support(_ language: String) -> SpeechSupport { asked.append(language); return supports[language] ?? .unsupported }
    func begin(_ language: String, update: @escaping @MainActor (SpeechUpdate) -> Void) throws(ActionError) -> any SpeechTask {
        begun.append(language); updates.append(update)
        let work = Work(); works.append(work)
        return work
    }
    func send(_ update: SpeechUpdate) { updates.last?(update) }
}

@MainActor final class FakeSurface: PanelSurface {
    var send: (PanelCommand) -> Void = { _ in }
    var states: [PanelState] = [], reveals = 0
    var state: PanelState { states.last ?? PanelState() }
    func show(_ state: PanelState) { states.append(state) }
    func bringForward() { reveals += 1 }
    /// 设了就是「回车还按着」；打开即抬起。`isReleased` 为假表示键盘给了别处。
    var pressing: Gate?, isReleased = true
    func keyReleased() async -> Bool {
        let pressing = pressing
        await withTaskCancellationHandler { await pressing?.wait() } onCancel: { Task { @MainActor in pressing?.open() } }
        return isReleased && !Task.isCancelled
    }
}

@MainActor final class FakeInsertion: TextInsertion {
    var app: String? = "文本编辑", block: InsertionBlock?, outcome: Result<InsertionOutcome, ActionError> = .success(.inserted)
    var captured: [InsertionTicket] = [], inserted: [String] = [], discarded: [InsertionTicket] = [], checks = 0
    var writing: Gate?, checking: Gate?
    var live: Int { captured.count - discarded.count }
    func capture() async -> InsertionTicket { let ticket = InsertionTicket(appName: app); captured.append(ticket); return ticket }
    func check(_ ticket: InsertionTicket) async -> InsertionBlock? { checks += 1; await checking?.wait(); return block }
    func insert(_ text: String, into ticket: InsertionTicket) async throws(ActionError) -> InsertionOutcome {
        inserted.append(text)
        if let writing { await writing.wait() }
        return try outcome.get()
    }
    func discard(_ ticket: InsertionTicket) { discarded.append(ticket) }
}

@MainActor final class FakeTranscription: ClipTranscription {
    let changes = ChangeSignal()
    var services = [TranscriptionService(id: "local", title: "whisper.cpp", detail: "127.0.0.1:8080"), TranscriptionService(id: "cloud", title: "云端转写", detail: "asr.example.invalid")]
    var choice = RecognitionChoice.service("local") { didSet { changes.send() } }
    var clips: [AudioClip] = [], languages: [String] = [], cancels = 0
    /// 设了就停在「等确认」；`sent` 之后算已发出。
    var confirming: Gate?, sending: Gate?
    var outcomes: [Result<TranscriptionOutcome, ActionError>] = [.success(.text("周四下午三点交付"))]
    func transcribe(_ clip: AudioClip, language: String, onSend: @escaping @MainActor () -> Void) async throws(ActionError) -> TranscriptionOutcome {
        clips.append(clip); languages.append(language)
        do {
            try await withTaskCancellationHandler { await confirming?.wait() } onCancel: { Task { @MainActor in self.confirming?.open() } }
        }
        if Task.isCancelled { cancels += 1; throw .cancelled }
        onSend()
        await withTaskCancellationHandler { await sending?.wait() } onCancel: { Task { @MainActor in self.sending?.open() } }
        if Task.isCancelled { cancels += 1; throw .cancelled }
        return try (outcomes.count > 1 ? outcomes.removeFirst() : outcomes[0]).get()
    }
}

/// 记得写了什么字。
@MainActor final class TextClipboard: Clipboard {
    var texts: [String] = [], error: ActionError?
    func write(_ content: Content) async throws(ActionError) {
        if let error { throw error }
        if case .text(let text) = content { texts.append(text) }
    }
    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content { throw .notAccepted }
}

/// 结果面板的交接：发起自己的动作走正式的交接，「翻译」由测试决定有没有、成不成。
@MainActor final class FakeHandoff: ActionHandoff {
    var changes: ChangeSignal { router.changes }
    unowned let router: CommandRouter
    /// 正式的那一份。
    var real: (any ActionHandoff)?
    /// 设了就停在「对方已经收场、还没告诉发起方」。
    var returning: Gate?
    var offers: [ActionDescriptor] = [], sent: [Content] = [], error: ActionError?, restarts = 0, refuses = false
    init(_ router: CommandRouter) { self.router = router }
    func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor] { entry == .resultPanel && kind == .text ? offers : [] }
    func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?, target: ScreenTarget?) async throws(ActionError) -> Content {
        guard entry == .resultPanel else { throw .notAccepted }
        if refuses { await returning?.wait(); throw .notAccepted }
        if action == DictationComponent.start {
            restarts += 1
            let gate = returning, result: Result<Content, ActionError>
            do throws(ActionError) { result = .success(try await real!.perform(action, at: entry, input: input, version: version, target: target)) } catch { result = .failure(error) }
            await gate?.wait()
            return try result.get()
        }
        sent.append(input)
        if let error { throw error }
        return .empty
    }
}

/// 端到端的一套：真实的路由、运行时、快捷键中心与麦克风协调，其余是替身。
@MainActor final class Desk {
    let bench = Bench(plugin: "speech", DictationComponent.self), microphone: MicrophoneCenter
    let clipboard = TextClipboard(), engine = FakeEngine(), surface = FakeSurface(), handoff: FakeHandoff
    let insertion: FakeInsertion?, transcription: FakeTranscription?
    let registrar = FakeRegistrar()
    var hotkeys: HotkeyCenter?
    var captures: [FakeCapture] = [], prepare: (FakeCapture) -> Void = { _ in }
    var capture: FakeCapture { captures.last! }
    /// 等第一块样本、等最终结果的 5 秒与 4 秒的自收都停在这里，每次一道新的。
    var patience = Gate()
    var waits: [Duration] = []
    private var ticks: AsyncStream<Void>.Continuation?
    private(set) var fronts = 0
    private var front: () -> Void = {}
    static let key = KeyCombo(46, [.control, .command])

    init(insertion: FakeInsertion? = nil, transcription: FakeTranscription? = nil, hold: Bool = true, without missing: Set<CapabilityID> = []) async throws {
        self.insertion = insertion; self.transcription = transcription
        microphone = bench.addMicrophone { [MicrophoneDevice(id: "usb", name: "USB 麦克风")] }
        handoff = FakeHandoff(bench.router)
        bench.addHostServices(without: missing)
        let clipboard = clipboard, handoff = handoff
        bench.capabilities.register(.clipboard) { _ in clipboard }
        bench.capabilities.register(.handoff) { [router = bench.router] in handoff.real = router.handoff(for: $0); return handoff }
        if let insertion { bench.capabilities.register(.textInsertion) { _ in insertion } }
        if let transcription { bench.capabilities.register(.clipTranscription) { _ in transcription } }
        bench.fakes.shortcuts.combos[DictationComponent.start] = Self.key
        hotkeys = bench.startHotkeys(registrar, bindings: [DictationComponent.start: HotkeyBinding(Self.key, hold: hold)])
        try bench.runtime.enable([DictationComponent.manifest.id])
        arm()
    }
    /// 重新开启后是新实例，要再装一次。
    func arm() {
        let make = bench.runtime.activate   // 只是建组件实例，不涉及窗口
        let (instance, _) = try! make(DictationComponent.manifest.id)
        (instance as! DictationComponent).environment = DictationEnvironment(
            capture: { [self] in let made = FakeCapture(); prepare(made); captures.append(made); return made }, engine: engine,
            ticks: { [self] in let (stream, out) = AsyncStream<Void>.makeStream(); ticks = out; return stream },
            wait: { [self] in
                let gate = Gate()
                patience = gate
                waits.append($0)
                await withTaskCancellationHandler { await gate.wait() } onCancel: { Task { @MainActor in gate.open() } }
            },
            preferredLanguages: { ["zh-Hans-CN", "en-US"] },
            frontChanges: { [self] in fronts += 1; front = $0; return Subscription { self.fronts -= 1 } },
            surface: { [surface] in surface })
    }
    var component: DictationComponent? { bench.instance(DictationComponent.self) }
    var state: PanelState { component?.state ?? PanelState() }
    var review: PanelState.Review? { state.review }
    var listening: PanelState.Listening? { if case .listening(let state) = state.strip { state } else { nil } }
    var tip: Tip? { if case .notice(let tip, _) = state.strip { tip } else { nil } }
    var isTranscribing: Bool { if case .transcribing = state.strip { true } else { false } }
    var isIdle: Bool { bench.router.sessions.isEmpty }
    var held: [String] { bench.ledger.entries(of: DictationComponent.manifest.id).map(\.label).sorted() }
    func tick(_ count: Int = 1) { for _ in 0..<count { ticks?.yield() } }
    func changeFront() { front() }
    func send(_ command: PanelCommand) { component?.receive(command) }
    func set(_ settings: DictationSettings) throws { try bench.fakes.vault.preferences(DictationComponent.manifest.id, version: 1).save(settings) }

    /// 从菜单开始，到「正在听」为止。
    @discardableResult func listen() async throws -> Task<Result<Content, ActionError>, Never> {
        let count = captures.count, task = try bench.router.start(Invocation(action: DictationComponent.start, source: .menu))
        try #require(await eventually { self.captures.count > count && self.capture.isRunning })
        capture.feed()
        try #require(await eventually { self.listening != nil })
        return task
    }
    /// 说一段并得到文字。
    func dictate(_ text: String) async throws {
        try await listen()
        send(.stop)
        try #require(await eventually { self.isTranscribing })
        engine.send(.final(text))
        try #require(await eventually { self.isIdle && self.review?.text.contains(text) == true })
    }
}
