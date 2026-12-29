import Contracts
import ExternalRequests
import Foundation
import Providers
import TranslateCommon
import Words

/// 每份装着适配器的翻译服务是一条路线。请求都经公共出口：这里不联网、不重发、不换目的地。
@MainActor final class APIEngine: TranslationEngine {
    private let owner: Owner, external: ExternalClient, providers: any ProviderDirectory, vendors: [any TranslationVendor]
    /// 还没停下的，停用时要逐个等。
    private var runs: [ObjectIdentifier: APIRun] = [:]
    init(owner: Owner, external: ExternalClient, providers: any ProviderDirectory, vendors: [any TranslationVendor]) {
        self.owner = owner; self.external = external; self.providers = providers; self.vendors = vendors
    }

    var changes: ChangeSignal { providers.changes }
    var routes: [RouteInfo] {
        let choices = providers.choices(for: .translate)
        return providers.entries(for: vendors).map { entry in
            let state: RouteInfo.State = if providers.isSystemOnly { .systemOnly } else {
                switch choices.first(where: { $0.id == entry.id })?.state {
                case .ready: .ready
                case .needsTest, nil: .issue(tr("要先测试"))   // 没测过、换过套餐或密钥的都不能直接拿来用（SVC-04）
                case .blocked(let reason): .issue(reason)
                }
            }
            return RouteInfo(id: TranslationRoute(engine: owner.component, service: entry.id.rawValue), title: entry.service.name, symbol: entry.symbol, isExternal: true, state: state,
                             credit: vendors.first { $0.kind == entry.service.kind.rawValue }?.credit, hasAppSecret: entry.service.kind.hasAppSecret, skipsConfirm: providers.skipsReview(of: entry.id))
        }
    }
    private func find(_ route: TranslationRoute) -> (entry: ProviderEntry, vendor: any TranslationVendor)? {
        guard let entry = providers.entries(for: vendors).first(where: { $0.id.rawValue == route.service }), let vendor = vendors.first(where: { $0.kind == entry.service.kind.rawValue }) else { return nil }
        return (entry, vendor)
    }
    func languages(for route: TranslationRoute) async -> (from: [LanguageOption], to: [LanguageOption]) {
        guard let lists = find(route)?.vendor.languages else { return ([], []) }
        func options(_ ids: [LanguageID]) -> [LanguageOption] { Languages.sorted(ids).map { LanguageOption(id: $0) } }
        return (options(lists.from), options(lists.to))
    }
    func start(_ request: TranslationRequest, on stage: any TranslationStage) -> any TranslationRun {
        var request = request
        request.from = request.from.map(Languages.normalized); request.to = Languages.normalized(request.to)
        let run = APIRun(request, external) { [weak self] () throws(TranslationFailure) in
            guard let self else { throw .engineClosed }
            return try usable(request)
        }
        let id = ObjectIdentifier(run), hold = owner.ledger.hold(label: tr(key: .init("translate.task", defaultValue: "翻译", comment: "正在译的这件事，名词：停不下来时写在「仍占用：」后面")), for: owner)
        runs[id] = run
        run.begin(on: stage) { [weak self] in
            hold.release()
            self?.runs[id] = nil
        }
        return run
    }
    /// 不用发就知道不行的，一个请求都不发，也不弹确认框（API-02）。
    private func usable(_ request: TranslationRequest) throws(TranslationFailure) -> APIRun.Service {
        if providers.isSystemOnly { throw .systemOnly }
        guard let (entry, vendor) = find(request.route), let info = routes.first(where: { $0.id == request.route }) else { throw .engineClosed }
        if entry.connection == .invalidKey { throw .badKey }
        guard info.state == .ready else { throw .needsSetup }
        if let failure = vendor.check(request, fields: VendorFields(entry.service)) { throw failure }
        return (entry.id, vendor)
    }
    /// 可重入：上一次没等到的仍在 `runs` 里。
    func stop() async {
        let all = Array(runs.values)
        for run in all { run.end(.failed(.engineClosed)) }
        for run in all { await run.task?.value }
    }
}
extension ProviderDirectory {
    /// 用于翻译、又有适配器的服务。
    func entries(for vendors: [any TranslationVendor]) -> [ProviderEntry] {
        entries.filter { entry in entry.service.purpose == .translate && vendors.contains { $0.kind == entry.service.kind.rawValue } }
    }
}

@MainActor private final class APIRun: TranslationRun {
    typealias Service = (id: ServiceID, vendor: any TranslationVendor)
    let events: AsyncStream<TranslationEvent>
    private(set) var task: Task<Void, Never>?
    private let out: AsyncStream<TranslationEvent>.Continuation
    private let request: TranslationRequest, external: ExternalClient, service: @MainActor () throws(TranslationFailure) -> Service
    private var isOver = false, answer: CheckedContinuation<Bool, Never>?

    init(_ request: TranslationRequest, _ external: ExternalClient, service: @escaping @MainActor () throws(TranslationFailure) -> Service) {
        self.request = request; self.external = external; self.service = service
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
        if request.from == request.to { throw .sameLanguage(request.to) }   // 同语言照样计费，不发
        let (detected, isSame) = request.from == nil ? Languages.recognize(request.segments, to: request.to) : (nil, false)
        if let detected { send(.detected(detected)) }
        if isSame { throw .sameLanguage(request.to) }
        while !isOver {
            send(.waiting(.confirm))
            let mayAsk = await withCheckedContinuation { answer = $0 }
            if isOver { break }
            // 等着的时候服务可能改过。每次都按现在的配置重新预检、重新确认，确认与发送用的是同一份。
            let (id, vendor) = try service()
            let adapter = VendorAdapter(vendor: vendor, request: request, detected: detected), call = ExternalCall(adapter, input: (), service: id)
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
            send(.working(.sending))
            // 恰好一次。没成就到此为止，重试由用户重新开始、重新确认（SVC-05）。
            let reply: Result<TranslationOutput, TranslationFailure>
            do throws(ExternalError) { reply = try await external.send(call, approval: approval) } catch {
                if error == .cancelled { continue }   // 不肯给密钥也是取消，这时还没发出去
                throw adapter.failure(for: error)
            }
            var output = try reply.get()
            output.from = output.from ?? detected   // 厂商不分简繁时用本机认出的
            return output
        }
        throw .cancelled
    }
}
