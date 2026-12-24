import Contracts
import ExternalRequests
import NaturalLanguage
import Providers
import TranslateCommon

/// 每份用于翻译的模型配置是一条路线。请求都经公共出口：这里不联网、不重发、不换目的地。
@MainActor final class ModelEngine: TranslationEngine {
    private let owner: Owner, external: ExternalClient, providers: any ProviderDirectory
    /// 还没停下的，停用时要逐个等。
    private var runs: [ObjectIdentifier: ModelRun] = [:]
    init(owner: Owner, external: ExternalClient, providers: any ProviderDirectory) { self.owner = owner; self.external = external; self.providers = providers }

    var changes: ChangeSignal { providers.changes }
    var routes: [RouteInfo] {
        let choices = providers.choices(for: .translate)
        return providers.models.map { entry in
            let state: RouteInfo.State = if providers.isSystemOnly { .systemOnly } else {
                switch choices.first(where: { $0.id == entry.id })?.state {
                case .ready: .ready
                case .needsTest, nil: .issue("要先测试")   // 没测过、改过地址的都不能直接拿来用（SVC-04）
                case .blocked(let reason): .issue(reason)
                }
            }
            return RouteInfo(id: TranslationRoute(engine: owner.component, service: entry.id.rawValue), title: entry.service.name, symbol: entry.symbol, isExternal: true, state: state)
        }
    }
    /// 模型会哪些语言问不出来，列固定的表。
    func languages(for route: TranslationRoute) async -> (from: [LanguageOption], to: [LanguageOption]) {
        let all = Languages.sorted(Languages.all).map { LanguageOption(id: $0) }
        return (all, all)
    }
    func start(_ request: TranslationRequest, on stage: any TranslationStage) -> any TranslationRun {
        let run = ModelRun(request, external) { [weak self] () throws(TranslationFailure) in
            guard let self else { throw .engineClosed }
            return try usable(request.route)
        }
        let id = ObjectIdentifier(run), hold = owner.ledger.hold(label: "翻译", for: owner)
        runs[id] = run
        run.begin(on: stage) { [weak self] in
            hold.release()
            self?.runs[id] = nil
        }
        return run
    }
    /// 不用发就知道不行的，一个请求都不发。
    private func usable(_ route: TranslationRoute) throws(TranslationFailure) -> ProviderEntry {
        if providers.isSystemOnly { throw .systemOnly }
        guard let entry = providers.models.first(where: { $0.id.rawValue == route.service }), let info = routes.first(where: { $0.id == route }) else { throw .engineClosed }
        if entry.connection == .invalidKey { throw .badKey }
        guard info.state == .ready else { throw .needsSetup }
        return entry
    }
    /// 可重入：上一次没等到的仍在 `runs` 里。
    func stop() async {
        let all = Array(runs.values)
        for run in all { run.end(.failed(.engineClosed)) }
        for run in all { await run.task?.value }
    }
}
extension ProviderDirectory {
    /// 用于翻译的模型配置。
    var models: [ProviderEntry] { entries.filter { $0.service.purpose == .translate && $0.service.kind == ProviderKind.model.id } }
}

@MainActor private final class ModelRun: TranslationRun {
    typealias Service = @MainActor () throws(TranslationFailure) -> ProviderEntry
    let events: AsyncStream<TranslationEvent>
    private(set) var task: Task<Void, Never>?
    private let out: AsyncStream<TranslationEvent>.Continuation
    private let segments: [String], from: LanguageID?, to: LanguageID, external: ExternalClient, service: Service
    private var isOver = false, hasPartial = false, answer: CheckedContinuation<Void, Never>?

    init(_ request: TranslationRequest, _ external: ExternalClient, service: @escaping Service) {
        segments = request.segments; from = request.from.map(Languages.normalized); to = Languages.normalized(request.to)
        self.external = external; self.service = service
        (events, out) = AsyncStream.makeStream()
    }
    func begin(on stage: any TranslationStage, whenDone: @escaping @MainActor () -> Void) {
        task = Task {
            do throws(TranslationFailure) { end(.finished(try await translate(on: stage))) } catch { end(.failed(error)) }
            whenDone()
        }
    }
    func proceed() { answer?.resume(); answer = nil }
    func cancel() { end(.failed(.cancelled)) }
    /// 只有第一个终态算数。取消任务即收起确认框、断开请求。
    func end(_ event: TranslationEvent) {
        if isOver { return }
        send(event); out.finish()
        isOver = true
        task?.cancel()
        proceed()
    }
    private func send(_ event: TranslationEvent) { if !isOver { out.yield(event) } }

