import Contracts
import ExternalRequests
import Foundation
import Providers
import Testing
import ToolkitTestSupport
import TranslateAPI
import TranslateCommon
import TranslateGoogle
@testable import TranslatePanel
import TranslateTestSupport

/// 适配器接到真实的服务配置、发送边界与面板状态上，看最后发出去的和写给用户的。网络、确认框、偏好、钥匙串是替身，回复都是合成的。
@MainActor @Suite(.timeLimit(.minutes(1))) struct 谷歌接到出口 {
    private static let secret = "demo-secret", good = #"{"data":{"translations":[{"translatedText":"你好","detectedSourceLanguage":"en"}]}}"#
    private let kit = TranslateBench(engines: [TranslateAPIComponent.self]), transport = FakeTransport(), reviewer = FakeReviewer(), providers: ProviderCenter
    init() throws {
        providers = kit.bench.addProviders(.translation(.google, by: GoogleVendor()), transport: transport, reviewer: reviewer)
        kit.bench.capabilities.register(.translationVendors) { _ in [GoogleVendor()] }
        try kit.bench.runtime.enable(["translate.api"])
        transport.script = .init(text: Self.good)
    }
    private var draft: ProviderDraft {
        var draft = ProviderDraft(.google, for: .translate)
        draft.secret = Secret(Self.secret)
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
    /// 面板停在待发送。
    private func panel(_ text: String, from: LanguageID? = nil, on route: TranslationRoute) async throws -> PanelModel {
        kit.preference.preferred = .service(try #require(route.service))
        let owner = Owner(component: "translate.panel", ledger: kit.bench.ledger)
        let model = PanelModel(.text(text), target: "zh-Hans", tools: .init(owner: owner, directory: kit.directory, preference: kit.preference, clipboard: kit.clipboard, handoff: kit.handoff,
                                                                           reveal: kit.bench.fakes.reveal.service(for: owner)))
        model.stage = stage
        model.setSource(from)
        model.begin()
        return model
    }
    private let stage = FakeStage()

    @Test("表单只有密钥；测试只发样句，恰好一次") func sample() async throws {
        #expect(ProviderKind.google.fields.map(\.title) == ["密钥"] && providers.problems(in: draft).isEmpty)
        let route = try await add()
        #expect(reviewer.asked.map(\.title) == ["测试谷歌翻译？"] && reviewer.asked[0].content == .text("Hello, world."))
        #expect(reviewer.asked[0].rows == [ReviewRow("地址", "translation.googleapis.com"), ReviewRow("费用", "13 字符，每月超出 50 万会扣费")])
        #expect(transport.requests.count == 1 && kit.directory.routes == [RouteInfo(id: route, title: "谷歌翻译", symbol: "server.rack", isExternal: true, credit: GoogleVendor().credit)])
    }
    @Test("确认之后恰好一次请求；密钥只在请求头；符号来回都是原样") func send() async throws {
        let route = try await add(), text = "a & b < c\nsay \"hi\""
        transport.script = .init(text: #"{"data":{"translations":[{"translatedText":"甲 & 乙 < 丙"},{"translatedText":"说\"嗨\""}]}}"#)
        let model = try await panel(text, from: "en", on: route)
        #expect(await eventually { model.phase == .waiting(.confirm) })
        #expect(sent.isEmpty)
        model.press(.send)
        #expect(await eventually { model.shown == "甲 & 乙 < 丙\n说\"嗨\"" })
        #expect(asked.map(\.title) == ["发送给谷歌翻译？"] && asked[0].content == .text(text))
        #expect(asked[0].rows == [ReviewRow("地址", "translation.googleapis.com"), ReviewRow("语言", "英语 → 简体中文"), ReviewRow("费用", "17 字符，每月超出 50 万会扣费")])
        #expect(sent.count == 1)
        let request = try #require(sent.first)
        #expect(request.url?.absoluteString == "https://translation.googleapis.com/language/translate/v2" && request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == Self.secret && request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self) == #"{"format":"text","q":["a & b < c","say \"hi\""],"source":"en","target":"zh-CN"}"#)
        #expect(!request.carries(Self.secret) && !"\(reviewer.asked)".contains(Self.secret))
        await model.close()
    }

    struct Case: Sendable, CustomTestStringConvertible {
        var status: Int, message = "x", reason: String? = nil, from: LanguageID? = nil, text: String, button: PanelNotice.Button
        var testDescription: String { "\(status) \(reason ?? message) → \(text)" }
        /// 有理由的照新格式，没有的照老格式：没有 `details`，也没有 `status`。厂商的话里故意带上密钥。
        var reply: String {
            let rest = reason.map { #","status":"X","details":[{"@type":"type.googleapis.com/google.rpc.Help"},{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"\#($0)","domain":"googleapis.com"}]"# } ?? ""
            return #"{"error":{"code":\#(status),"message":"\#(message) demo-secret"\#(rest)}}"#
        }
    }
    nonisolated static let cases = [
        Case(status: 400, reason: "API_KEY_INVALID", text: "谷歌翻译不接受这个密钥", button: .editKey),
        Case(status: 403, text: "账户没开通文本翻译", button: .changeService),
        Case(status: 403, reason: "API_KEY_IP_ADDRESS_BLOCKED", text: "账户没开通文本翻译", button: .changeService),
        Case(status: 429, text: "谷歌翻译请求太频繁", button: .retry(asks: true)),
        Case(status: 403, reason: "RATE_LIMIT_EXCEEDED", text: "谷歌翻译请求太频繁", button: .retry(asks: true)),
        Case(status: 403, message: "User Rate Limit Exceeded", text: "谷歌翻译请求太频繁", button: .retry(asks: true)),
        Case(status: 403, message: "Daily Limit Exceeded", text: "到了你设的每日上限", button: .setUp),
        Case(status: 403, message: "Daily Limit Exceeded", reason: "RATE_LIMIT_EXCEEDED", text: "到了你设的每日上限", button: .setUp),
        Case(status: 403, reason: "SERVICE_DISABLED", text: "没开启 Cloud Translation", button: .setUp),
        Case(status: 403, reason: "BILLING_DISABLED", text: "结算账号没开或已关闭", button: .setUp),
        Case(status: 403, reason: "API_KEY_SERVICE_BLOCKED", text: "这个密钥不许用于翻译", button: .setUp),
        Case(status: 400, text: "谷歌翻译出错（400）", button: .retry(asks: true)),
        Case(status: 500, text: "认不出语言", button: .pickSource),
        Case(status: 500, from: "en", text: "谷歌翻译出错（500）", button: .retry(asks: true)),
        Case(status: 503, text: "谷歌翻译出错（503）", button: .retry(asks: true)),
    ]
    @Test("每种错误在面板上写什么、给哪个按钮；只发一次，写出来的不带密钥", arguments: cases) func failures(_ item: Case) async throws {
        let model = try await panel("Hello", from: item.from, on: try await add())
        #expect(await eventually { model.phase == .waiting(.confirm) })
        transport.script = .init(status: item.status, text: item.reply)
        model.press(.send)
        #expect(await eventually { if case .failed = model.phase { true } else { false } })
        #expect(model.notice?.text == item.text && model.notice?.buttons == [item.button])
        #expect(sent.count == 1 && asked.count == 1 && !"\(model.phase)\(String(describing: model.notice))".contains(Self.secret))
        await model.close()
    }
    @Test("段数对不上：看不懂，不拼凑") func mismatch() async throws {
        let model = try await panel("Hello\nWorld", on: try await add())
        #expect(await eventually { model.phase == .waiting(.confirm) })
        model.press(.send)
        #expect(await eventually { model.phase == .failed(.badReply) })
        #expect(model.notice?.text == "看不懂谷歌翻译的回复" && model.shown == nil && sent.count == 1)
        await model.close()
    }
    @Test("超过上限：写明多少，不弹确认框，不发", arguments: [
        (String(repeating: "a\n", count: 129), "129 / 128 段"), (String(repeating: "a", count: 100_000), "101 / 100 KB"),
    ]) func tooLong(_ text: String, _ notice: String) async throws {
        let model = try await panel(text, from: "en", on: try await add())
        #expect(await eventually { model.notice?.text == notice })
        #expect(model.notice?.buttons == [.pickPart] && sent.isEmpty && asked.isEmpty)
        await model.close()
    }
    @Test("测试时没过：表单写明原因；对方一时故障不撤「已验证」", arguments: [
        (400, #"{"error":{"details":[{"reason":"API_KEY_INVALID"}]}}"#, .unauthorized, "谷歌翻译不接受这个密钥"),
        (403, #"{"error":{"details":[{"reason":"SERVICE_DISABLED"}]}}"#, .rejected("没开启 Cloud Translation"), "没开启 Cloud Translation"),
        (403, #"{"error":{"message":"Daily Limit Exceeded"}}"#, .rejected("到了你设的每日上限"), "到了你设的每日上限"),
        (500, "", .server(500), "谷歌翻译出错（500）"),
    ] as [(Int, String, ExternalError, String)]) func rejected(_ status: Int, _ reply: String, _ expected: ExternalError, _ text: String) async throws {
        let route = try await add(), service = try #require(route.service)
        transport.script = .init(status: status, text: reply)
        let test = await providers.test(try #require(providers.draft(of: ServiceID(service))))
        #expect(throws: expected) { try test.result.get() }
        #expect(expected.text(service: "谷歌翻译", purpose: .translate) == text && sent.count == 1)
        if status == 500 { #expect(kit.directory.routes.map(\.state) == [.ready]) }
    }
}
