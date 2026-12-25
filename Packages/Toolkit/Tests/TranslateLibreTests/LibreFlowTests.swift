import Contracts
import ExternalRequests
import Foundation
import Providers
import Testing
import ToolkitTestSupport
import TranslateAPI
import TranslateCommon
@testable import TranslateLibre
@testable import TranslatePanel
import TranslateTestSupport

/// 适配器接到真实的服务配置、发送边界与面板状态上，看最后发出去的是什么、面板上写什么。网络、确认框、偏好、钥匙串是替身。
@MainActor @Suite(.timeLimit(.minutes(1))) struct LibreTranslate接到出口 {
    private nonisolated static let secret = "demo-secret", good = #"{"translatedText":"你好","detectedLanguage":{"confidence":90,"language":"en"}}"#
    private let kit = TranslateBench(engines: [TranslateAPIComponent.self]), transport = FakeTransport(), reviewer = FakeReviewer(), secrets = MemorySecrets(), providers: ProviderCenter
    init() throws {
        providers = kit.bench.addProviders(.translation(.libreTranslate, by: LibreVendor()), secrets: secrets, transport: transport, reviewer: reviewer)
        kit.bench.capabilities.register(.translationVendors) { _ in [LibreVendor()] }
        try kit.bench.runtime.enable(["translate.api"])
        transport.script = .init(text: Self.good)
    }
    private func draft(_ address: String = "http://localhost:5001", key: String? = nil) -> ProviderDraft {
        var draft = ProviderDraft(.libreTranslate, for: .translate)
        draft.values[.address] = address; draft.secret = key.map(Secret.init)
        return draft
    }
    /// 添加并测试通过，之后只看业务请求。
    private func add(_ address: String = "http://localhost:5001", key: String? = nil) async throws -> TranslationRoute {
        var draft = draft(address, key: key)
        draft.test = await providers.test(draft)
        return TranslationRoute(engine: "translate.api", service: try await providers.save(draft).rawValue)
    }
    private var sent: [URLRequest] { Array(transport.requests.dropFirst()) }
    private var asked: [RequestSummary] { Array(reviewer.asked.dropFirst()) }
    private func open(_ text: String, on route: TranslationRoute) throws -> PanelModel {
        kit.preference.preferred = .service(try #require(route.service))
        let owner = Owner(component: "translate.panel", ledger: kit.bench.ledger)
        let model = PanelModel(.text(text), target: "zh-Hans", tools: .init(owner: owner, directory: kit.directory, preference: kit.preference, clipboard: kit.clipboard, handoff: kit.handoff,
                                                                            reveal: kit.bench.fakes.reveal.service(for: owner)))
        return model
    }
    private func body(_ request: URLRequest) -> String { String(decoding: request.httpBody ?? Data(), as: UTF8.self) }

    @Test("地址必填、密钥选填；没有密钥也能测试通过，请求里没有 api_key，不碰钥匙串") func sample() async throws {
        #expect(ProviderKind.libreTranslate.fields.map(\.title) == ["地址", "密钥"] && ProviderKind.libreTranslate.fields.map(\.isRequired) == [true, false])
        #expect(providers.problems(in: draft()).isEmpty && providers.problems(in: draft("")) == [.address: "要填地址"])
        let route = try await add()
        #expect(reviewer.asked.map(\.title) == ["测试 LibreTranslate？"] && reviewer.asked[0].content == .text("Hello, world."))
        #expect(reviewer.asked[0].rows == [ReviewRow("地址", "localhost:5001，可能再转发到别处"), ReviewRow("费用", "由这台服务器决定")])
        #expect(transport.requests.map(body) == ["q=Hello%2C%20world.&source=en&target=zh&format=text"])
        #expect(secrets.items.isEmpty && secrets.reads == 0 && kit.directory.routes == [RouteInfo(id: route, title: "LibreTranslate", symbol: "server.rack", isExternal: true)])
    }
    @Test("没有密钥也能翻译：确认之后恰好一次请求，各行都在一个 q 里") func send() async throws {
        let text = "Login failed: incorrect password\nA & B = 50%+ 👍", model = try open(text, on: await add())
        let stage = FakeStage()
        model.stage = stage
        model.begin()
        #expect(await eventually { model.phase == .waiting(.confirm) })
        #expect(sent.isEmpty)
        model.press(.send)
        #expect(await eventually { model.shown == "你好" })
        #expect(asked.map(\.title) == ["发送给 LibreTranslate？"] && asked[0].content == .text(text))
        #expect(asked[0].rows == [ReviewRow("地址", "localhost:5001，可能再转发到别处"), ReviewRow("语言", "英语（自动） → 简体中文"), ReviewRow("费用", "由这台服务器决定")])
        let request = try #require(sent.first)
        #expect(sent.count == 1 && request.url?.absoluteString == "http://localhost:5001/translate" && request.httpMethod == "POST" && request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(body(request) == "q=Login%20failed%3A%20incorrect%20password%0AA%20%26%20B%20%3D%2050%25%2B%20%F0%9F%91%8D&source=auto&target=zh&format=text")
        await model.close()
    }
    @Test("填了密钥就追加在表单最后，别处都没有；地址带路径时接在后面", arguments: ["https://mt.example.invalid/libre", "https://mt.example.invalid/libre/"]) func key(_ address: String) async throws {
        let model = try open("Hello", on: await add(address, key: Self.secret))
        let stage = FakeStage()
        model.stage = stage
        model.begin()
        #expect(await eventually { model.phase == .waiting(.confirm) })
        model.press(.send)
        #expect(await eventually { model.shown == "你好" })
        let request = try #require(sent.first)
        #expect(sent.count == 1 && request.url?.absoluteString == "https://mt.example.invalid/libre/translate" && body(request).hasSuffix("&target=zh&format=text&api_key=demo-secret"))
        #expect(!"\(request.allHTTPHeaderFields ?? [:])".contains(Self.secret) && !"\(reviewer.asked)".contains(Self.secret))
        await model.close()
    }
    @Test("不加密的地址只许是本机", arguments: ["http://192.168.1.8:5001", "http://mt.example.invalid", "http://127.0.0.1.example.invalid:5001"]) func insecure(_ address: String) async {
        #expect(providers.problems(in: draft(address)) == [.address: "不是本机地址，要用 https"])
        await #expect(throws: ActionError.self) { try await providers.save(draft(address)) }
        let test = await providers.test(draft(address))
        #expect(throws: ExternalError.insecureAddress) { try test.result.get() }
        #expect(transport.requests.isEmpty && reviewer.asked.isEmpty)
    }
    @Test("本机地址的几种写法都能用", arguments: ["http://127.0.0.1:5001", "http://[::1]:5001", "https://mt.example.invalid"]) func addresses(_ address: String) { #expect(providers.problems(in: draft(address)).isEmpty) }

    private nonisolated static let retry = PanelNotice.Button.retry(asks: true)
    @Test("规格表里的每种错，从发出到面板上的字；都只发一次，它那句英文不出现", arguments: [
        (403, "Invalid API key", "LibreTranslate 不接受这个密钥", .editKey),
        (400, "Visit https://example.invalid to get an API key", "LibreTranslate 不接受这个密钥", .editKey),
        (400, "Please contact the server operator to get an API key", "LibreTranslate 不接受这个密钥", .editKey),
        (403, "Too many request limits violations", "LibreTranslate 请求太频繁", retry),
        (403, "Something else", "账户没开通文本翻译", .changeService),
        (429, "Slowdown: 20 per 1 minute", "LibreTranslate 请求太频繁", retry),
        (400, "Invalid request: request (5312) exceeds text limit (5000)", "5,312 / 5,000 字符", .pickPart),
        (400, "Invalid request: request exceeds text limit", "LibreTranslate 出错（400）", retry),
        (400, "zh is not supported", "LibreTranslate 不支持简体中文", .changeService),
        (400, "Chinese (zh) is not available as a target language from English (en)", "LibreTranslate 不支持简体中文", .changeService),
        (400, "fr is not supported", "LibreTranslate 出错（400）", retry),
        (400, "Invalid request: missing q parameter", "LibreTranslate 出错（400）", retry),
        (500, "Cannot translate text", "LibreTranslate 出错（500）", retry),
        (200, "no translation", "看不懂 LibreTranslate 的回复", retry),
    ] as [(Int, String, String, PanelNotice.Button)]) func failures(_ status: Int, _ error: String, _ text: String, _ button: PanelNotice.Button) async throws {
        let model = try open("Hello, world.", on: await add())
        let stage = FakeStage()
        model.stage = stage
        model.begin()
        #expect(await eventually { model.phase == .waiting(.confirm) })
        transport.script = .init(status: status, text: String(decoding: try JSONEncoder().encode(["error": error]), as: UTF8.self))
        model.press(.send)
        #expect(await eventually { if case .failed = model.phase { true } else { false } })
        #expect(model.notice == PanelNotice(lead: .failure, text: text, buttons: [button]) && sent.count == 1 && asked.count == 1)
        await model.close()
    }
    @Test("测试时要密钥却没填、密钥不对：红框落在密钥一格", arguments: [(400, "Visit https://example.invalid to get an API key", nil), (403, "Invalid API key", secret)] as [(Int, String, String?)])
    func rejected(_ status: Int, _ error: String, _ key: String?) async throws {
        transport.script = .init(status: status, text: String(decoding: try JSONEncoder().encode(["error": error]), as: UTF8.self))
        let test = await providers.test(draft(key: key))
        #expect(throws: ExternalError.unauthorized) { try test.result.get() }
        #expect(ProviderKind.libreTranslate.field(for: .unauthorized) == .secret && transport.requests.count == 1)
    }
}
