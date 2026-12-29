import AppKit
import Contracts
import CryptoKit
import ExternalRequests
import Words

/// 全应用一份。配置存偏好，密钥存钥匙串，偏好里只有引用。
@MainActor public final class ProviderCenter: ProviderDirectory {
    public let changes = ChangeSignal()
    private let preferences: any Preferences, secrets: any SecretStore, now: () -> Date
    private var state: Saved
    /// 正在测试或取列表的草稿。它们也要经过发送边界，所以各有一个临时编号。
    private var staged: [ServiceID: Staged] = [:]
    /// 已经写进钥匙串、配置还没存下的密钥编号。
    private var writing: Set<String> = []
    private var supports: [ProviderSupport] = []
    private var client: ExternalClient?, runningCount: () -> Int = { 0 }

    /// - Parameter preferences: 宿主自己的一项，如 "host.providers"。
    public init(preferences: any Preferences, secrets: any SecretStore, now: @escaping () -> Date = { Date() }) {
        self.preferences = preferences; self.secrets = secrets; self.now = now
        do throws(ActionError) { state = try preferences.load(Saved.self) { _, _ in throw ActionError.stale } ?? Saved() } catch {
            // 读不出来就不知道用户开没开「只用系统自带」，按开着算。
            state = Saved(isSystemOnly: true)
        }
    }
    /// 交给 `ExternalCenter` 的那一份：查得到草稿，也只有它取得到密钥。
    public private(set) lazy var source: any ServiceDirectory = Source(self)
    /// 列表与测试由宿主发起，不归某个组件。
    public func connect(_ center: ExternalCenter, as owner: Owner) {
        client = center.client(for: owner)
        runningCount = { [weak center] in center?.runningCount ?? 0 }
    }
    public func add(_ support: ProviderSupport) { supports.append(support); changes.send() }
    private func persist() { try? preferences.save(state) }
    /// 用户确认重置读不出来的那份偏好之后调用：把眼前的状态写回去，再清掉只有那份才记得编号的密钥。
    public func finishReset() {
        state.hasOrphans = true
        persist()
        Task { await emptyTrash() }
    }

    // MARK: 读

    public var isSystemOnly: Bool { state.isSystemOnly }
    public var inFlight: Int { runningCount() }
    public func configuration(of id: ServiceID) -> ServiceConfiguration? { (record(id)?.service).map(current) }
    /// 图片上限与默认名随种类走，每次交出去时照登记的填：上限不存盘，没改过的名称存着的可能是换语言之前的。
    /// 上限按用途取：同一种服务的几种用途可以各由一个组件登记。
    private func current(_ service: ServiceConfiguration) -> ServiceConfiguration {
        var service = service
        service.imageLimit = support(service.kind, service.purpose)?.kind.imageLimit
        if let kind = kind(service.kind) { service.name = kind.shownName(service.name) }
        return service
    }
    public func secret(for credential: CredentialReference) async throws(ExternalError) -> Secret { throw .unauthorized }
    public func reviewConsent(of id: ServiceID) -> ReviewConsent? { record(id)?.consent }
    public func setReviewConsent(_ consent: ReviewConsent?, of id: ServiceID) { if consent == nil { keep(nil, of: id) } }
    private func keep(_ consent: ReviewConsent?, of id: ServiceID) {
        guard let index = state.records.firstIndex(where: { $0.service.id == id }), state.records[index].consent != consent else { return }
        state.records[index].consent = consent
        persist()   // 存不下也要当场收回
        changes.send()
    }

    public var kinds: [ProviderKind] {
        let groups = Dictionary(grouping: supports) { $0.kind.id }
        return groups.values.map { group in
            var kind = group[0].kind
            kind.uses = ServicePurpose.allCases.filter { purpose in group.contains { $0.purpose == purpose } }
            return kind
        }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }
    private func kind(_ id: ServiceKind) -> ProviderKind? { supports.first { $0.kind.id == id }?.kind }
    private func support(_ kind: ServiceKind, _ purpose: ServicePurpose) -> ProviderSupport? { supports.last { $0.kind.id == kind && $0.purpose == purpose } }
    private func record(_ id: ServiceID?) -> Record? { state.records.first { $0.service.id == id } }

