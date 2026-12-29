import AppKit
import Contracts
import Foundation
import Synchronization
import Words

extension Capability where Service == ExternalClient {
    /// 外接请求。组件在动作的 `requires` 或清单的 `optional` 里声明才领得到。
    public static var external: Self { Self("external.requests") }
}

/// 外接请求的唯一出口（CTL-07）。全应用一个，确认、发送、取消与限制都在这里。
@MainActor public final class ExternalCenter {
    let directory: any ServiceDirectory, transport: any ExternalTransport, reviewer: any RequestReviewer
    private let log: (ExternalRecord) -> Void, now: () -> Date
    private var watching: Subscription?
    private var operations: [ObjectIdentifier: any Operating] = [:]
    private var approvals: [() -> Approval?] = []

    public init(directory: any ServiceDirectory, transport: any ExternalTransport, reviewer: any RequestReviewer,
                log: @escaping (ExternalRecord) -> Void = ExternalRecord.write, now: @escaping () -> Date = { Date() }) {
        self.directory = directory; self.transport = transport; self.reviewer = reviewer; self.log = log; self.now = now
        watching = directory.changes.observe { [weak self] in self?.recheck() }
    }
    public func client(for owner: Owner) -> ExternalClient { ExternalClient(center: self, owner: owner) }
    /// 正在进行的业务、测试与列表请求，供「只用系统自带？」写明要停几个。待确认的还没发，不算。
    public var runningCount: Int { operations.values.count { $0.isRequest } }

    /// 限制或配置一变就当场了结，不等下一段数据：之后再改回来，旧确认和旧请求也不会复活。
    private func recheck() {
        for approval in approvals.compactMap({ $0() }) where reason(against: approval.prepared, sent: false) != nil || !stands(approval) { approval.revoke() }
        approvals.removeAll { $0() == nil }
        for operation in operations.values {
            if let reason = reason(against: operation.prepared, sent: operation.isRequest) { operation.stop(reason) }
        }
    }
    private func reason(against prepared: Prepared?, sent: Bool) -> ExternalError? {
        guard let prepared else { return nil }
        if directory.isSystemOnly { return .systemOnly }
        guard let current = directory.configuration(of: prepared.stored.id) else { return .noService }
        return (sent ? current.isSame(as: prepared.stored) : current == prepared.stored) ? nil : .stale
    }
    /// 没问就放行的那次，用户收回「不再询问」之后不再算数。
    private func stands(_ approval: Approval) -> Bool {
        guard let consent = approval.consent, let id = approval.prepared?.stored.id else { return true }
        return directory.reviewConsent(of: id) == consent
    }
    /// 不只靠变化通知：每次要往前走一步都重新核对。
    private func check(_ prepared: Prepared, _ owner: Owner, sent: Bool) throws(ExternalError) {
        guard owner.isActive else { throw .disabled(owner.component) }
        if let reason = reason(against: prepared, sent: sent) { throw reason }
        if let version = prepared.version, !version.isCurrent { throw .stale }
    }

    // MARK: 校验

