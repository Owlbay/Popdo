import AppKit
import Contracts
import ExternalRequests
import Foundation
import Providers
import Synchronization
import Testing
import ToolkitTestSupport
@testable import TranslateAPI
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

/// 测试厂商：JSON 正文，密钥放请求头。最多 3 段，译文每段前面加「译」。
struct FakeVendor: TranslationVendor {
    var kind = "fake", isMetered = true
    let languages: (from: [LanguageID], to: [LanguageID]) = (["en", "ja", "zh-Hans", "zh-Hant"], ["zh-Hans", "en"])
    func check(_ request: TranslationRequest, fields: VendorFields) -> TranslationFailure? {
        if let from = request.from, !languages.from.contains(from) { return .unsupported(from) }
        if !languages.to.contains(request.to) { return .unsupported(request.to) }
        return request.segments.count > 3 ? .tooLong(count: request.segments.count, limit: 3, unit: .segments) : nil
    }
    func call(_ request: TranslationRequest, fields: VendorFields) -> VendorCall {
        var json: [String: Any] = ["text": request.segments, "to": request.to]
        json["from"] = request.from
        return VendorCall(path: "translate", body: .json(try! JSONSerialization.data(withJSONObject: json, options: .sortedKeys)))
    }
    func authenticate(_ call: VendorCall, fields: VendorFields, secret: String, now: Date, salt: String) throws(VendorMismatch) -> VendorAuth {
        if secret == "wrong-plan" { throw VendorMismatch("密钥与套餐对不上") }
        return VendorAuth(headers: ["X-Key": secret])
    }
    func costNote(_ request: TranslationRequest, fields: VendorFields) -> String { "\(request.segments.count) 段" }
    func parse(status: Int, body: Data, request: TranslationRequest) -> Result<TranslationOutput, TranslationFailure> {
        switch status {
        case 200: break
        case 403: return .failure(.badKey)
        case 413: return .failure(.tooLong(count: 4, limit: 3, unit: .segments))
        case 418: return .failure(.forbidden)
        case 429: return .failure(.rateLimited)
        case 456: return .failure(.quota(.monthly))
        default: return .failure(.server(status))
        }
        let text = String(decoding: body, as: UTF8.self)
        switch text {
        case "ok": return .success(TranslationOutput(text: request.segments.map { "译\($0)" }.joined(separator: "\n"), segments: request.segments.map { "译\($0)" }, from: request.from))
        case "balance": return .failure(.quota(.balance))
        case "clock": return .failure(.clockSkew)
        case "closed": return .failure(.forbidden)
        default: return .failure(.badReply)
        }
    }
}
/// 另一家：表单正文，签名也在正文里，要用到账号、时间与随机串。
struct StampVendor: TranslationVendor {
    let kind = "stamp", isMetered = false
    let languages: (from: [LanguageID], to: [LanguageID]) = (["en"], ["zh-Hans"])
    func check(_ request: TranslationRequest, fields: VendorFields) -> TranslationFailure? { fields.account == nil ? .needsSetup : nil }
    func call(_ request: TranslationRequest, fields: VendorFields) -> VendorCall { VendorCall(path: "api", body: .form([("q", request.segments.joined(separator: "\n"))])) }
    func authenticate(_ call: VendorCall, fields: VendorFields, secret: String, now: Date, salt: String) throws(VendorMismatch) -> VendorAuth {
        guard case .form(let form) = call.body else { throw VendorMismatch("") }
        return VendorAuth(fields: [("app", fields.account ?? ""), ("salt", salt), ("sign", "\(form[0].value.count)-\(fields.account ?? "")-\(secret)-\(now.timeIntervalSince1970 > 0)")])
    }
    func costNote(_ request: TranslationRequest, fields: VendorFields) -> String { "由服务决定" }
    func parse(status: Int, body: Data, request: TranslationRequest) -> Result<TranslationOutput, TranslationFailure> { FakeVendor().parse(status: status, body: body, request: request) }
}
/// 又一家：带网址参数与区域，可以没有密钥，译文旁要写出处。回复写明哪种错就是哪种。
struct ExtraVendor: TranslationVendor {
    static let credit = VendorCredit(text: "由附加厂商提供支持", image: "ExtraCredit", link: URL(string: "https://extra.example.invalid"), mustStay: true)
    var version = "1"
    let kind = "extra", isMetered = false, needsSecret = false, credit: VendorCredit? = Self.credit
    let languages: (from: [LanguageID], to: [LanguageID]) = (["en"], ["zh-Hans"])
    func check(_ request: TranslationRequest, fields: VendorFields) -> TranslationFailure? { nil }
    func call(_ request: TranslationRequest, fields: VendorFields) -> VendorCall {
        VendorCall(path: "translate", query: [("api-version", version), ("note", "a+b")], body: .form([("q", request.segments.joined(separator: "\n"))]))
    }
    func authenticate(_ call: VendorCall, fields: VendorFields, secret: String, now: Date, salt: String) throws(VendorMismatch) -> VendorAuth {
        VendorAuth(headers: ["X-Region": fields.region ?? "", "X-Key": secret].filter { !$0.value.isEmpty })
    }
    func costNote(_ request: TranslationRequest, fields: VendorFields) -> String { "由这台服务器决定" }
    func parse(status: Int, body: Data, request: TranslationRequest) -> Result<TranslationOutput, TranslationFailure> {
        let text = String(decoding: body, as: UTF8.self)
        switch text {
        case "ok": return .success(TranslationOutput(text: "译", segments: ["译"], from: "en"))
        case "language": return .failure(.unsupported("ja"))
        case "long": return .failure(.tooLong(count: 5312, limit: 5000, unit: .characters))
        case "unknown": return .failure(.unknownLanguage)
        case "off": return .failure(.refused("没开启这个接口", .setUp))
        case "blocked": return .failure(.refused("内容被拦下了", .changeService))
        default: return .failure(Int(text).map { .server($0) } ?? .badReply)
        }
    }
}
extension ProviderKind {
    static let extra = ProviderKind(id: "extra", title: "附加厂商", symbol: "server.rack", entrySymbol: "server.rack", order: 3, address: "https://extra.example.invalid",
                                    fields: [ProviderField(.secret, "密钥", isRequired: false), ProviderField(.region, "区域", isRequired: false)])
    static let fake = ProviderKind(id: "fake", title: "测试厂商", symbol: "server.rack", entrySymbol: "server.rack", order: 1, fields: [ProviderField(.address, "地址"), ProviderField(.secret, "密钥")])
    static let stamp = ProviderKind(id: "stamp", title: "签名厂商", symbol: "server.rack", entrySymbol: "server.rack", order: 2, address: "https://stamp.example.invalid", fields: [ProviderField(.account, "应用 ID"), ProviderField(.secret, "应用密钥")])
}

