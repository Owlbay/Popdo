import AppKit
import Contracts
import ExternalRequests
import Foundation
import Providers
import Synchronization
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslateModel
@testable import TranslatePanel
import TranslateTestSupport

/// 路由、运行时、引擎目录、服务配置、发送边界与面板状态都是真的；网络、确认框、偏好、钥匙串是替身。
/// 没有装系统翻译，另有一个外接引擎在场，用来证明没有动它。
@MainActor final class ModelDesk {
    static let key = "sk-secret", text = "Login failed: incorrect password\nPermission denied (publickey)"
    static let instruction = "译成简体中文，保留代码和数字，只输出译文"
    let kit = TranslateBench(engines: [TranslateModelComponent.self, FakeRemoteEngine.self])
    let transport = FakeTransport(), reviewer = FakeReviewer(), secrets = MemorySecrets(), keychain: AskingKeychain, stage = AsideStage(), providers: ProviderCenter, center: ExternalCenter
    /// 添加并测试通过的一份；`empty` 时没有。
    private(set) var id: ServiceID = "none"
    private var setUp = (requests: 0, asked: 0)
    private var owner: Owner?, models: [PanelModel] = []

    init(address: String = "http://127.0.0.1:11434", key: String? = nil, streams: Bool = true, empty: Bool = false) async throws {
        // 不用 `addProviders`：它只收内存钥匙串，演不出用户在系统询问里点取消。
        keychain = AskingKeychain(secrets)
        let providers = ProviderCenter(preferences: MemoryPreferences(), secrets: keychain)
        let center = ExternalCenter(directory: providers.source, transport: transport, reviewer: reviewer, log: { _ in })
        providers.connect(center, as: kit.bench.ledger.host)
        [ProviderSupport.chatTranslation, .chatVision].forEach(providers.add)
        kit.bench.capabilities.register(.external) { center.client(for: $0) }
        kit.bench.capabilities.register(.providers) { _ in providers }
        self.providers = providers; self.center = center
        try kit.bench.runtime.enable(["translate.model"])
        if empty { return }
        id = try await add("本机模型", address, key: key, streams: streams)
        begin()
    }
    var bench: Bench { kit.bench }
    /// 准备工作里的测试不算在内。
    func begin() { setUp = (transport.requests.count, reviewer.asked.count) }
    var sent: [URLRequest] { Array(transport.requests.dropFirst(setUp.requests)) }
    var asked: [RequestSummary] { Array(reviewer.asked.dropFirst(setUp.asked)) }

    func add(_ name: String, _ address: String, key: String? = nil, purpose: ServicePurpose = .translate, streams: Bool = true, isTested: Bool = true) async throws -> ServiceID {
        var draft = ProviderDraft(.model, for: purpose)
        draft.values = [.name: name, .address: address, .model: "demo-text-3b"]
        draft.secret = key.map { Secret($0) }
        if isTested { await verify(&draft, streams: streams) }
        return try await providers.save(draft)
    }
    private func verify(_ draft: inout ProviderDraft, streams: Bool = true) async {
        transport.script = streams ? .init(text: Self.piece("你好") + Self.done) : .init(text: Self.whole("你好"))
        draft.test = await providers.test(draft)
    }
    /// 改掉已存的那份。
    func edit(isTested: Bool = false, _ change: (inout ProviderDraft) -> Void) async throws {
        var draft = try #require(providers.draft(of: id))
        change(&draft)
        if isTested { await verify(&draft) }
        try await providers.save(draft)
    }

    var route: TranslationRoute { TranslationRoute(engine: "translate.model", service: id.rawValue) }
    var routes: [RouteInfo] { kit.directory.routes.filter { $0.id.engine == "translate.model" } }
    func start(_ text: String = ModelDesk.text, from: LanguageID? = nil, to: LanguageID = "zh-Hans") throws -> RunLog {
        RunLog(try kit.directory.engine(for: route).start(TranslationRequest(segments: Segments.split(text), from: from, to: to, route: route), on: stage))
    }
    /// 停在待发送，然后点「发送…」并确认，请求已经发出。
    func sending(_ text: String = ModelDesk.text) async throws -> RunLog {
        let log = try start(text)
        #expect(await eventually { log.events.last == .waiting(.confirm) })
        log.run.proceed()
        #expect(await eventually { self.sent.count == 1 })
        return log
    }
    /// 以这份模型为首选，带着原文打开面板。
    func open(_ text: String = ModelDesk.text) async throws -> PanelModel {
        kit.preference.preferred = .service(id.rawValue)
        let owner = owner ?? Owner(component: "translate.panel", ledger: bench.ledger)
        self.owner = owner
        let model = PanelModel(.text(text), target: "zh-Hans", tools: .init(owner: owner, directory: kit.directory, preference: kit.preference, clipboard: kit.clipboard, handoff: kit.handoff,
                                                                           reveal: bench.fakes.reveal.service(for: owner)))
        model.stage = stage
        models.append(model)
        model.begin()
        #expect(await eventually { model.phase == .waiting(.confirm) })
        return model
    }
    /// 面板里已经收到一段字，连接还开着。
    func streaming(_ part: String = "登录失败") async throws -> PanelModel {
        let model = try await open()
        transport.script = .init(staysOpen: true)
        model.press(.send)
        #expect(await eventually { self.sent.count == 1 })
        transport.push(Self.piece(part))
        #expect(await eventually { model.phase == .running(.receiving, partial: part) })
        return model
    }
    /// 让主线程上排着的任务都走一遍，用来确认「什么也没发生」。
    func settle() async { for _ in 0..<100 { await Task.yield() } }

    // MARK: 回复

    nonisolated static func json(_ text: String) -> String { String(decoding: try! JSONEncoder().encode(text), as: UTF8.self) }
    static func piece(_ text: String) -> String { #"data: {"choices":[{"delta":{"content":\#(json(text))}}]}"# + "\n\n" }
    static let done = "data: [DONE]\n\n"
    nonisolated static func whole(_ text: String, reason: String = "stop") -> String { #"{"choices":[{"message":{"content":\#(json(text))},"finish_reason":"\#(reason)"}]}"# }
    static func output(_ text: String, _ segments: [String]?, from: LanguageID? = "en") -> TranslationEvent { .finished(TranslationOutput(text: text, segments: segments, from: from)) }
}

/// 系统询问要不要给出密钥时，用户可以点取消。
final class AskingKeychain: SecretStore {
    private let secrets: MemorySecrets, state = Mutex((isRefused: false, refusals: 0))
    init(_ secrets: MemorySecrets) { self.secrets = secrets }
    var isRefused: Bool { get { state.withLock { $0.isRefused } } set { state.withLock { $0.isRefused = newValue } } }
    var refusals: Int { state.withLock { $0.refusals } }
    func read(_ id: String) async throws(ExternalError) -> Secret {
        if state.withLock({ if $0.isRefused { $0.refusals += 1 }; return $0.isRefused }) { throw .cancelled }
        return try await secrets.read(id)
    }
    func write(_ secret: Secret, _ id: String) async -> Bool { await secrets.write(secret, id) }
    func delete(_ id: String) async -> Bool { await secrets.delete(id) }
    func ids() async -> [String]? { await secrets.ids() }
}

/// 记下引擎弹窗前让开过几次。
@MainActor final class AsideStage: TranslationStage {
    private(set) var asides = 0, returns = 0
    var window: NSWindow? { nil }
    func mount(_ view: NSView) -> @MainActor () -> Void { {} }
    func stepAside() -> @MainActor () -> Void { asides += 1; return { self.returns += 1 } }
}
