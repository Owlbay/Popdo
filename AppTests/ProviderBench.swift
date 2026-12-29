import AppKit
import CapabilityAccess
import Contracts
import ExternalRequests
@testable import Popdo
import Providers
import SwiftUI
import Synchronization

/// 真的服务配置接真的发送边界，网络、确认框、偏好与钥匙串都是替身。包里的 `Bench` 进不了应用测试，这里照它另配一份小的。
@MainActor final class ProviderBench {
    static let key = "sk-机密"
    let preferences: Store, secrets: Drawer, wire = Wire(), reviewer = Reviewer(), ledger = Ledger()
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private(set) lazy var providers = ProviderCenter(preferences: preferences, secrets: secrets, now: { [weak self] in self?.clock ?? .distantPast })
    private(set) lazy var center = ExternalCenter(directory: providers.source, transport: wire, reviewer: reviewer, log: { [weak self] in self?.records.append($0) })
    private var records: [ExternalRecord] = []
    /// 弹过的提示：标题、正文、按钮。`answer` 是用户按的第几个，从 0 数。
    private(set) var asked: [(title: String, text: String, buttons: [String])] = []
    var answer: (NSAlert) -> Int = { _ in 0 }
    private(set) lazy var model = ProviderSettingsModel(directory: providers, ask: { [unowned self] alert, _ in
        if Task.isCancelled { return .cancel }   // 真的 `Prompt` 也是这样，不会弹出来
        asked.append((alert.messageText, alert.informativeText, alert.buttons.map(\.title)))
        let index = answer(alert), tag = alert.buttons[index].tag
        return NSApplication.ModalResponse(rawValue: tag)
    }, window: { nil })

    /// - Parameter old: 接着用它存下的配置与密钥，等于换个版本重新打开。
    init(_ supports: [ProviderSupport] = ProviderBench.all, reopening old: ProviderBench? = nil) {
        preferences = old?.preferences ?? Store(); secrets = old?.secrets ?? Drawer()
        providers.connect(center, as: ledger.host)
        supports.forEach(providers.add)
        model.start()
    }
    /// 画板上的五种类型。
    static let all: [ProviderSupport] = [plain(.deepL, .translate), plain(.youdao, .translate), .chatVision, .chatTranslation, plain(.model, .transcribe), plain(.paddleOCR, .ocr), plain(.whisper, .transcribe)]
    static func plain(_ kind: ProviderKind, _ purpose: ServicePurpose) -> ProviderSupport { ProviderSupport(kind, for: purpose, adapter: Sample()) {} }

    var sent: Int { wire.requests.count }
    var logged: String { records.map { "\($0)" }.joined() }

    @discardableResult func add(_ kind: ProviderKind, _ purpose: ServicePurpose, _ values: [ProviderField.ID: String] = [:], key: String? = ProviderBench.key, tested: Bool = false) async throws -> ServiceID {
        var draft = ProviderDraft(kind, for: purpose)
        draft.values.merge(values) { $1 }
        draft.secret = key.map { Secret($0) }
        if tested { draft.test = await providers.test(draft, on: nil) }
        return try await providers.save(draft)
    }
    /// 走一遍确认框，勾着「不再询问」点发送。
    func remember(_ id: ServiceID, through center: ExternalCenter? = nil) async throws {
        let choice = reviewer.choice
        defer { reviewer.choice = choice }
        reviewer.choice = .confirmAndRemember
        _ = try await (center ?? self.center).client(for: ledger.host).confirm(ExternalCall(Sample(), input: (), service: id))
    }
    func entry(_ id: ServiceID) -> ProviderEntry { providers.entries.first { $0.id == id }! }
    /// 打开添加表单，填好地址、密钥与模型。
    func form(_ kind: ProviderKind = .model, _ values: [ProviderField.ID: String] = [.name: "视觉模型", .address: "https://vision.example.invalid/v1", .secret: ProviderBench.key, .model: "demo-vision-7b"]) -> ProviderFormModel {
        model.add(); model.sheet?.kind = kind.id; model.proceed()
        let form = model.sheet!.form!
        for (field, text) in values { form.set(text, for: field) }
        return form
    }

    /// 测试样本：带上密钥，答什么都算通过。
    struct Sample: ExternalAdapter {
        func draft(_ input: Void, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft { RequestDraft(content: .text("Hello, world.")) }
        func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication { .bearer(secret) }
        func reader() -> WholeResponse<String> { WholeResponse { String(decoding: $0, as: UTF8.self) } }
    }
    /// 不联网，记下请求，照 `reply` 回应；`isHeld` 时一直不回，直到 `release`。
    final class Wire: ExternalTransport {
        struct Reply { var status = 200, text = "好", error: URLError?, isHeld = false }
        private let state = Mutex<(requests: [URLRequest], reply: Reply, held: [AsyncThrowingStream<Data, any Error>.Continuation])>(([], Reply(), []))
        var requests: [URLRequest] { state.withLock { $0.requests } }
        var reply: Reply { get { state.withLock { $0.reply } } set { state.withLock { $0.reply = newValue } } }
        func release(_ text: String) { state.withLock { let held = $0.held; $0.held = []; return held }.forEach { $0.yield(Data(text.utf8)); $0.finish() } }
        func send(_ request: URLRequest) async throws -> ExternalReply {
            let (body, feed) = AsyncThrowingStream<Data, any Error>.makeStream()
            let reply = state.withLock { $0.requests.append(request); if $0.reply.isHeld { $0.held.append(feed) }; return $0.reply }
            if let error = reply.error { throw error }
            if !reply.isHeld { feed.yield(Data(reply.text.utf8)); feed.finish() }
            return ExternalReply(status: reply.status, body: body) {}
        }
    }
    @MainActor final class Reviewer: RequestReviewer {
        var choice = ReviewChoice.confirm
        private(set) var asked: [RequestSummary] = []
        func ask(_ summary: RequestSummary, on window: NSWindow?) async -> ReviewChoice { asked.append(summary); return choice }
    }
    final class Drawer: SecretStore {
        private let state = Mutex<(items: [String: String], deletes: Bool, writes: Bool)>(([:], true, true))
        var items: [String: String] { state.withLock { $0.items } }
        var canDelete: Bool { get { state.withLock { $0.deletes } } set { state.withLock { $0.deletes = newValue } } }
        var canWrite: Bool { get { state.withLock { $0.writes } } set { state.withLock { $0.writes = newValue } } }
        func read(_ id: String) async throws(ExternalError) -> Secret {
            guard let value = items[id] else { throw .unauthorized }
            return Secret(value)
        }
        func write(_ secret: Secret, _ id: String) async -> Bool { state.withLock { if $0.writes { $0.items[id] = secret.value }; return $0.writes } }
        func delete(_ id: String) async -> Bool { state.withLock { if $0.deletes { $0.items[id] = nil }; return $0.deletes } }
        func ids() async -> [String]? { Array(items.keys) }
    }
    @MainActor final class Store: Preferences {
        private(set) var data: Data?
        func load<V: Decodable>(_ type: V.Type, migrate: (Int, Data) throws -> V) throws(ActionError) -> V? { data.flatMap { try? JSONDecoder().decode(type, from: $0) } }
        func save<V: Encodable>(_ value: V) throws(ActionError) { data = try? JSONEncoder().encode(value) }
    }
}