    public var entries: [ProviderEntry] {
        state.records.map { record in
            let service = current(record.service), verdict = record.health.verdict(service.model, service.purpose)
            return ProviderEntry(service: service, symbol: kind(service.kind)?.entrySymbol ?? "server.rack", connection: record.health.connection, capability: verdict.state, streams: verdict.streams,
                                 models: record.health.options(service.model, service.purpose), modelsUpdated: record.health.updated, skipsReview: record.consent != nil)
        }
    }

    // MARK: 首选

    public func choices(for purpose: ServicePurpose) -> [ProviderChoice] {
        var choices = [ProviderChoice(id: nil, title: purpose == .translate ? tr("系统翻译") : tr("系统"), symbol: "display", state: .ready)]
        choices += entries.filter { $0.service.purpose == purpose }.map { ProviderChoice(id: $0.id, title: $0.service.name, symbol: $0.symbol, state: choiceState($0)) }
        if let id = state.preferred[purpose], !choices.contains(where: { $0.id == id }) {
            let service = configuration(of: id)
            choices.append(ProviderChoice(id: id, title: service?.name ?? tr("已删除的服务"), symbol: service.flatMap { kind($0.kind)?.entrySymbol } ?? "server.rack",
                                          state: .blocked(service == nil ? tr("已删除") : tr("换了用途"))))
        }
        return choices
    }
    private func choiceState(_ entry: ProviderEntry) -> ProviderChoice.State {
        if isSystemOnly { return .blocked(tr("已设为只用系统自带")) }
        if support(entry.service.kind, entry.service.purpose) == nil { return .blocked(tr("这个版本不支持")) }
        if entry.connection == .invalidKey { return .blocked(entry.service.kind.hasAppSecret ? tr(key: .init("secret.app.invalid", defaultValue: "密钥无效", comment: "有道的那一格叫 App Secret")) : tr("密钥无效")) }
        if case .incompatible(let reason) = entry.capability { return .blocked(reason.text) }
        return entry.connection == .ok && entry.capability == .verified ? .ready : .needsTest
    }
    public func preferred(for purpose: ServicePurpose) -> ServiceID? { isSystemOnly ? nil : state.preferred[purpose] }
    public func setPreferred(_ id: ServiceID?, for purpose: ServicePurpose) throws(ActionError) {
        if let id {
            guard let choice = choices(for: purpose).first(where: { $0.id == id }) else { throw .needsSetup(tr("服务已删除")) }
            switch choice.state {
            case .ready: break
            case .needsTest: throw .needsSetup(tr("要先测试"))
            case .blocked(let reason): throw .needsSetup(reason)
            }
        } else if isSystemOnly { return }   // 本来就显示系统，存着的首选留给关掉以后
        var new = state
        new.preferred[purpose] = id
        try commit(new)
    }
    public func setSystemOnly(_ on: Bool) {
        guard on != state.isSystemOnly else { return }
        state.isSystemOnly = on
        persist()   // 存不下也要当场拦住
        changes.send()
    }

    // MARK: 表单