    private func prepare<A>(_ call: ExternalCall<A>, _ kind: ExternalRecord.Kind, _ owner: Owner) throws(ExternalError) -> Prepared {
        guard owner.isActive else { throw .disabled(owner.component) }
        if directory.isSystemOnly { throw .systemOnly }
        guard let stored = directory.configuration(of: call.service) else { throw .noService }
        if let credential = stored.credential, credential.origin != stored.endpoint.origin { throw .unauthorized }
        var service = stored
        if let model = call.model { service.model = model }
        let draft = try call.adapter.draft(call.input, for: service)
        // 凭据只能走 `authentication`；主机、长度与连接由系统按最终地址填。
        let reserved: Set = ["authorization", "proxy-authorization", "cookie", "host", "content-length", "content-type", "connection", "transfer-encoding"]
        guard draft.headers.allSatisfy({ !reserved.contains($0.key.lowercased()) && Self.isPlain($0.key) && Self.isPlain($0.value) }) else { throw .malformed }
        // 列表没有确认框，因此不许带出任何内容（SVC-03）。
        if kind == .list {
            guard draft.method == .get, draft.body == .none, draft.query.isEmpty, draft.headers.isEmpty else { throw .malformed }
        } else if !draft.isReviewable { throw .malformed }
        let prepared = Prepared(kind: kind, stored: stored, service: service, draft: draft,
                                url: try service.endpoint.url(path: draft.path, query: draft.query), version: call.version)
        try check(prepared, owner, sent: false)
        return prepared
    }
    private static func isPlain(_ text: String) -> Bool { !text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F } }

    // MARK: 确认

    fileprivate func confirm<A>(_ call: ExternalCall<A>, on window: NSWindow?, mayAsk: Bool, _ owner: Owner) async throws(ExternalError) -> ReviewOutcome {
        let kind: ExternalRecord.Kind = call.kind == .test ? .test : .business
        let prepared = try prepare(call, kind, owner), id = prepared.stored.id
        var offered = prepared.canSkipReview ? ReviewConsent(prepared.stored, key: call.reviewKey) : nil
        if let consent = offered, let given = directory.reviewConsent(of: id) {
            if given == consent {
                if prepared.isShort { return .approved(approve(prepared, owner, unasked: consent)) }
                offered = nil   // 已经记着，只是这次太长
            } else { directory.setReviewConsent(nil, of: id) }   // 配置或指令变过。清掉，改回原样也不复活
        }
        guard mayAsk else { return .withheld }
        let summary = RequestSummary(prepared.draft, service: prepared.service, isTest: kind == .test, alternative: call.alternative, canRemember: offered != nil)
        let operation = Operation<ReviewChoice>(prepared, isRequest: false)
        let choice = try await run(operation, owner) { [reviewer] _ in await reviewer.ask(summary, on: window) }
        switch choice {
        case .cancel: throw .cancelled
        case .alternative: return .alternative
        case .confirm, .confirmAndRemember:
            try check(prepared, owner, sent: false)
            if choice == .confirmAndRemember, let offered { directory.setReviewConsent(offered, of: id) }
            return .approved(approve(prepared, owner))
        }
    }
    private func approve(_ prepared: Prepared, _ owner: Owner, unasked consent: ReviewConsent? = nil) -> Approval {
        let approval = Approval(prepared, owner, consent)
        approvals.removeAll { $0() == nil }
        approvals.append { [weak approval] in approval }
        return approval
    }

    // MARK: 发送

    fileprivate func send<A>(_ call: ExternalCall<A>, _ approval: Approval, _ owner: Owner,
                             partial: @escaping @MainActor (A.Reader.Output) -> Void) async throws(ExternalError) -> A.Reader.Output {
        // 先作废再核对：对不上的那次也算用掉，不能换回原内容再试。
        let stands = stands(approval), approved = approval.take()
        let prepared = try prepare(call, call.kind == .test ? .test : .business, owner)
        guard stands, approval.owner === owner, approved == prepared else { throw .stale }
        return try await transmit(prepared, call.adapter, owner, isUnasked: approval.consent != nil, partial: partial)
    }
    fileprivate func list<A>(_ call: ExternalCall<A>, _ owner: Owner) async throws(ExternalError) -> A.Reader.Output {
        try await transmit(try prepare(call, .list, owner), call.adapter, owner) { _ in }
    }

    private func transmit<A: ExternalAdapter>(_ prepared: Prepared, _ adapter: A, _ owner: Owner, isUnasked: Bool = false,
                                              partial: @escaping @MainActor (A.Reader.Output) -> Void) async throws(ExternalError) -> A.Reader.Output {
        let operation = Operation<A.Reader.Output>(prepared, isRequest: true)
        let start = ContinuousClock.now, size = Mutex(0), mayCharge = prepared.draft.fee.mayCharge
        var isSent = false, sentBytes = 0
        let outcome: Result<A.Reader.Output, ExternalError>
        do throws(ExternalError) {
            outcome = .success(try await run(operation, owner) { [transport, directory] operation throws(ExternalError) in
                var secret: Secret?
                if let credential = prepared.service.credential { secret = try await directory.secret(for: credential) }
                let request = try Self.assemble(prepared, try adapter.authentication(for: prepared.draft, service: prepared.service, secret: secret, at: self.now()))
                // 等钥匙串期间什么都可能变。从这里到发出之间没有别的等待。
                guard operation.isLive else { throw .cancelled }
                try self.check(prepared, owner, sent: false)
                isSent = true; sentBytes = request.httpBody?.count ?? 0
                do {
                    return try await Self.receive(request, adapter, transport, mayCharge: mayCharge) { count in size.withLock { $0 += count } } deliver: { value in
                        guard operation.isLive else { throw ExternalError.cancelled }
                        try self.check(prepared, owner, sent: true)
                        partial(value)
                    }
                } catch {
                    let error = ExternalError(error, mayCharge: mayCharge)
                    // 已经发出、又没有人取消，系统却报「取消」：是连接断了，对方可能已经处理过，不能说成没发出。
                    throw error == .cancelled && operation.isLive ? .noReply(mayCharge: mayCharge) : error
                }
            })
            // 完整结果同样不能写回已经作废的来源。
            try check(prepared, owner, sent: true)
        } catch { return try finish(.failure(error)) }
        return try finish(outcome)

        func finish(_ outcome: Result<A.Reader.Output, ExternalError>) throws(ExternalError) -> A.Reader.Output {
            let code = if case .failure(let error) = outcome { error.code } else { "ok" }
            log(ExternalRecord(kind: prepared.kind, component: owner.component, isUnasked: isUnasked, isSent: isSent, outcome: code,
                               milliseconds: Int((ContinuousClock.now - start) / .milliseconds(1)), sentBytes: sentBytes, receivedBytes: size.withLock { $0 }))
            return try outcome.get()
        }
    }

    /// 登记在案期间，限制与配置的变化能随时了结它；账本上也记一笔，停用后还没放手就看得见。
    private func run<Value>(_ operation: Operation<Value>, _ owner: Owner,
                            _ work: @escaping @MainActor (Operation<Value>) async throws(ExternalError) -> Value) async throws(ExternalError) -> Value {
        let id = ObjectIdentifier(operation), hold = owner.ledger.hold(label: operation.isRequest ? tr("外接请求") : tr("外接请求确认"), for: owner)
        operations[id] = operation
        defer { operations[id] = nil; hold.release() }
        return try await operation.run(work).get()
    }

    // MARK: 组装与接收

    nonisolated private static let responseLimit = 16 << 20, failureLimit = 64 << 10

    private static func assemble(_ prepared: Prepared, _ authentication: Authentication) throws(ExternalError) -> URLRequest {
        let draft = prepared.draft
        var request = URLRequest(url: prepared.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: draft.timeout / .seconds(1))
        request.httpMethod = draft.method.rawValue
        request.httpShouldHandleCookies = false
        // 不指明的话，系统会带上应用名、系统版本和用户的语言列表，确认框里没说过要发这些。
        request.setValue("Popdo", forHTTPHeaderField: "User-Agent")
        request.setValue("*", forHTTPHeaderField: "Accept-Language")
        for (name, value) in draft.headers { request.setValue(value, forHTTPHeaderField: name) }
        switch draft.body {
        case .none: break
        case .data(let data, let type):
            guard isPlain(type) else { throw .malformed }
            request.httpBody = data
            request.setValue(type, forHTTPHeaderField: "Content-Type")
        case .form(let fields):
            request.httpBody = Data((fields + authentication.fields).map { encode($0.name) + "=" + encode($0.value) }.joined(separator: "&").utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        // 鉴权只准添加：改得动已确认的字段，就等于改了内容。
        if !authentication.fields.isEmpty {
            guard case .form(let fields) = draft.body, Set(fields.map(\.name)).isDisjoint(with: authentication.fields.map(\.name)) else { throw .malformed }
        }
        for (name, value) in authentication.headers {
            guard !["host", "cookie", "content-length", "connection", "transfer-encoding"].contains(name.lowercased()),
                  request.value(forHTTPHeaderField: name) == nil, isPlain(name), isPlain(value) else { throw .malformed }
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }
    private static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
    }

    @concurrent nonisolated private static func receive<A: ExternalAdapter>(
        _ request: URLRequest, _ adapter: A, _ transport: any ExternalTransport, mayCharge: Bool, count: @Sendable (Int) -> Void,
        deliver: @MainActor @Sendable (A.Reader.Output) throws -> Void
    ) async throws -> A.Reader.Output {
        let reply = try await transport.send(request)
        defer { reply.close() }
        if 300..<400 ~= reply.status { throw ExternalError.redirected }
        guard 200..<300 ~= reply.status else {
            var body = Data()
            // 状态码已经说明了结果，正文读不全也不影响归类。
            do { for try await chunk in reply.body { count(chunk.count); body += chunk; if body.count >= failureLimit { break } } } catch {}
            try Task.checkCancellation()
            throw adapter.failure(status: reply.status, body: body.prefix(failureLimit))
        }
        var reader = adapter.reader(), total = 0
        do {
            for try await chunk in reply.body {
                total += chunk.count
                count(chunk.count)
                guard total <= responseLimit else { throw ExternalError.badResponse }
                if let value = try reader.receive(chunk) { try await deliver(value) }
            }
        } catch is URLError { throw ExternalError.noReply(mayCharge: mayCharge) }   // 对方已经开始回话，断在这里不论什么原因都不是「没连上」
        try Task.checkCancellation()   // 取消时流是正常结束的，不能当成收完
        return try reader.finish()
    }
}

/// 某组件这次启用拿到的门面。
@MainActor public final class ExternalClient {
    private let center: ExternalCenter, owner: Owner
    fileprivate init(center: ExternalCenter, owner: Owner) { self.center = center; self.owner = owner }

    /// 校验后弹出确认框，等用户决定。用户取消抛 `.cancelled`；等待期间切到「只用系统自带」或服务变了，框会自己收起并抛出原因。
    /// 用户对这个服务勾过「不再询问」、这次又符合条件时，不弹框直接放行；符不符合由出口判定。
    /// 选区开着时先 `stepAside()`。
    /// - Parameter mayAsk: 为假时绝不弹框：不能直接放行就返回 `.withheld`。
    public func confirm<A>(_ call: ExternalCall<A>, on window: NSWindow? = nil, mayAsk: Bool = true) async throws(ExternalError) -> ReviewOutcome {
        try await center.confirm(call, on: window, mayAsk: mayAsk, owner)
    }
    /// 用一次确认发一次。无论成败这次确认都已用掉，重试要重新 `confirm`。
    /// - Parameter partial: 流式服务给出的「到此为止」的结果，主线程、按先后。函数返回或抛出之后不会再来；抛出时已收到的要标「未完成」。
    public func send<A>(_ call: ExternalCall<A>, approval: Approval,
                        partial: @escaping @MainActor (A.Reader.Output) -> Void = { _ in }) async throws(ExternalError) -> A.Reader.Output {
        try await center.send(call, approval, owner, partial: partial)
    }
    /// 获取模型列表（SVC-03）。只在用户点了才调用；没有确认框，所以只能是不带任何内容的 GET，鉴权除外。
    public func list<A>(_ call: ExternalCall<A>) async throws(ExternalError) -> A.Reader.Output { try await center.list(call, owner) }
}

public enum ReviewOutcome: Sendable {
    case approved(Approval)
    /// 用户选了确认框左下角的另一条路，没有发送。
    case alternative
    /// 要问用户，但这次不许问。没有弹框，也没有发送。
    case withheld
}

/// 用户的一次确认。只能由出口产生：确认框里点了发送，或用户早先勾过「不再询问」。只能用一次，只对当时看到的那份请求有效。
@MainActor public final class Approval {
    fileprivate let owner: Owner
    fileprivate private(set) var prepared: Prepared?
    /// 没问就放行时，凭的是哪一次「不再询问」。
    fileprivate let consent: ReviewConsent?
    /// 用过、或服务与限制变过，都不再有效。
    public var isValid: Bool { prepared != nil && owner.isActive && prepared?.version?.isCurrent != false }
    fileprivate init(_ prepared: Prepared, _ owner: Owner, _ consent: ReviewConsent?) { self.prepared = prepared; self.owner = owner; self.consent = consent }
    fileprivate func take() -> Prepared? { defer { prepared = nil }; return prepared }
    fileprivate func revoke() { prepared = nil }
}

/// 一次请求的全部决定因素。确认时与发送时各生成一份，逐项相等才放行。
private struct Prepared: Equatable {
    var kind: ExternalRecord.Kind
    /// 目录里的原样，与换了模型的 `service`。
    var stored: ServiceConfiguration, service: ServiceConfiguration
    var draft: RequestDraft
    var url: URL
    var version: ContentVersion?

    /// 可以记住「不再询问」的：翻译用途的文字，发往配置里的那个模型。图片、录音、测试和临时换的模型每次都问。
    var canSkipReview: Bool {
        guard kind == .business, stored.purpose == .translate, service == stored, case .text = draft.content else { return false }
        return true
    }
    /// 超过就算记住了也问一次，免得误贴一大段。
    var isShort: Bool { if case .text(let text) = draft.content { text.count <= 5000 } else { false } }
}

@MainActor private protocol Operating: AnyObject {
    var prepared: Prepared { get }
    var isRequest: Bool { get }
    func stop(_ reason: ExternalError)
}
/// 一件进行中的事。完成、取消、限制切换谁先到算谁的，只有一个终态；不响应取消的一方也拖不住它。
@MainActor private final class Operation<Value: Sendable>: Operating {
    let prepared: Prepared, isRequest: Bool
    private var outcome: Result<Value, ExternalError>?
    private var waiting: CheckedContinuation<Void, Never>?
    private var task: Task<Void, Never>?
    /// 取消可能来自别的线程，回到主线程之前就要拦住已经排队的片段。
    private let isCancelled = Mutex(false)
    init(_ prepared: Prepared, isRequest: Bool) { self.prepared = prepared; self.isRequest = isRequest }

    var isLive: Bool { outcome == nil && !isCancelled.withLock { $0 } }
    func stop(_ reason: ExternalError) { finish(.failure(reason)) }
    private func finish(_ result: Result<Value, ExternalError>) {
        guard outcome == nil else { return }
        outcome = isCancelled.withLock { $0 } ? .failure(.cancelled) : result
        task?.cancel()
        waiting?.resume()
        waiting = nil
    }
    func run(_ work: @escaping @MainActor (Operation) async throws(ExternalError) -> Value) async -> Result<Value, ExternalError> {
        await withTaskCancellationHandler {
            guard !Task.isCancelled else { return .failure(.cancelled) }
            task = Task {
                do throws(ExternalError) { finish(.success(try await work(self))) } catch { finish(.failure(error)) }
            }
            if outcome == nil { await withCheckedContinuation { waiting = $0 } }
            return isCancelled.withLock { $0 } ? .failure(.cancelled) : outcome!
        } onCancel: {
            isCancelled.withLock { $0 = true }
            Task { @MainActor in stop(.cancelled) }
        }
    }
}