/// 路由、运行时、引擎目录、服务配置、发送边界与面板状态都是真的；厂商、网络、确认框、偏好、钥匙串是替身。
/// 没有装系统翻译和任何真实厂商；另有一个外接引擎在场，用来证明没有动它。
@MainActor final class APIDesk {
    static let key = "fake-secret", stampKey = "stamp-secret", text = "Login failed: incorrect password\nPermission denied (publickey)", address = "https://api.example.invalid"
    static let parts = ["Login failed: incorrect password", "Permission denied (publickey)"]
    let kit = TranslateBench(engines: [TranslateAPIComponent.self, FakeRemoteEngine.self])
    let transport = FakeTransport(), reviewer = FakeReviewer(), secrets = MemorySecrets(), keychain: AskingKeychain, stage = AsideStage(), providers: ProviderCenter, center: ExternalCenter
    /// 添加并测试通过的一份；`empty` 时没有。
    private(set) var id: ServiceID = "none"
    private var setUp = (requests: 0, asked: 0)
    private var owner: Owner?, models: [PanelModel] = []

    init(metered: Bool = true, empty: Bool = false) async throws {
        keychain = AskingKeychain(secrets)
        let providers = ProviderCenter(preferences: MemoryPreferences(), secrets: keychain)
        let center = ExternalCenter(directory: providers.source, transport: transport, reviewer: reviewer, log: { _ in })
        providers.connect(center, as: kit.bench.ledger.host)
        let vendors: [any TranslationVendor] = [FakeVendor(isMetered: metered), StampVendor(), ExtraVendor()]
        for (kind, vendor) in zip([ProviderKind.fake, .stamp, .extra], vendors) { providers.add(.translation(kind, by: vendor)) }
        providers.add(.chatTranslation)
        kit.bench.capabilities.register(.external) { center.client(for: $0) }
        kit.bench.capabilities.register(.providers) { _ in providers }
        kit.bench.capabilities.register(.translationVendors) { _ in vendors }
        self.providers = providers; self.center = center
        try kit.bench.runtime.enable(["translate.api"])
        if empty { return }
        id = try await add()
        begin()
    }
    var bench: Bench { kit.bench }
    /// 准备工作里的测试不算在内。
    func begin() { setUp = (transport.requests.count, reviewer.asked.count); transport.script = .init(text: "ok") }
    var sent: [URLRequest] { Array(transport.requests.dropFirst(setUp.requests)) }
    var asked: [RequestSummary] { Array(reviewer.asked.dropFirst(setUp.asked)) }