    public func draft(of id: ServiceID) -> ProviderDraft? {
        guard let service = configuration(of: id) else { return nil }
        let values: [ProviderField.ID: String?] = [.name: service.name, .address: service.endpoint.text, .region: service.region, .account: service.account, .model: service.model]
        return ProviderDraft(id: id, kind: service.kind, purpose: service.purpose, values: values.compactMapValues(\.self))
    }
    public func problems(in draft: ProviderDraft) -> [ProviderField.ID: String] {
        var problems = connectionProblems(in: draft)
        for field in kind(draft.kind)?.fields ?? [] where [.name, .model].contains(field.id) && field.isRequired && draft.text(field.id) == nil { problems[field.id] = tr("要填\(field.title)") }
        return problems
    }
    /// 取列表用不着名称与模型。
    private func connectionProblems(in draft: ProviderDraft) -> [ProviderField.ID: String] {
        guard let kind = kind(draft.kind) else { return [.address: tr("这个版本不支持")] }
        var problems: [ProviderField.ID: String] = [:]
        for field in kind.fields where field.isRequired && ![.name, .model].contains(field.id) {
            if field.id == .secret ? draft.typed == nil && !keepsSecret(draft) : draft.text(field.id) == nil { problems[field.id] = tr("要填\(field.title)") }
        }
        if problems[.address] == nil {
            do throws(ExternalError) { _ = try endpoint(of: draft, kind) } catch { problems[.address] = error.text(service: kind.title, purpose: draft.purpose) }
        }
        return problems
    }
    private func endpoint(of draft: ProviderDraft, _ kind: ProviderKind) throws(ExternalError) -> ServiceEndpoint { try ServiceEndpoint(kind.address ?? draft.text(.address) ?? "") }
    public func keepsSecret(_ draft: ProviderDraft) -> Bool { kind(draft.kind).flatMap { try? endpoint(of: draft, $0) }.flatMap { kept(draft, $0) } != nil }
    /// 密钥绑在存它时的地址上，换了地址就不再可用（SVC-02）。
    private func kept(_ draft: ProviderDraft, _ endpoint: ServiceEndpoint) -> CredentialReference? {
        record(draft.id)?.service.credential.flatMap { $0.origin == endpoint.origin ? $0 : nil }
    }
    /// 草稿对应的配置与连接。凭据只填沿用的那把，新填的由调用处安排。
    private func resolve(_ draft: ProviderDraft, as id: ServiceID) throws(ExternalError) -> (service: ServiceConfiguration, connection: Connection) {
        guard let kind = kind(draft.kind) else { throw .noService }
        let endpoint = try endpoint(of: draft, kind), typed = draft.typed
        // 只收表单里有的项，免得换过类型留下的值混进去。
        func value(_ field: ProviderField.ID) -> String? { kind.fields.contains { $0.id == field } ? draft.text(field) : nil }
        let service = ServiceConfiguration(id: id, name: draft.text(.name) ?? defaultName(kind, except: draft.id), kind: kind.id, purpose: draft.purpose, endpoint: endpoint,
                                           region: value(.region), account: value(.account), credential: typed == nil ? kept(draft, endpoint) : nil, model: value(.model))
        return (current(service), Connection(service, typed: typed))
    }
    /// 没有名称一格的类型用类型名，重了就编号。
    private func defaultName(_ kind: ProviderKind, except id: ServiceID?) -> String {
        let taken = Set(state.records.filter { $0.service.id != id }.map { current($0.service).name })
        return ([kind.title] + (2...).prefix(taken.count + 1).map { "\(kind.title) \($0)" }).first { !taken.contains($0) } ?? kind.title
    }
    /// 草稿此刻若存下来会是什么状态。表单里显示的与真正存下的因此一致。
    private func health(of draft: ProviderDraft, _ service: ServiceConfiguration, _ connection: Connection) -> Health {
        var health = Health()
        if let old = record(draft.id) {
            if Connection(old.service) == connection {
                health = old.health
                if old.service.purpose != draft.purpose { health.verdicts = [:] }
            } else if old.health.connection != .untested { health.connection = .needsRetest }
        }
        if let list = draft.models, list.connection == connection { health.models = list.models; health.updated = list.updated }
        if let test = draft.test, test.connection == connection, test.purpose == draft.purpose { health.apply(test) }
        return health
    }
    public func status(of draft: ProviderDraft) -> (connection: ConnectionState, capability: CapabilityState) {
        guard let (service, connection) = try? resolve(draft, as: "draft") else { return (.untested, .untested) }
        let health = health(of: draft, service, connection)
        return (health.connection, health.verdict(service.model, draft.purpose).state)
    }
    public func models(for draft: ProviderDraft) -> [ModelOption] {
        guard let (service, connection) = try? resolve(draft, as: "draft") else { return [] }
        return health(of: draft, service, connection).options(service.model, draft.purpose)
    }
    public func modelsUpdated(for draft: ProviderDraft) -> Date? { (try? resolve(draft, as: "draft")).flatMap { health(of: draft, $0.service, $0.connection).updated } }

    // MARK: 保存与删除

