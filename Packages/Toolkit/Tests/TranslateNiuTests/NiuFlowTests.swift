import Contracts
import ExternalRequests
import Foundation
import Providers
import Testing
import ToolkitTestSupport
import TranslateAPI
import TranslateCommon
@testable import TranslateNiu
@testable import TranslatePanel
import TranslateTestSupport

/// 适配器接到真实的服务配置、发送边界与面板状态上，看最后发出去的是什么、面板上写的是什么。网络、确认框、偏好、钥匙串是替身。
@MainActor @Suite(.timeLimit(.minutes(1))) struct 小牛接到出口 {
    private static let secret = "demo-secret", good = #"{"from":"en","to":"zh","tgtText":"你好"}"#
    private let kit = TranslateBench(engines: [TranslateAPIComponent.self]), transport = FakeTransport(), reviewer = FakeReviewer(), providers: ProviderCenter
    init() throws {
        providers = kit.bench.addProviders(.translation(.niutrans, by: NiuVendor()), transport: transport, reviewer: reviewer)
        kit.bench.capabilities.register(.translationVendors) { _ in [NiuVendor()] }
        try kit.bench.runtime.enable(["translate.api"])
        transport.script = .init(text: Self.good)
    }
    private var draft: ProviderDraft {
        var draft = ProviderDraft(.niutrans, for: .translate)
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
    private func start(_ text: String, from: LanguageID? = "en", to: LanguageID = "zh-Hans", on route: TranslationRoute) throws -> RunLog {
        RunLog(try kit.directory.engine(for: route).start(TranslationRequest(segments: Segments.split(text), from: from, to: to, route: route), on: FakeStage()))
    }
    private func model(_ text: String, on route: TranslationRoute) throws -> PanelModel {
        kit.preference.preferred = .service(try #require(route.service))
        let owner = Owner(component: "translate.panel", ledger: kit.bench.ledger)
        return PanelModel(.text(text), target: "zh-Hans", tools: .init(owner: owner, directory: kit.directory, preference: kit.preference, clipboard: kit.clipboard, handoff: kit.handoff,
                                                                       reveal: kit.bench.fakes.reveal.service(for: owner)))
    }
    private func form(_ request: URLRequest) -> [String: String] {
        var parts = URLComponents(); parts.percentEncodedQuery = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        return Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }
    /// 除去签名的两项再签一遍，应当与发出去的一样。
    private func signature(_ form: [String: String]) -> String {
        NiuSign.sign(form.filter { $0.key != "authStr" }.map { (name: $0.key, value: $0.value) }, secret: Self.secret)
    }

    @Test("表单只有应用 ID 与密钥；测试只发样句；路线带着出处") func sample() async throws {
        #expect(ProviderKind.niutrans.fields.map(\.title) == ["应用 ID", "密钥"] && providers.problems(in: draft).isEmpty)
        let route = try await add()
        #expect(reviewer.asked.map(\.title) == ["测试小牛翻译？"] && reviewer.asked[0].content == .text("Hello, world."))
        #expect(reviewer.asked[0].rows == [ReviewRow("地址", "api.niutrans.com"), ReviewRow("费用", "13 字符，计入每天额度")])
        #expect(transport.requests.count == 1)
        #expect(kit.directory.routes == [RouteInfo(id: route, title: "小牛翻译", symbol: "server.rack", isExternal: true, credit: VendorCredit(text: "由小牛翻译提供技术支持", link: URL(string: "https://niutrans.com")))])
    }
    @Test("确认之后恰好一次请求：原文、语向与鉴权，别的都没有；密钥本身不发") func send() async throws {
        let route = try await add(), text = "Login failed: incorrect password\nA & B = 50%+ 👍", log = try start(text, on: route)
        #expect(await log.reaches(.waiting(.confirm)))
        #expect(sent.isEmpty)
        let before = Date.now
        log.run.proceed()
        #expect(await log.reaches(.waiting(.confirm), .working(.sending), .finished(TranslationOutput(text: "你好", segments: nil, from: "en"))))
        #expect(asked.map(\.title) == ["发送给小牛翻译？"] && asked[0].content == .text(text))
        #expect(asked[0].rows == [ReviewRow("地址", "api.niutrans.com"), ReviewRow("语言", "英语 → 简体中文"), ReviewRow("费用", "48 字符，计入每天额度")])
        #expect(sent.count == 1)
        let request = try #require(sent.first), form = form(request)
        #expect(request.url?.absoluteString == "https://api.niutrans.com/v2/text/translate" && request.httpMethod == "POST" && request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(Set(form.keys) == ["from", "to", "appId", "srcText", "timestamp", "authStr"])
        #expect(form["from"] == "en" && form["to"] == "zh" && form["appId"] == "demo-app" && form["srcText"] == text && form["authStr"] == signature(form))
        let time = try #require(form["timestamp"].flatMap(Double.init)) / 1000
        #expect(abs(time - before.timeIntervalSince1970) < 60)
        #expect(!request.carries(Self.secret) && !"\(reviewer.asked)".contains(Self.secret) && !"\(reviewer.asked)".contains("demo-app"))
    }
    @Test("源语言自动：回复还写着 auto，就用本机认出的") func automatic() async throws {
        let route = try await add(), text = "Permission denied, please try again later.", log = try start(text, from: nil, on: route)
        #expect(await log.reaches(.detected("en"), .waiting(.confirm)))
        transport.script = .init(text: #"{"from":"auto","to":"zh","tgtText":"权限不足，请稍后再试。"}"#)
        log.run.proceed()
        #expect(await log.reaches(.detected("en"), .waiting(.confirm), .working(.sending), .finished(TranslationOutput(text: "权限不足，请稍后再试。", segments: ["权限不足，请稍后再试。"], from: "en"))))
        #expect(form(try #require(sent.first))["from"] == "auto")
    }
    @Test("超过 5,000 字符：写明多少，不弹确认框，不发；改选一段就能发") func tooLong() async throws {
        let route = try await add(), log = try start(String(repeating: "a", count: 5312), on: route)
        #expect(await log.reaches(.failed(.tooLong(count: 5312, limit: 5000, unit: .characters))))
        #expect(sent.isEmpty && asked.isEmpty)
        let part = try start(String(repeating: "a", count: 5000), on: route)
        #expect(await part.reaches(.waiting(.confirm)))
        part.run.cancel()
    }
    /// 业务错误用哪个 HTTP 状态官方没写，两种都走一遍。
    @Test("每种错误在面板上各写各的，按钮也对；都只发一次", arguments: [200, 400], [
        ("20001", "小牛翻译不接受这个密钥", .editKey), ("10001", "小牛翻译请求太频繁", .retry(asks: true)), ("13001", "额度不足，或没开通文本翻译", .changeService), ("13003", "内容被小牛拦下了", .changeService),
        ("10003", "小牛翻译出错（10003）", .retry(asks: true)), ("13007", "小牛翻译出错（13007）", .retry(asks: true)), ("13008", "小牛翻译出错（13008）", .retry(asks: true)),
    ] as [(String, String, PanelNotice.Button)]) func business(_ status: Int, _ item: (code: String, text: String, button: PanelNotice.Button)) async throws {
        let model = try model("Hello", on: try await add()), stage = FakeStage()
        model.stage = stage
        model.begin()
        #expect(await eventually { model.phase == .waiting(.confirm) })
        transport.script = .init(status: status, text: #"{"errorCode":"\#(item.code)","errorMsg":"\#(Self.secret)"}"#)
        model.press(.send)
        #expect(await eventually { if case .failed = model.phase { true } else { false } })
        #expect(model.notice == PanelNotice(lead: .failure, text: item.text, buttons: [item.button]) && sent.count == 1 && asked.count == 1)
        await model.close()
    }
    @Test("源语言指明了、恰好一门不是中英文：点名是哪种不支持") func unsupported() async throws {
        let route = try await add(), log = try start("Hallo", from: "de", on: route)
        transport.script = .init(status: 400, text: #"{"errorCode":"13007"}"#)
        #expect(await log.reaches(.waiting(.confirm)))
        log.run.proceed()
        #expect(await log.reaches(.waiting(.confirm), .working(.sending), .failed(.unsupported("de"))))
        #expect(PanelCopy.notice(for: .failed(.unsupported("de")), route: kit.directory.routes[0], canUseSystem: false)?.text == "小牛翻译不支持德语")
    }
    @Test("不自动重试；重试要重新确认，时间与签名都是新算的") func retry() async throws {
        let model = try model("Hello", on: try await add()), stage = FakeStage()
        model.stage = stage
        model.begin()
        #expect(await eventually { model.phase == .waiting(.confirm) })
        transport.script = .init(text: #"{"errorCode":"10001"}"#)
        model.press(.send)
        #expect(await eventually { model.phase == .failed(.rateLimited) })
        #expect(sent.count == 1 && asked.count == 1)
        transport.script = .init(text: Self.good)
        model.press(.retry(asks: true))
        #expect(await eventually { model.shown == "你好" })
        #expect(sent.count == 2 && asked.count == 2)
        let first = form(sent[0]), second = form(sent[1])
        #expect(first["srcText"] == second["srcText"] && first["timestamp"] != second["timestamp"] && first["authStr"] != second["authStr"] && second["authStr"] == signature(second))
        await model.close()
    }
    @Test("测试没过：写明是哪一项；密钥不对时红框落在密钥；错误码的两种字段名都认", arguments: ["errorCode", "error_code"], [
        ("20001", .unauthorized, "小牛翻译不接受这个密钥"), ("13001", .rejected("额度不足，或没开通文本翻译"), "额度不足，或没开通文本翻译"),
    ] as [(String, ExternalError, String)]) func rejected(_ field: String, _ item: (code: String, expected: ExternalError, text: String)) async throws {
        let (code, expected, text) = item
        transport.script = .init(text: #"{"\#(field)":"\#(code)"}"#)
        let test = await providers.test(draft)
        #expect(throws: expected) { try test.result.get() }
        #expect(expected.text(service: "小牛翻译", purpose: .translate) == text && ProviderKind.niutrans.field(for: expected) == (expected == .unauthorized ? .secret : nil))
        #expect(transport.requests.count == 1)
    }
}
