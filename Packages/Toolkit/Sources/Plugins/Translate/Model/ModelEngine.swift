import Contracts
import ExternalRequests
import Providers
import TranslateCommon
import Words

/// 每份用于翻译的模型配置是一条路线。请求都经公共出口：这里不联网、不重发、不换目的地。
@MainActor final class ModelEngine: TranslationEngine {
    /// 发给模型的指令。
    static let template = "译成〈语言〉，保留代码和数字，只输出译文"   // 不译：发给模型
    private let owner: Owner, external: ExternalClient, providers: any ProviderDirectory, template: String
    /// 还没停下的，停用时要逐个等。
    private var runs: [ObjectIdentifier: ModelRun] = [:]
    init(owner: Owner, external: ExternalClient, providers: any ProviderDirectory, template: String = ModelEngine.template) {
        self.owner = owner; self.external = external; self.providers = providers; self.template = template
    }

    var changes: ChangeSignal { providers.changes }
    var routes: [RouteInfo] {
        let choices = providers.choices(for: .translate)
        return providers.models.map { entry in
            let state: RouteInfo.State = if providers.isSystemOnly { .systemOnly } else {
                switch choices.first(where: { $0.id == entry.id })?.state {
                case .ready: .ready
                case .needsTest, nil: .issue(tr("要先测试"))   // 没测过、改过地址的都不能直接拿来用（SVC-04）
                case .blocked(let reason): .issue(reason)
                }
            }
            return RouteInfo(id: TranslationRoute(engine: owner.component, service: entry.id.rawValue), title: entry.service.name, symbol: entry.symbol, isExternal: true, state: state, skipsConfirm: providers.skipsReview(of: entry.id, key: template))
        }
    }
    /// 模型会哪些语言问不出来，列固定的表。
    func languages(for route: TranslationRoute) async -> (from: [LanguageOption], to: [LanguageOption]) {
        let all = Languages.sorted(Languages.all).map { LanguageOption(id: $0) }
        return (all, all)
    }
    func start(_ request: TranslationRequest, on stage: any TranslationStage) -> any TranslationRun {
        let run = ModelRun(request, external, template) { [weak self] () throws(TranslationFailure) in
            guard let self else { throw .engineClosed }
            return try usable(request.route)
        }
        let id = ObjectIdentifier(run), hold = owner.ledger.hold(label: tr(key: .init("translate.task", defaultValue: "翻译", comment: "正在译的这件事，名词：停不下来时写在「仍占用：」后面")), for: owner)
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
    private let segments: [String], from: LanguageID?, to: LanguageID, external: ExternalClient, template: String, service: Service
    private var isOver = false, hasPartial = false, answer: CheckedContinuation<Bool, Never>?

    init(_ request: TranslationRequest, _ external: ExternalClient, _ template: String, service: @escaping Service) {
        segments = request.segments; from = request.from.map(Languages.normalized); to = Languages.normalized(request.to)
        self.external = external; self.template = template; self.service = service
        (events, out) = AsyncStream.makeStream()
    }
    func begin(on stage: any TranslationStage, whenDone: @escaping @MainActor () -> Void) {
        task = Task {
            do throws(TranslationFailure) { end(.finished(try await translate(on: stage))) } catch { end(.failed(error)) }
            whenDone()
        }
    }
    func proceed(mayAsk: Bool) { answer?.resume(returning: mayAsk); answer = nil }
    func proceed() { proceed(mayAsk: true) }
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
        let text = segments.joined(separator: "\n"), (detected, isSame) = from == nil ? Languages.recognize(segments, to: to) : (nil, from == to)
        if let detected { send(.detected(detected)) }
        if isSame { throw .sameLanguage(to) }
        while !isOver {
            send(.waiting(.confirm))
            let mayAsk = await withCheckedContinuation { answer = $0 }
            if isOver { break }
            // 等着的时候服务可能改过。每次都按现在的配置重新确认，确认与发送用的是同一份。
            let entry = try service()
            let instruction = template.replacing("〈语言〉", with: Languages.promptName(to))   // 不译：发给模型
            let call = ExternalCall(ChatCompletions(), input: .init(instruction: instruction, content: .text(text), streams: entry.streams), service: entry.id,
                                    reviewKey: template)   // 记模板而不是整句：换目标语言不算改了指令
            let approval: Approval
            do throws(ExternalError) {
                // 记住了确认的直接放行，选区不必让开；要问才让开、弹框。
                var outcome = try await external.confirm(call, mayAsk: false)
                if mayAsk, case .withheld = outcome {
                    let comeBack = stage.stepAside()
                    defer { comeBack() }
                    outcome = try await external.confirm(call, on: stage.window)
                }
                guard case .approved(let given) = outcome else { continue }
                approval = given
            } catch {
                if error == .cancelled || error == .stale { continue }   // 没点发送，或看着确认框时服务改了：什么都没发，回到待发送
                throw TranslationFailure(error)
            }
            do throws(TranslationFailure) { return try await send(call, approval, from ?? detected) } catch {
                // 不肯给密钥也是取消，这时还没发出去。这次确认已经用掉，再发要重新确认。
                if error == .cancelled { continue }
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
        case .quotaExceeded: .quota(.monthly)
        case .insufficientBalance: .quota(.balance)
        case .server(let status): .server(status)
        case .noReply(let mayCharge): hasPartial ? .interrupted : .timeout(billed: mayCharge)
        case .badResponse: .badReply
        case .cancelled: .cancelled   // 只会是没发出去，或自己取消的
        }
    }
}