    private func commit(_ new: Saved) throws(ActionError) {
        try preferences.save(new)
        state = new
        changes.send()
    }
    @discardableResult public func save(_ draft: ProviderDraft) async throws(ActionError) -> ServiceID {
        if let problem = problems(in: draft).values.sorted().first { throw .needsSetup(problem) }
        var reference: CredentialReference?
        defer { if let reference { writing.remove(reference.id) } }
        if let typed = draft.typed, let kind = kind(draft.kind), let endpoint = try? endpoint(of: draft, kind) {
            let new = CredentialReference(id: UUID().uuidString, version: (record(draft.id)?.service.credential?.version ?? 0) + 1, origin: endpoint.origin)
            reference = new; writing.insert(new.id)
            guard await secrets.write(typed, new.id) else { throw .failed(.internalError, tr("密钥没有存进钥匙串")) }
        }
        // 从这里到存下没有等待：写钥匙串期间这份可能已被删掉或改过，全部按此刻的重新算。
        do throws(ActionError) { return try store(draft, reference) } catch {
            if let reference { _ = await secrets.delete(reference.id) }
            throw error
        }
    }
    private func store(_ draft: ProviderDraft, _ reference: CredentialReference?) throws(ActionError) -> ServiceID {
        let id = draft.id ?? ServiceID(UUID().uuidString), index = state.records.firstIndex { $0.service.id == id }
        guard draft.id == nil || index != nil else { throw .needsSetup(tr("服务已删除")) }
        guard let target = try? resolve(draft, as: id) else { throw .needsSetup(tr("地址无效")) }
        var service = target.service
        let health = health(of: draft, service, target.connection)
        if let reference { service.credential = reference }
        var new = state
        var record = Record(service: service, health: health)
        if let index {
            // 除名称外一项没动，「不再询问」才接着算数。
            var before = current(new.records[index].service)
            before.name = service.name
            if before == service { record.consent = new.records[index].consent }
            if let old = new.records[index].service.credential, old != service.credential { new.trash.append(old.id) }
            new.records[index] = record
        } else { new.records.append(record) }
        try commit(new)
        if !state.trash.isEmpty || state.hasOrphans { Task { await emptyTrash() } }
        return id
    }
    public func remove(_ id: ServiceID) async throws(ActionError) {
        guard let old = record(id)?.service else { return }
        var new = state
        new.records.removeAll { $0.service.id == id }
        if let credential = old.credential { new.trash.append(credential.id) }
        let kept = staged
        staged = staged.filter { $0.value.origin != id }
        do throws(ActionError) { try commit(new) } catch { staged = kept; throw error }
        await emptyTrash()
        if let credential = old.credential, state.trash.contains(credential.id) { throw .failed(.internalError, tr("服务已删除，密钥还在钥匙串里，下次再删")) }
    }
    /// 没删掉的记着编号，下次保存或删除时再试。
    private func emptyTrash() async {
        if state.hasOrphans, let all = await secrets.ids() {
            let used = writing.union(state.records.compactMap(\.service.credential?.id))
            state.trash = Set(state.trash).union(all).subtracting(used).sorted()
            state.hasOrphans = false
        }
        for id in state.trash where await secrets.delete(id) { state.trash.removeAll { $0 == id } }
        persist()
    }

    // MARK: 列表与测试

    /// 登记成临时的一份，好让发送边界照样逐步核对；用完即撤。
    private func stage<Value>(_ draft: ProviderDraft, _ service: ServiceConfiguration,
                              _ work: (ExternalClient, ServiceID) async throws(ExternalError) -> Value) async throws(ExternalError) -> Value {
        guard let client else { throw .noService }
        var service = service
        if draft.typed != nil { service.credential = CredentialReference(id: service.id.rawValue, version: 1, origin: service.endpoint.origin) }
        staged[service.id] = Staged(service: service, secret: draft.typed, origin: draft.id)
        defer { staged[service.id] = nil }
        return try await work(client, service.id)
    }
    private func temporaryID() -> ServiceID { ServiceID("draft." + UUID().uuidString) }

