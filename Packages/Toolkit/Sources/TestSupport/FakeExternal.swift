import AppKit
import Contracts
import ExternalRequests
import Foundation
import Synchronization

/// 服务目录替身。改任何一项都当场通知，与正式的约定相同。
@MainActor public final class FakeServices: ServiceDirectory {
    public let changes = ChangeSignal()
    public var isSystemOnly = false { didSet { notify() } }
    public var all: [ServiceID: ServiceConfiguration] = [:] { didSet { notify() } }
    /// 模拟漏发通知。
    public var isSilent = false
    private func notify() { if !isSilent { changes.send() } }
    /// 按引用编号存。
    public var secrets: [String: String] = [:]
    public private(set) var secretReads = 0
    /// 记着的「不再询问」。这里只管存，配置变了也不清：对不对得上归发送边界判定。
    public var consents: [ServiceID: ReviewConsent] = [:] { didSet { notify() } }
    /// 设了就停在「正在读钥匙串」。
    public var keychain: Gate?
    public init(_ services: ServiceConfiguration...) { for service in services { all[service.id] = service } }
    public func configuration(of id: ServiceID) -> ServiceConfiguration? { all[id] }
    public func reviewConsent(of id: ServiceID) -> ReviewConsent? { consents[id] }
    public func setReviewConsent(_ consent: ReviewConsent?, of id: ServiceID) { consents[id] = consent }
    public func secret(for credential: CredentialReference) async throws(ExternalError) -> Secret {
        secretReads += 1
        if let keychain { await keychain.wait() }
        guard let value = secrets[credential.id] else { throw .unauthorized }
        return Secret(value)
    }
}

/// 网络替身：记下每个最终请求，照剧本回应，绝不联网。
public final class FakeTransport: ExternalTransport {
    public struct Script: Sendable {
        public var status: Int
        public var chunks: [Data]
        /// 发完 `chunks` 后以它断开。
        public var error: URLError?
        /// 不回应响应头，直接失败。
        public var failsBeforeReply: Bool
        /// 发完 `chunks` 后停住，由测试用 `push`、`end` 继续。不响应取消，模拟迟到的数据。
        public var staysOpen: Bool
        public init(status: Int = 200, _ chunks: [Data] = [], error: URLError? = nil, failsBeforeReply: Bool = false, staysOpen: Bool = false) {
            self.status = status; self.chunks = chunks; self.error = error; self.failsBeforeReply = failsBeforeReply; self.staysOpen = staysOpen
        }
        public init(status: Int = 200, text: String) { self.init(status: status, [Data(text.utf8)]) }
    }
    private let state = Mutex<(requests: [URLRequest], script: Script, open: [AsyncThrowingStream<Data, any Error>.Continuation], closed: Int)>(([], Script(), [], 0))
    public init() {}
    public var requests: [URLRequest] { state.withLock { $0.requests } }
    /// 被断开过几次。每个得到回应的请求最后都应当断开。
    public var closed: Int { state.withLock { $0.closed } }
    public var script: Script {
        get { state.withLock { $0.script } }
        set { state.withLock { $0.script = newValue } }
    }
    public func push(_ text: String) { state.withLock { $0.open }.forEach { $0.yield(Data(text.utf8)) } }
    public func end(_ error: URLError? = nil) { state.withLock { $0.open }.forEach { $0.finish(throwing: error) } }

    public func send(_ request: URLRequest) async throws -> ExternalReply {
        let (body, feed) = AsyncThrowingStream<Data, any Error>.makeStream()
        let script = state.withLock { $0.requests.append(request); return $0.script }
        if script.failsBeforeReply { throw script.error ?? URLError(.unknown) }
        script.chunks.forEach { feed.yield($0) }
        if script.staysOpen { state.withLock { $0.open.append(feed) } } else { feed.finish(throwing: script.error) }
        return ExternalReply(status: script.status, body: body) { [weak self] in self?.state.withLock { $0.closed += 1 } }
    }
}
extension URLRequest {
    /// 请求里确实带着这段文字，不论写在 JSON、表单、其他正文还是网址参数里。每个适配器都要用它核对框里的内容与各项参数。
    public func carries(_ text: String) -> Bool {
        func strings(_ json: Any) -> [String] {
            switch json {
            case let text as String: [text]
            case let list as [Any]: list.flatMap(strings)
            case let object as [String: Any]: object.values.flatMap(strings)
            default: []
            }
        }
        func values(_ query: String?) -> [String] {
            var parts = URLComponents()
            parts.percentEncodedQuery = query
            return parts.queryItems?.compactMap(\.value) ?? []
        }
        let body = httpBody ?? Data(), plain = String(decoding: body, as: UTF8.self)
        let sent = if value(forHTTPHeaderField: "Content-Type")?.hasPrefix("application/x-www-form-urlencoded") == true { values(plain) }
                   else if let json = try? JSONSerialization.jsonObject(with: body, options: .fragmentsAllowed) { strings(json) }
                   else { [plain] }
        return (sent + values(url?.query(percentEncoded: true))).contains { $0.contains(text) }
    }
}

/// 确认框替身：照 `choice` 回答，并记下给用户看过什么。
@MainActor public final class FakeReviewer: RequestReviewer {
    public var choice = ReviewChoice.confirm
    /// 设了就停在「框开着」；与正式实现一样，Task 取消时收起并返回 `.cancel`。
    public var open: Gate?
    public private(set) var asked: [RequestSummary] = [], dismissed = 0
    public init() {}
    public func ask(_ summary: RequestSummary, on window: NSWindow?) async -> ReviewChoice {
        asked.append(summary)
        if let open {
            let (answered, answer) = AsyncStream<Void>.makeStream()
            Task { await open.wait(); answer.yield() }
            for await _ in answered { break }
            if Task.isCancelled { dismissed += 1; return .cancel }
        }
        return choice
    }
}
