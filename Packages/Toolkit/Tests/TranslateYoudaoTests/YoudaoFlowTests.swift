import Contracts
import ExternalRequests
import Foundation
import Providers
import Testing
import ToolkitTestSupport
import TranslateAPI
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport
@testable import TranslateYoudao

/// 适配器接到真实的服务配置、发送边界与面板状态上，看最后发出去的是什么。没有装 DeepL；网络、确认框、偏好、钥匙串是替身。
@MainActor @Suite(.timeLimit(.minutes(1))) struct 有道接到出口 {
    private static let secret = "demo-secret", good = #"{"errorCode":"0","translation":["你好"],"l":"en2zh-CHS"}"#
    private let kit = TranslateBench(engines: [TranslateAPIComponent.self]), transport = FakeTransport(), reviewer = FakeReviewer(), providers: ProviderCenter
    init() throws {
        providers = kit.bench.addProviders(.translation(.youdao, by: YoudaoVendor()), transport: transport, reviewer: reviewer)
        kit.bench.capabilities.register(.translationVendors) { _ in [YoudaoVendor()] }
        try kit.bench.runtime.enable(["translate.api"])
        transport.script = .init(text: Self.good)
    }
    private var draft: ProviderDraft {
        var draft = ProviderDraft(.youdao, for: .translate)
        draft.values[.account] = "demo-app"; draft.secret = Secret(Self.secret)
        return draft
    }
    /// 添加并测试通过，之后只看业务请求。
    private func add() async throws -> TranslationRoute {
        var draft = draft
        draft.test = await providers.test(draft)
        return TranslationRoute(engine: "translate.api", service: try await providers.save(draft).rawValue)
    }
    private var sent: [URLRequest] { Array(transport.requests.dropFirst()) }
    private var asked: [RequestSummary] { Array(reviewer.asked.dropFirst()) }
    private func start(_ text: String, on route: TranslationRoute) throws -> RunLog {
        RunLog(try kit.directory.engine(for: route).start(TranslationRequest(segments: Segments.split(text), from: "en", to: "zh-Hans", route: route), on: FakeStage()))
    }
    private func form(_ request: URLRequest) -> [String: String] {
        var parts = URLComponents(); parts.percentEncodedQuery = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        return Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    @Test("表单只有应用 ID 与应用密钥，不要求模型名；测试只发样句") func sample() async throws {
        #expect(ProviderKind.youdao.fields.map(\.title) == ["应用 ID", "应用密钥"] && providers.problems(in: draft).isEmpty)
        let route = try await add()
        #expect(reviewer.asked.map(\.title) == ["测试有道？"] && reviewer.asked[0].content == .text("Hello, world."))
        #expect(reviewer.asked[0].rows == [ReviewRow("地址", "openapi.youdao.com"), ReviewRow("费用", "13 字符，按用量计费")])
        #expect(transport.requests.count == 1 && kit.directory.routes == [RouteInfo(id: route, title: "有道", symbol: "server.rack", isExternal: true, hasAppSecret: true)])
    }
    @Test("确认之后恰好一次请求：原文、语向与鉴权，别的都没有；密钥本身不发") func send() async throws {
        let route = try await add(), text = "Login failed: incorrect password\nA & B = 50%+ 👍", log = try start(text, on: route)
        #expect(await log.reaches(.waiting(.confirm)))
        #expect(sent.isEmpty)
        log.run.proceed()
        #expect(await log.reaches(.waiting(.confirm), .working(.sending), .finished(TranslationOutput(text: "你好", segments: nil, from: "en"))))
        #expect(asked.map(\.title) == ["发送给有道？"] && asked[0].content == .text(text))
        #expect(asked[0].rows == [ReviewRow("地址", "openapi.youdao.com"), ReviewRow("语言", "英语 → 简体中文"), ReviewRow("费用", "48 字符，按用量计费")])
        #expect(sent.count == 1)
        let request = try #require(sent.first), form = form(request)
        #expect(request.url?.absoluteString == "https://openapi.youdao.com/api" && request.httpMethod == "POST" && request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(Set(form.keys) == ["q", "from", "to", "strict", "appKey", "salt", "curtime", "signType", "sign"])
        #expect(form["q"] == text && form["from"] == "en" && form["to"] == "zh-CHS" && form["appKey"] == "demo-app" && form["signType"] == "v3")
        #expect(form["sign"] == YoudaoSign.sign(text, account: "demo-app", secret: Self.secret, salt: form["salt"] ?? "", time: form["curtime"] ?? ""))
        #expect(!request.carries(Self.secret) && !"\(reviewer.asked)".contains(Self.secret) && !"\(reviewer.asked)".contains("demo-app"))
    }
    @Test("电脑时间不准单独提示；不自动重试，重试要重新确认，随机串与签名是新的") func clock() async throws {
        let route = try await add()
        kit.preference.preferred = .service(try #require(route.service))
        let owner = Owner(component: "translate.panel", ledger: kit.bench.ledger)
        let model = PanelModel(.text("Hello"), target: "zh-Hans", tools: .init(owner: owner, directory: kit.directory, preference: kit.preference, clipboard: kit.clipboard, handoff: kit.handoff,
                                                                              reveal: kit.bench.fakes.reveal.service(for: owner)))
        let stage = FakeStage()
        model.stage = stage
        model.begin()
        #expect(await eventually { model.phase == .waiting(.confirm) })
        transport.script = .init(text: #"{"errorCode":"206"}"#)
        model.press(.send)
        #expect(await eventually { model.phase == .failed(.clockSkew) })
        #expect(model.notice == PanelNotice(lead: .failure, text: "电脑时间不准，有道没有接受", buttons: [.retry(asks: true)]) && sent.count == 1 && asked.count == 1)
        transport.script = .init(text: Self.good)
        model.press(.retry(asks: true))
        #expect(await eventually { model.shown == "你好" })
        #expect(sent.count == 2 && asked.count == 2)
        let first = form(sent[0]), second = form(sent[1])
        #expect(first["q"] == second["q"] && first["salt"] != second["salt"] && first["sign"] != second["sign"])
        await model.close()
    }
    @Test("超过 5,000 字符：写明多少，不弹确认框，不发；改选一段就能发") func tooLong() async throws {
        let route = try await add(), log = try start(String(repeating: "a", count: 5312), on: route)
        #expect(await log.reaches(.failed(.tooLong(count: 5312, limit: 5000, unit: .characters))))
        #expect(sent.isEmpty && asked.isEmpty)
        let part = try start(String(repeating: "a", count: 5000), on: route)
        #expect(await part.reaches(.waiting(.confirm)))
        part.run.cancel()
    }
    @Test("业务错误各得各的结果，都只发一次", arguments: [("401", .quota(.balance)), ("411", .rateLimited), ("110", .forbidden), ("202", .badKey), ("303", .server(303))] as [(String, TranslationFailure)])
    func business(_ code: String, _ expected: TranslationFailure) async throws {
        let route = try await add(), log = try start("Hello", on: route)
        transport.script = .init(text: #"{"errorCode":"\#(code)"}"#)
        #expect(await log.reaches(.waiting(.confirm)))
        log.run.proceed()
        #expect(await log.reaches(.waiting(.confirm), .working(.sending), .failed(expected)))
        #expect(sent.count == 1 && asked.count == 1)
    }
    @Test("HTTP 402 说余额不足；401、403 说不清是密钥还是账户，只写状态码", arguments: [(402, .quota(.balance)), (401, .server(401)), (403, .server(403))] as [(Int, TranslationFailure)])
    func status(_ status: Int, _ expected: TranslationFailure) async throws {
        let route = try await add(), log = try start("Hello", on: route)
        transport.script = .init(status: status)
        #expect(await log.reaches(.waiting(.confirm)))
        log.run.proceed()
        #expect(await log.reaches(.waiting(.confirm), .working(.sending), .failed(expected)))
        #expect(sent.count == 1 && asked.count == 1)
    }
    /// 密钥没动也要重测：账号变了，测过的就不是同一个连接。
    @Test("已存的服务只改应用 ID：要重新测试才能再用，沿用原来的密钥") func account() async throws {
        let route = try await add(), id = ServiceID(try #require(route.service))
        try providers.setPreferred(id, for: .translate)
        #expect(providers.choices(for: .translate).last?.state == .ready)
        var draft = try #require(providers.draft(of: id))
        #expect(draft.values[.account] == "demo-app" && draft.secret == nil && draft.test == nil)
        draft.values[.account] = "other-app"
        #expect(providers.status(of: draft).connection == .needsRetest)
        try await providers.save(draft)
        let entry = try #require(providers.entries.first { $0.id == id })
        #expect(entry.service.account == "other-app" && entry.connection == .needsRetest && entry.capability == .untested)
        #expect(providers.choices(for: .translate).last?.state == .needsTest)
        #expect(throws: ActionError.needsSetup("要先测试")) { try providers.setPreferred(id, for: .translate) }
        let log = try start("Hello", on: route)
        #expect(await log.reaches(.failed(.needsSetup)))
        #expect(sent.isEmpty && asked.isEmpty)
        draft.test = await providers.test(draft)
        #expect(providers.entries.first { $0.id == id }?.connection == .ok && providers.choices(for: .translate).last?.state == .ready)
        let request = form(try #require(sent.last))
        #expect(request["appKey"] == "other-app" && request["sign"] == YoudaoSign.sign("Hello, world.", account: "other-app", secret: Self.secret, salt: request["salt"] ?? "", time: request["curtime"] ?? ""))
        let again = try start("Hello", on: route)
        #expect(await again.reaches(.waiting(.confirm)))
        again.run.cancel()
    }
    /// 界面语言一个进程只定一次，所以另起一个英文的。
    @Test("英文界面里密钥不对：菜单里的原因与译文卡的那句都叫 app secret") func english() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await 有道接到出口().refusedInEnglish()
        }
    }
    private func refusedInEnglish() async throws {
        let route = try await add(), id = ServiceID(try #require(route.service))
        transport.script = .init(text: #"{"errorCode":"202"}"#)
        var draft = try #require(providers.draft(of: id))
        draft.test = await providers.test(draft)
        let info = try #require(kit.directory.routes.first { $0.id == route })
        #expect(info.state == .issue("Invalid app secret") && info.hasAppSecret)
        #expect(PanelCopy.notice(for: .failed(.badKey), route: info, canUseSystem: true)?.text == "Youdao didn’t accept this app secret")
    }
    @Test("测试时密钥不对：红框落在应用密钥；时间不准写明原因", arguments: [("202", ExternalError.unauthorized, "有道不接受这个密钥"), ("108", .unauthorized, "有道不接受这个密钥"), ("206", .rejected("电脑时间不准"), "电脑时间不准")])
    func rejected(_ code: String, _ expected: ExternalError, _ text: String) async throws {
        transport.script = .init(text: #"{"errorCode":"\#(code)"}"#)
        let test = await providers.test(draft)
        #expect(throws: expected) { try test.result.get() }
        #expect(expected.text(service: "有道", purpose: .translate) == text && ProviderKind.youdao.field(for: expected) == (expected == .unauthorized ? .secret : nil))
        #expect(transport.requests.count == 1)
    }
}