    private func translate(on stage: any TranslationStage) async throws(TranslationFailure) -> TranslationOutput {
        _ = try service()
        let text = segments.joined(separator: "\n"), from = from ?? Self.detect(text)
        if self.from == nil, let from { send(.detected(from)) }
        if from == to { throw .sameLanguage(to) }
        while !isOver {
            send(.waiting(.confirm))
            await withCheckedContinuation { answer = $0 }
            if isOver { break }
            // 等着的时候服务可能改过。每次都按现在的配置重新确认，确认与发送用的是同一份。
            let entry = try service()
            let call = ExternalCall(ChatCompletions(), input: .init(instruction: "译成\(Languages.name(to))，保留代码和数字，只输出译文", content: .text(text), streams: entry.streams), service: entry.id)
            let approval: Approval
            do throws(ExternalError) {
                let comeBack = stage.stepAside()
                defer { comeBack() }
                guard case .approved(let given) = try await external.confirm(call, on: stage.window) else { continue }
                approval = given
            } catch {
                if error == .cancelled || error == .stale { continue }   // 没点发送，或看着确认框时服务改了：什么都没发，回到待发送
                throw TranslationFailure(error)
            }
            do throws(TranslationFailure) { return try await send(call, approval, from) } catch {
                // 不肯给密钥也是取消，这时还没发出去。这次确认已经用掉，再发要重新确认。
                if error == .cancelled, !hasPartial { continue }
                throw error
            }
        }
        throw .cancelled
    }
    /// 恰好一次。没成就到此为止，重试由用户重新开始、重新确认（SVC-05）。
    private func send(_ call: ExternalCall<ChatCompletions>, _ approval: Approval, _ from: LanguageID?) async throws(TranslationFailure) -> TranslationOutput {
        send(.working(.sending))
        let reply: ChatReply
        do throws(ExternalError) {
            reply = try await external.send(call, approval: approval) { [weak self] reply in
                self?.hasPartial = true
                self?.send(.partial(reply.text))
            }
        } catch { throw TranslationFailure(error, hasPartial: hasPartial) }
        let parts = Segments.split(reply.text)
        if parts.isEmpty { throw .badReply }
        // 说到长度上限就停了的不是完整译文。
        if reply.isCut { send(.partial(reply.text)); throw .interrupted }
        return TranslationOutput(text: reply.text, segments: parts.count == segments.count ? parts : nil, from: from)
    }

    /// 只用来显示和判断是不是已经是目标语言，不发给模型，所以没把握就当不知道。
    static func detect(_ text: String) -> LanguageID? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.9 else { return nil }
        return Languages.normalized(best.key.rawValue)
    }
}

extension TranslationFailure {
    init(_ error: ExternalError, hasPartial: Bool = false) {
        self = switch error {
        case .systemOnly: .systemOnly
        case .disabled, .noService, .stale: .engineClosed   // 服务删了或改了，已收到的一并丢弃
        case .badAddress, .insecureAddress, .unsuitable, .malformed, .rejected: .needsSetup
        case .offline: .offline
        case .unreachable: .unreachable
        case .redirected: .redirected
        case .unauthorized: .badKey
        case .forbidden: .forbidden
        case .rateLimited: .rateLimited
        case .quotaExceeded: .quota(.balance)   // 模型服务按余额扣，402 是余额不足
        case .server(let status): .server(status)
        case .noReply(let mayCharge): hasPartial ? .interrupted : .timeout(billed: mayCharge)
        case .badResponse: .badReply
        case .cancelled: .cancelled   // 不能说成「服务可能已处理过」：多半是没拿到密钥，根本没发
        }
    }
}