    func add(_ kind: ProviderKind = .fake, key: String = APIDesk.key, isTested: Bool = true) async throws -> ServiceID {
        var draft = ProviderDraft(kind, for: .translate)
        draft.values = kind == .fake ? [.address: Self.address] : kind == .stamp ? [.account: "demo-app"] : [.name: "本机模型", .address: "http://127.0.0.1:11434", .model: "demo"]
        draft.secret = Secret(key)
        if isTested { transport.script = .init(text: "ok"); draft.test = await providers.test(draft) }
        return try await providers.save(draft)
    }
    /// 没有密钥的那一家，测试通过。
    func addExtra(region: String? = nil) async throws -> ServiceID {
        var draft = ProviderDraft(.extra, for: .translate)
        if let region { draft.values[.region] = region }
        transport.script = .init(text: "ok")
        draft.test = await providers.test(draft)
        let id = try await providers.save(draft)
        begin()
        return id
    }
    /// 改掉已存的那份。
    func edit(_ change: (inout ProviderDraft) -> Void) async throws {
        var draft = try #require(providers.draft(of: id))
        change(&draft)
        try await providers.save(draft)
    }

    var route: TranslationRoute { route(of: id) }
    func route(of id: ServiceID) -> TranslationRoute { TranslationRoute(engine: "translate.api", service: id.rawValue) }
    var routes: [RouteInfo] { kit.directory.routes.filter { $0.id.engine == "translate.api" } }
    func start(_ text: String = APIDesk.text, from: LanguageID? = nil, to: LanguageID = "zh-Hans", by id: ServiceID? = nil) throws -> RunLog {
        let route = route(of: id ?? self.id)
        return RunLog(try kit.directory.engine(for: route).start(TranslationRequest(segments: Segments.split(text), from: from, to: to, route: route), on: stage))
    }
    /// 停在待发送，然后点「发送…」并确认，请求已经发出。
    func sending(_ text: String = APIDesk.text, from: LanguageID? = nil, by id: ServiceID? = nil) async throws -> RunLog {
        let log = try start(text, from: from, by: id), count = sent.count
        #expect(await eventually { log.events.last == .waiting(.confirm) })
        log.run.proceed()
        #expect(await eventually { self.sent.count == count + 1 })
        return log
    }
    /// 以这份服务为首选，带着原文打开面板。
    func open(_ text: String = APIDesk.text, by id: ServiceID? = nil) -> PanelModel {
        kit.preference.preferred = .service((id ?? self.id).rawValue)
        let owner = owner ?? Owner(component: "translate.panel", ledger: bench.ledger)
        self.owner = owner
        let model = PanelModel(.text(text), target: "zh-Hans", tools: .init(owner: owner, directory: kit.directory, preference: kit.preference, clipboard: kit.clipboard, handoff: kit.handoff,
                                                                           reveal: bench.fakes.reveal.service(for: owner)))
        model.stage = stage
        models.append(model)
        model.begin()
        return model
    }
    /// 让主线程上排着的任务都走一遍，用来确认「什么也没发生」。
    func settle() async { for _ in 0..<100 { await Task.yield() } }
}

/// 系统询问要不要给出密钥时，用户可以点取消。
final class AskingKeychain: SecretStore {
    private let secrets: MemorySecrets, refused = Mutex(false)
    init(_ secrets: MemorySecrets) { self.secrets = secrets }
    var isRefused: Bool { get { refused.withLock { $0 } } set { refused.withLock { $0 = newValue } } }
    func read(_ id: String) async throws(ExternalError) -> Secret { if isRefused { throw .cancelled }; return try await secrets.read(id) }
    func write(_ secret: Secret, _ id: String) async -> Bool { await secrets.write(secret, id) }
    func delete(_ id: String) async -> Bool { await secrets.delete(id) }
    func ids() async -> [String]? { await secrets.ids() }
}

/// 记下引擎弹窗前让开过几次。
@MainActor final class AsideStage: TranslationStage {
    private(set) var asides = 0, returns = 0
    var window: NSWindow? { nil }
    func mount(_ view: NSView) -> @MainActor () -> Void { {} }
    func stepAside() -> @MainActor () -> Void { asides += 1; return { self.returns += 1 } }
}
