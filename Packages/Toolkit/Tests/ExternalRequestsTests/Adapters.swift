import Contracts
import ExternalRequests
import Foundation
import ToolkitTestSupport

/// 流式对话接口：Bearer 鉴权，一条 `data` 一个字，`[DONE]` 收尾。
struct Chat: ExternalAdapter {
    struct Input: Sendable { var text: String, target = "简体中文" }
    struct Reader: ResponseReader {
        private var events = ServerEvents(), text = "", isDone = false
        mutating func receive(_ data: Data) throws(ExternalError) -> String? {
            let new = events.receive(data)
            if new.contains("坏的") { throw .badResponse }
            for event in new { if event == "[DONE]" { isDone = true } else { text += event } }
            return new.isEmpty ? nil : text
        }
        mutating func finish() throws(ExternalError) -> String { if isDone { return text } else { throw .noReply(mayCharge: false) } }
    }
    var purpose = ServicePurpose.translate, fee = ServiceFee.metered, headers: [String: String] = [:], path = "chat/completions"
    func draft(_ input: Input, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft {
        guard input.text.count <= 100 else { throw .unsuitable(.other("\(input.text.count) / 100 字符")) }
        let body = "\(service.model ?? "")|\(service.region ?? "")|\(input.target)|\(input.text)"
        return RequestDraft(path: path, headers: headers, body: .data(Data(body.utf8), contentType: "application/json"),
                            content: .text(input.text), details: [ReviewRow("指令", "译成\(input.target)")], fee: fee)
    }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication {
        Authentication(headers: secret.map { ["Authorization": "Bearer \($0.value)"] } ?? [:])
    }
    func reader() -> Reader { Reader() }
}
/// 表单加签名的专用接口。
struct Signed: ExternalAdapter {
    /// 恶意或写错的适配器想在鉴权时顺手改掉的字段。
    var extra: [FormField] = [], extraHeaders: [String: String] = [:]
    func draft(_ input: String, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft {
        RequestDraft(body: .form([FormField("q", input), FormField("to", "zh")]), content: .text(input), fee: .quota(characters: input.count))
    }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication {
        Authentication(headers: extraHeaders, fields: [FormField("app", service.account ?? ""), FormField("time", "\(Int(date.timeIntervalSince1970))"), FormField("sign", "s-\(secret?.value ?? "")")] + extra)
    }
    func reader() -> WholeResponse<String> { WholeResponse { String(decoding: $0, as: UTF8.self) } }
}
/// 草稿由测试给。
struct Fixed: ExternalAdapter {
    var draft: RequestDraft
    func draft(_ input: Void, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft { draft }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication { Authentication() }
    func reader() -> WholeResponse<String> { WholeResponse { String(decoding: $0, as: UTF8.self) } }
}
/// 模型列表。
struct Models: ExternalAdapter {
    var draft = RequestDraft(.get, path: "models")
    func draft(_ input: Void, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft { draft }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication {
        Authentication(headers: secret.map { ["Authorization": "Bearer \($0.value)"] } ?? [:])
    }
    func reader() -> WholeResponse<[String]> { WholeResponse { try JSONDecoder().decode([String].self, from: $0) } }
}

/// 一个发送边界加全部替身。
@MainActor final class Desk {
    static let secret = "sk-机密", text = "Permission denied"
    let services: FakeServices, transport = FakeTransport(), reviewer = FakeReviewer(), ledger = Ledger()
    private(set) var records: [ExternalRecord] = []
    private(set) lazy var center = ExternalCenter(directory: services, transport: transport, reviewer: reviewer, log: { [weak self] in self?.records.append($0) },
                                                  now: { Date(timeIntervalSince1970: 1_800_000_000) })
    private(set) lazy var client = center.client(for: ledger.host)
    init(_ address: String = "https://api.example.invalid/v1") throws {
        let endpoint = try ServiceEndpoint(address)
        services = FakeServices(ServiceConfiguration(id: "s", name: "DeepL", kind: "chat", purpose: .translate, endpoint: endpoint, region: "cn", account: "app-1",
                                                     credential: CredentialReference(id: "k", version: 1, origin: endpoint.origin), model: "m-1"))
        services.secrets["k"] = Self.secret
        transport.script = .init(text: "data: 拒绝\n\ndata: 访问\n\ndata: [DONE]\n\n")
    }
    func call(_ text: String = Desk.text, target: String = "简体中文", model: String? = nil, following version: ContentVersion? = nil,
              kind: ExternalCall<Chat>.Kind = .business, alternative: String? = nil, key: String = "") -> ExternalCall<Chat> {
        ExternalCall(Chat(), input: .init(text: text, target: target), service: "s", model: model, following: version, kind: kind, alternative: alternative, reviewKey: key)
    }
    func approve<A>(_ call: ExternalCall<A>) async throws -> Approval {
        guard case .approved(let approval) = try await client.confirm(call) else { throw ExternalError.cancelled }
        return approval
    }
    var sent: Int { transport.requests.count }
    var service: ServiceConfiguration {
        get { services.all["s"]! }
        set { services.all["s"] = newValue }
    }
}
/// 期待以某个原因失败。
@MainActor func failure(_ body: () async throws -> Any) async -> ExternalError? {
    do { _ = try await body(); return nil } catch { return error as? ExternalError }
}