    public func refreshModels(for draft: ProviderDraft) async throws(ExternalError) -> ModelList {
        let (service, connection) = try resolve(draft, as: temporaryID())
        guard connectionProblems(in: draft).isEmpty, kind(draft.kind)?.hasModels == true else { throw .malformed }
        let models = try await stage(draft, service) { client, id async throws(ExternalError) in
            do throws(ExternalError) { return try await client.list(ExternalCall(ModelNames(), input: (), service: id)) } catch {
                guard case .server(404) = error else { throw error }
                // 旧版 Ollama 只有自己的那个接口。地址带着路径的不是它。
                guard service.endpoint.url.path().split(separator: "/").isEmpty else { throw .rejected(tr("这个服务没有模型列表")) }
            }
            do throws(ExternalError) { return try await client.list(ExternalCall(ModelNames(style: .ollama), input: (), service: id)) } catch {
                throw error == .server(404) ? .rejected(tr("这个服务没有模型列表")) : error
            }
        }
        let list = ModelList(updated: now(), models: models, connection: connection)
        update(draft.id, connection) { $0.models = list.models; $0.updated = list.updated }
        return list
    }
    public func test(_ draft: ProviderDraft, on window: NSWindow? = nil) async -> ProviderTest {
        var connection: Connection?
        let result: Result<ProviderVerdict, ExternalError>
        do throws(ExternalError) {
            let target = try resolve(draft, as: temporaryID())
            guard problems(in: draft).isEmpty, let support = support(draft.kind, draft.purpose) else { throw .malformed }
            connection = target.connection
            result = .success(try await stage(draft, target.service) { client, id async throws(ExternalError) in try await support.test(client, id, window) })
        } catch { result = .failure(error) }
        let test = ProviderTest(result: result.map(\.state), streams: (try? result.get().streams) ?? false, connection: connection, purpose: draft.purpose, model: draft.text(.model))
        if let connection, record(draft.id)?.service.purpose == draft.purpose { update(draft.id, connection) { $0.apply(test) } }
        return test
    }
    /// 测的、取的正是已存的那一份时当场记下；等待期间改过就对不上，丢掉。
    private func update(_ id: ServiceID?, _ connection: Connection, _ change: (inout Health) -> Void) {
        guard let index = state.records.firstIndex(where: { $0.service.id == id }), Connection(state.records[index].service) == connection else { return }
        change(&state.records[index].health)
        persist()
        changes.send()
    }

    // MARK: 发送边界看到的

    private struct Staged { var service: ServiceConfiguration, secret: Secret?, origin: ServiceID? }
    private final class Source: ServiceDirectory {
        weak var center: ProviderCenter?
        let changes: ChangeSignal
        init(_ center: ProviderCenter) { self.center = center; changes = center.changes }
        var isSystemOnly: Bool { center?.isSystemOnly ?? true }
        func configuration(of id: ServiceID) -> ServiceConfiguration? { center?.staged[id]?.service ?? center?.configuration(of: id) }
        func secret(for credential: CredentialReference) async throws(ExternalError) -> Secret {
            guard let center else { throw .noService }
            if let typed = center.staged.values.first(where: { $0.service.credential == credential })?.secret { return typed }
            // 只取还在用的那几把。
            guard center.state.records.contains(where: { $0.service.credential == credential }) else { throw .unauthorized }
            return try await center.secrets.read(credential.id)
        }
        func reviewConsent(of id: ServiceID) -> ReviewConsent? { center?.reviewConsent(of: id) }
        func setReviewConsent(_ consent: ReviewConsent?, of id: ServiceID) { center?.keep(consent, of: id) }
    }
}

extension ProviderDraft {
    /// 去掉首尾空白，空的当没填。
    func text(_ field: ProviderField.ID) -> String? { values[field].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } }
    var typed: Secret? { secret.map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : Secret($0) } }
}
extension ServiceEndpoint {
    var text: String { url.absoluteString }
}

/// 一次验证对着谁做的。任何一项变了，旧的验证与列表都不再算数（SVC-04）。
struct Connection: Equatable, Sendable {
    enum Key: Equatable, Sendable { case none, saved(CredentialReference), typed(Data) }
    var kind: ServiceKind, address: String, region: String?, account: String?, key: Key
    /// 新填的密钥只留摘要，够比对就行。
    init(_ service: ServiceConfiguration, typed: Secret? = nil) {
        kind = service.kind; address = service.endpoint.text; region = service.region; account = service.account
        key = typed.map { .typed(Data(SHA256.hash(data: Data($0.value.utf8)))) } ?? service.credential.map { .saved($0) } ?? .none
    }
}

