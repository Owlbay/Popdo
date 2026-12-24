import Contracts
import ExternalRequests
import NaturalLanguage
import Providers
import TranslateCommon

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
                case .needsTest, nil: .issue("要先测试")   // 没测过、换过套餐或密钥的都不能直接拿来用（SVC-04）
                case .blocked(let reason): .issue(reason)
                }
            }
            return RouteInfo(id: TranslationRoute(engine: owner.component, service: entry.id.rawValue), title: entry.service.name, symbol: entry.symbol, isExternal: true, state: state)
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
        let id = ObjectIdentifier(run), hold = owner.ledger.hold(label: "翻译", for: owner)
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
    private var isOver = false, answer: CheckedContinuation<Void, Never>?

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
        if request.from == request.to { throw .sameLanguage(request.to) }   // 同语言照样计费，不发
        var detected = request.from == nil ? Self.detect(request.segments.joined(separator: "\n")) : nil
        // 混排时整段认出的只是占多数的那种。还有别的语言就得照发，这时说原文是目标语言反而误导，当不知道。
        let isSame = detected == request.to && request.segments.allSatisfy { Self.isWritten($0, in: request.to) }
        if detected == request.to, !isSame { detected = nil }
        if let detected { send(.detected(detected)) }
        if isSame { throw .sameLanguage(request.to) }
        while !isOver {
            send(.waiting(.confirm))
            await withCheckedContinuation { answer = $0 }
            if isOver { break }
            // 等着的时候服务可能改过。每次都按现在的配置重新预检、重新确认，确认与发送用的是同一份。
            let (id, vendor) = try service()
            let call = ExternalCall(VendorAdapter(vendor: vendor, request: request, detected: detected), input: (), service: id)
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
            send(.working(.sending))
            // 恰好一次。没成就到此为止，重试由用户重新开始、重新确认（SVC-05）。
            let reply: Result<TranslationOutput, TranslationFailure>
            do throws(ExternalError) { reply = try await external.send(call, approval: approval) } catch {
                if error == .cancelled { continue }   // 不肯给密钥也是取消，这时还没发出去
                // 公共错误里只剩状态码，超长这类要对着原文才说得清，再问一次适配器。
                if case .server(let status) = error, case .failure(let own) = vendor.parse(status: status, body: Data(), request: request) { throw own }
                throw TranslationFailure(error)
            }
            var output = try reply.get()
            output.from = output.from ?? detected   // 厂商不分简繁时用本机认出的
            return output
        }
        throw .cancelled
    }

    /// 只用来显示和判断是不是已经是目标语言，不发出去，所以没把握就当不知道。
    private static func detect(_ text: String) -> LanguageID? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.9 else { return nil }
        return Languages.normalized(best.key.rawValue)
    }
    /// 拿不准就不算，多弹一次确认框好过不让发。一行里夹着的中文、俄文会被拉丁字母盖过去，所以去掉拉丁字母再认一次。
    private static func isWritten(_ segment: String, in language: LanguageID) -> Bool {
        [segment, segment.replacing(#/\p{Latin}+/#, with: " ")].allSatisfy { !$0.contains(where: \.isLetter) || detect($0) == language }
    }
}
