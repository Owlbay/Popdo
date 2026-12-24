import Contracts
import ExternalRequests
import Foundation
import Providers
import Synchronization
import ToolkitTestSupport

/// 真的服务配置接真的发送边界，网络、确认框、偏好与钥匙串是替身。
@MainActor final class Desk {
    static let key = "sk-机密"
    let preferences: MemoryPreferences, secrets: MemorySecrets, transport = FakeTransport(), reviewer = FakeReviewer(), ledger = Ledger()
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private(set) lazy var providers = ProviderCenter(preferences: preferences, secrets: secrets, now: { [weak self] in self?.clock ?? .distantPast })
    private(set) lazy var center = ExternalCenter(directory: providers.source, transport: transport, reviewer: reviewer, log: { _ in }, now: { Date(timeIntervalSince1970: 1_800_000_000) })
    private(set) lazy var client = center.client(for: ledger.host)
    init(_ supports: ProviderSupport..., preferences: MemoryPreferences = MemoryPreferences(), secrets: MemorySecrets = MemorySecrets()) {
        self.preferences = preferences; self.secrets = secrets
        providers.connect(center, as: ledger.host)
        (supports.isEmpty ? [.chatTranslation, .chatVision] : supports).forEach(providers.add)
        transport.script = Desk.translated
    }
    /// 换一个进程：同一份偏好与钥匙串，别的都是新的。
    func relaunched() -> Desk { Desk(preferences: MemoryPreferences(preferences.data), secrets: secrets) }

    static let translated = FakeTransport.Script(text: "data: {\"choices\":[{\"delta\":{\"content\":\"你好\"}}]}\n\ndata: [DONE]\n\n")
    static func answer(_ text: String) -> FakeTransport.Script { .init(text: #"{"choices":[{"message":{"content":"\#(text)"},"finish_reason":"stop"}]}"#) }

    func draft(_ purpose: ServicePurpose = .translate, address: String = "https://api.example.invalid/v1", key: String? = Desk.key, model: String = "demo-vision-7b") -> ProviderDraft {
        var draft = ProviderDraft(.model, for: purpose)
        draft.values = [.name: "模型", .address: address, .model: model]
        draft.secret = key.map { Secret($0) }
        return draft
    }
    /// 添加并测试通过。
    func verified(_ purpose: ServicePurpose = .translate) async throws -> ServiceID {
        var draft = draft(purpose)
        transport.script = purpose == .ocr ? Desk.answer("TAP 2468") : Desk.translated
        draft.test = await providers.test(draft)
        return try await providers.save(draft)
    }
    func entry(_ id: ServiceID) throws -> ProviderEntry { providers.entries.first { $0.id == id }! }
    func call(_ id: ServiceID, _ text: String = "Permission denied", model: String? = nil) -> ExternalCall<ChatCompletions> {
        ExternalCall(ChatCompletions(), input: .init(instruction: "译", content: .text(text), streams: true), service: id, model: model)
    }
    func approve(_ call: ExternalCall<ChatCompletions>) async throws -> Approval {
        guard case .approved(let approval) = try await client.confirm(call) else { throw ExternalError.cancelled }
        return approval
    }
    var sent: Int { transport.requests.count }
    /// 落盘的偏好里有没有这段字。
    func isSaved(_ text: String) -> Bool { String(decoding: preferences.data ?? Data(), as: UTF8.self).contains(text) }
}
@MainActor func failure(_ body: () async throws -> Any) async -> ExternalError? {
    do { _ = try await body(); return nil } catch { return error as? ExternalError }
}
extension ProviderTest {
    var error: ExternalError? { if case .failure(let error) = result { error } else { nil } }
    var state: CapabilityState? { try? result.get() }
}