/// 测试与列表留下的结论，跟着配置存、跟着配置删。
struct Health: Codable, Sendable {
    var connection = ConnectionState.untested
    /// 按模型记；没有模型的服务记在空串下。
    var verdicts: [String: ProviderVerdict] = [:]
    var models: [ModelInfo] = [], updated: Date?

    func verdict(_ model: String?, _ purpose: ServicePurpose) -> ProviderVerdict {
        if let verdict = verdicts[model ?? ""] { return verdict }
        // 列表里写明的只说得清收不收图片，别的用途都要测。
        guard purpose == .ocr, let accepts = models.first(where: { $0.id == model })?.acceptsImages else { return ProviderVerdict(.untested) }
        return ProviderVerdict(accepts ? .claimed : .incompatible(.noImages))
    }
    func options(_ current: String?, _ purpose: ServicePurpose) -> [ModelOption] {
        var ids = models.map(\.id)
        if let current, !ids.contains(current) { ids.insert(current, at: 0) }   // 手填的
        return ids.map { id in let verdict = verdict(id, purpose); return ModelOption(id: id, state: verdict.state, streams: verdict.streams) }
    }
    mutating func apply(_ test: ProviderTest) {
        switch test.result {
        case .success(let state): connection = .ok; verdicts[test.model ?? ""] = ProviderVerdict(state, streams: test.streams)
        case .failure(.unauthorized): connection = .invalidKey
        // 没发出去、没连上或对方一时不行，说明不了什么，原来的结论留着。
        case .failure(.cancelled), .failure(.disabled), .failure(.systemOnly), .failure(.stale), .failure(.noService), .failure(.noSecret), .failure(.badAddress),
             .failure(.insecureAddress), .failure(.unsuitable), .failure(.malformed), .failure(.offline), .failure(.unreachable), .failure(.noReply), .failure(.rateLimited), .failure(.quotaExceeded), .failure(.insufficientBalance): break
        case .failure(.server(let status)) where 500..<600 ~= status: break
        case .failure: verdicts[test.model ?? ""] = nil
        }
    }
}

private struct Record: Codable {
    var service: ServiceConfiguration, health: Health
    /// 用户勾过的「不再询问」。
    var consent: ReviewConsent?
    private enum Key: CodingKey { case id, name, kind, purpose, address, region, account, credential, model, health, consent }
    init(service: ServiceConfiguration, health: Health) { self.service = service; self.health = health }
    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        service = ServiceConfiguration(id: try box.decode(ServiceID.self, forKey: .id), name: try box.decode(String.self, forKey: .name), kind: try box.decode(ServiceKind.self, forKey: .kind),
                                       purpose: try box.decode(ServicePurpose.self, forKey: .purpose),
                                       endpoint: try ServiceEndpoint(try box.decode(String.self, forKey: .address)),   // 存着的地址也重新校验
                                       region: try box.decodeIfPresent(String.self, forKey: .region), account: try box.decodeIfPresent(String.self, forKey: .account),
                                       credential: try box.decodeIfPresent(CredentialReference.self, forKey: .credential), model: try box.decodeIfPresent(String.self, forKey: .model))
        health = try box.decode(Health.self, forKey: .health)
        consent = try? box.decodeIfPresent(ReviewConsent.self, forKey: .consent)   // 读不出就重新询问，不连累整份配置
    }
    func encode(to encoder: any Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encode(service.id, forKey: .id); try box.encode(service.name, forKey: .name); try box.encode(service.kind, forKey: .kind)
        try box.encode(service.purpose, forKey: .purpose); try box.encode(service.endpoint.text, forKey: .address)
        try box.encodeIfPresent(service.region, forKey: .region); try box.encodeIfPresent(service.account, forKey: .account)
        try box.encodeIfPresent(service.credential, forKey: .credential); try box.encodeIfPresent(service.model, forKey: .model)
        try box.encode(health, forKey: .health)
        try box.encodeIfPresent(consent, forKey: .consent)
    }
}
private struct Saved: Codable {
    var records: [Record] = []
    var preferred: [ServicePurpose: ServiceID] = [:]
    var isSystemOnly = false
    /// 该删还没删掉的密钥编号。
    var trash: [String] = []
    /// 钥匙串里可能还有查不到编号的密钥，等着清。
    var hasOrphans = false
}
