import CommandRouting
import Contracts
import ExternalRequests
import Foundation
import MicrophoneAccess
import Providers
import SpeechCommon
@testable import SpeechDictation
@testable import SpeechExternal
import Testing
import ToolkitTestSupport

@MainActor final class FakeCapture: AudioCapture {
    private(set) var samples: (@Sendable ([Int16]) -> Void)?
    func start(device: String?, samples: @escaping @Sendable ([Int16]) -> Void, lost: @escaping @Sendable () -> Void) async throws(CaptureFailure) { self.samples = samples }
    func stop() async { samples = nil }
}
/// 系统识别替身：只记下收到多少样本，给一句固定的话。
@MainActor final class FakeEngine: SpeechEngine {
    final class Work: SpeechTask { func append(_ samples: [Int16]) {}; func finish() {}; func cancel() {} }
    let languages = ["zh-CN"]
    var begun = 0
    func support(_ language: String) -> SpeechSupport { .ready }
    func begin(_ language: String, update: @escaping @MainActor (SpeechUpdate) -> Void) throws(ActionError) -> any SpeechTask { begun += 1; update(.final("系统听到的")); return Work() }
}
@MainActor final class FakeSurface: PanelSurface {
    var send: (PanelCommand) -> Void = { _ in }
    func show(_ state: PanelState) {}
    func bringForward() {}
    func keyReleased() async -> Bool { true }
}
/// 结果面板的交接：发起听写自己的动作走正式的交接，别的记下收到什么。
@MainActor final class FakeHandoff: ActionHandoff {
    unowned let router: CommandRouter
    var changes: ChangeSignal { router.changes }
    var sent: [Content] = [], real: (any ActionHandoff)?
    init(_ router: CommandRouter) { self.router = router }
    func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor] { [ActionDescriptor(id: "translate.text", title: "翻译", accepts: [.text], entries: [.resultPanel])] }
    func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?, target: ScreenTarget?) async throws(ActionError) -> Content {
        if action == DictationComponent.start { return try await real!.perform(action, at: entry, input: input, version: version, target: target) }
        sent.append(input)
        return .empty
    }
}

/// 真的听写、外接转写、服务配置与发送边界接在一起；麦克风、网络、确认框、钥匙串、系统识别是替身。
@MainActor final class Desk {
    static let key = "sk-测试", said = FakeTransport.Script(text: #"{"text":" 周四下午三点交付\n"}"#)
    let bench = Bench(plugin: "speech", DictationComponent.self), transport = FakeTransport(), reviewer = FakeReviewer()
    let providers: ProviderCenter, handoff: FakeHandoff, engine = FakeEngine()
    private(set) var captures: [FakeCapture] = []
    private(set) var whisper: ServiceID = "", cloud: ServiceID = ""
    /// 添加服务时测试用掉的请求与确认，后面只数业务的。
    private var tested = 0

    init() async throws {
        handoff = FakeHandoff(bench.router)
        providers = bench.addProviders(.whisperTranscription, .modelTranscription, transport: transport, reviewer: reviewer)
        bench.addMicrophone(); bench.addHostServices()
        let handoff = handoff, capabilities = bench.capabilities, providers = providers
        bench.capabilities.register(.handoff) { [router = bench.router] in handoff.real = router.handoff(for: $0); return handoff }
        bench.capabilities.register(.clipTranscription) { [unowned capabilities] in
            ExternalTranscription(context: capabilities.context(for: $0, manifest: ExternalTranscription.manifest), providers: providers)
        }
        transport.script = Desk.said
        whisper = try await add(.whisper) { $0.values[.address] = "http://127.0.0.1:8080" }
        cloud = try await add(.model) { $0.values = [.name: "云端转写", .address: "https://asr.example.invalid", .model: "transcribe-1"]; $0.secret = Secret(Desk.key) }
        try providers.setPreferred(cloud, for: .transcribe)
        tested = transport.requests.count
        try bench.runtime.enable([DictationComponent.manifest.id])
        let make = bench.runtime.activate   // 只是建组件实例，不涉及窗口
        let (instance, _) = try make(DictationComponent.manifest.id)
        (instance as! DictationComponent).environment = DictationEnvironment(
            capture: { [self] in let made = FakeCapture(); captures.append(made); return made }, engine: engine, ticks: { AsyncStream { _ in } },
            wait: { try? await Task.sleep(for: $0) }, preferredLanguages: { ["zh-Hans-CN"] }, frontChanges: { _ in Subscription() }, surface: { FakeSurface() })
    }
    func add(_ kind: ProviderKind, isTested: Bool = true, _ fill: (inout ProviderDraft) -> Void) async throws -> ServiceID {
        var draft = ProviderDraft(kind, for: .transcribe)
        fill(&draft)
        if isTested { draft.test = await providers.test(draft) }
        return try await providers.save(draft)
    }
    /// 与设置页一样改掉一项再存。
    func edit(_ id: ServiceID, _ change: (inout ProviderDraft) -> Void) async throws {
        var draft = try #require(providers.draft(of: id))
        change(&draft)
        try await providers.save(draft)
    }

    var requests: [URLRequest] { Array(transport.requests.dropFirst(tested)) }
    var asked: [RequestSummary] { Array(reviewer.asked.dropFirst(tested)) }
    var component: DictationComponent? { bench.instance(DictationComponent.self) }
    var state: PanelState { component?.state ?? PanelState() }
    var tip: Tip? { if case .notice(let tip, _) = state.strip { tip } else { nil } }
    var isIdle: Bool { bench.router.sessions.isEmpty }
    var held: [String] { bench.ledger.entries().map(\.label).sorted() }
    func send(_ command: PanelCommand) { component?.receive(command) }
    var transcription: any ClipTranscription {
        get throws { try bench.capabilities.context(for: bench.ledger.host, manifest: DictationComponent.manifest).service(.clipTranscription) }
    }

    /// 开始收音，说上一秒。
    @discardableResult func listen(_ level: Int16 = 8000) async throws -> Task<Result<Content, ActionError>, Never> {
        let count = captures.count, task = try bench.router.start(Invocation(action: DictationComponent.start, source: .menu))
        try #require(await eventually { self.captures.count > count && self.captures.last?.samples != nil })
        captures.last?.samples?(Array(repeating: level, count: 16_000))
        try #require(await eventually { if case .listening = self.state.strip { true } else { false } })
        return task
    }
}
