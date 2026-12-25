import Contracts
import ExternalRequests
import Foundation
import Providers
import Testing
import ToolkitTestSupport
import TranslateAPI
import TranslateAzure
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

/// 适配器接到真实的服务配置、发送边界与面板状态上，看最后发出去的是什么。网络、确认框、偏好、钥匙串是替身。
@MainActor @Suite(.timeLimit(.minutes(1))) struct 微软接到出口 {
    private static let secret = "demo-secret", good = #"{"value":[{"detectedLanguage":{"language":"en","score":1},"translations":[{"text":"你好","language":"zh-Hans"}]}]}"#
    private static let host = "api.cognitive.microsofttranslator.com"
    private let kit = TranslateBench(engines: [TranslateAPIComponent.self]), transport = FakeTransport(), reviewer = FakeReviewer(), providers: ProviderCenter
    init() throws {
        let vendor = AzureVendor(systemRegion: "CN")
        providers = kit.bench.addProviders(.translation(.azure, by: vendor), transport: transport, reviewer: reviewer)
        kit.bench.capabilities.register(.translationVendors) { _ in [vendor] }
        try kit.bench.runtime.enable(["translate.api"])
        transport.script = .init(text: Self.good)
    }
    private func draft(region: String? = nil) -> ProviderDraft {
        var draft = ProviderDraft(.azure, for: .translate)
        draft.secret = Secret(Self.secret)
        if let region { draft.values[.region] = region }
        return draft
    }
    /// 添加并测试通过，之后只看业务请求。
    private func add(region: String? = nil) async throws -> TranslationRoute {
        var draft = draft(region: region)
        draft.test = await providers.test(draft)
        return TranslationRoute(engine: "translate.api", service: try await providers.save(draft).rawValue)
    }
    private var sent: [URLRequest] { Array(transport.requests.dropFirst()) }
    private func start(_ segments: [String], from: LanguageID? = "en", on route: TranslationRoute) throws -> RunLog {
        RunLog(try kit.directory.engine(for: route).start(TranslationRequest(segments: segments, from: from, to: "zh-Hans", route: route), on: FakeStage()))
    }
    private func panel(_ text: String, on route: TranslationRoute, until phase: PanelPhase = .waiting(.confirm)) async throws -> PanelModel {
        kit.preference.preferred = .service(try #require(route.service))
        let owner = Owner(component: "translate.panel", ledger: kit.bench.ledger)
        let model = PanelModel(.text(text), target: "zh-Hans", tools: .init(owner: owner, directory: kit.directory, preference: kit.preference, clipboard: kit.clipboard, handoff: kit.handoff,
                                                                            reveal: kit.bench.fakes.reveal.service(for: owner)))
        model.stage = FakeStage()
        model.begin()
        #expect(await eventually { model.phase == phase })
        return model
    }

    @Test("表单只有密钥与选填的区域；测试只发样句；路线带出处") func sample() async throws {
        #expect(ProviderKind.azure.fields.map(\.title) == ["密钥", "区域"] && providers.problems(in: draft()).isEmpty)
        let route = try await add()
        #expect(reviewer.asked.map(\.title) == ["测试微软翻译？"] && reviewer.asked[0].content == .text("Hello, world."))
        #expect(reviewer.asked[0].rows == [ReviewRow("地址", Self.host), ReviewRow("费用", "13 字符，F0 档免费，其他档按量计费")])
        #expect(transport.requests.count == 1 && kit.directory.routes == [RouteInfo(id: route, title: "微软翻译", symbol: "server.rack", isExternal: true, credit: AzureVendor().credit)])
        #expect(AzureVendor().credit == VendorCredit(text: "由微软机器翻译", link: URL(string: "https://www.microsoft.com/translator/")))
    }
    @Test("确认之后恰好一次请求；区域头填了才带，密钥只在头里", arguments: [(nil, nil), ("  eastasia ", "eastasia")] as [(String?, String?)])
    func send(_ region: String?, _ header: String?) async throws {
        let route = try await add(region: region), log = try start(["Hello"], on: route)
        #expect(await log.reaches(.waiting(.confirm)))
        #expect(sent.isEmpty)
        log.run.proceed()
        #expect(await log.reaches(.waiting(.confirm), .working(.sending), .finished(TranslationOutput(text: "你好", segments: ["你好"], from: "en"))))
        #expect(reviewer.asked.last?.title == "发送给微软翻译？")
        #expect(reviewer.asked.last?.rows == [ReviewRow("地址", Self.host), ReviewRow("语言", "英语 → 简体中文"), ReviewRow("费用", "5 字符，F0 档免费，其他档按量计费")])
        #expect(sent.count == 1)
        let request = try #require(sent.first)
        #expect(request.url?.absoluteString == "https://\(Self.host)/translate?api-version=2026-06-06" && request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Ocp-Apim-Subscription-Key") == Self.secret && request.value(forHTTPHeaderField: "Ocp-Apim-Subscription-Region") == header)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self) == #"{"inputs":[{"language":"en","targets":[{"language":"zh-Hans"}],"text":"Hello"}]}"#)
        #expect(!"\(reviewer.asked)".contains(Self.secret))
    }

    struct Case: Sendable, CustomTestStringConvertible {
        var code: Int, failure: TranslationFailure, text: String, button: PanelNotice.Button, from: LanguageID?
        var testDescription: String { "\(code) \(from ?? "自动")" }
        init(_ code: Int, _ failure: TranslationFailure, _ text: String, _ button: PanelNotice.Button, from: LanguageID? = nil) {
            self.code = code; self.failure = failure; self.text = text; self.button = button; self.from = from
        }
    }
    nonisolated private static let cases = [
        Case(401000, .refused("密钥或区域不对", .setUp), "密钥或区域不对", .setUp),
        Case(401015, .refused("这是语音服务的密钥", .setUp), "这是语音服务的密钥", .setUp),
        Case(403000, .forbidden, "账户没开通文本翻译", .changeService),
        Case(403001, .quota(.monthly), "微软翻译额度用完了", .changeService),
        Case(429000, .rateLimited, "微软翻译请求太频繁", .retry(asks: true)),
        Case(429001, .rateLimited, "微软翻译请求太频繁", .retry(asks: true)),
        Case(429002, .rateLimited, "微软翻译请求太频繁", .retry(asks: true)),
        // 原文没超过上限：只报错误码。
        Case(400050, .server(400050), "微软翻译出错（400050）", .retry(asks: true)),
        Case(400072, .server(400072), "微软翻译出错（400072）", .retry(asks: true)),
        Case(400077, .server(400077), "微软翻译出错（400077）", .retry(asks: true)),
        Case(400019, .unsupported("zh-Hans"), "微软翻译不支持简体中文", .changeService),
        // 它说的是源语言；自动检测时没有可指的那一门。
        Case(400035, .unsupported("en"), "微软翻译不支持英语", .changeService, from: "en"),
        Case(400035, .server(400035), "微软翻译出错（400035）", .retry(asks: true)),
        Case(400036, .unsupported("zh-Hans"), "微软翻译不支持简体中文", .changeService),
        Case(400000, .server(400000), "微软翻译出错（400000）", .retry(asks: true)),
        Case(500000, .server(500000), "微软翻译出错（500000）", .retry(asks: true)),
    ]
    @Test("每个错误码从引擎整路走到面板，各只发一次", arguments: cases) func business(_ item: Case) async throws {
        let route = try await add()
        transport.script = .init(status: item.code / 1000, text: #"{"error":{"code":\#(item.code),"message":"echo demo-secret"}}"#)
        let model = try await panel("Hello", on: route)
        if let from = item.from {
            model.setSource(from)
            #expect(await eventually { model.phase == .waiting(.confirm) })
        }
        model.press(.send)
        #expect(await eventually { model.phase == .failed(item.failure) })
        #expect(model.notice == PanelNotice(lead: .failure, text: item.text, buttons: [item.button]))
        #expect(sent.count == 1 && reviewer.asked.count == 2)
        await model.close()
    }
    @Test("回复段数对不上：看不懂，不拼凑") func mismatch() async throws {
        let route = try await add(), log = try start(["Hello", "World"], on: route)
        #expect(await log.reaches(.waiting(.confirm)))
        log.run.proceed()
        #expect(await log.reaches(.waiting(.confirm), .working(.sending), .failed(.badReply)))
        #expect(sent.count == 1)
    }
    @Test("超过 50,000 字符：写明多少，不弹确认框，不发") func tooLong() async throws {
        let route = try await add(), log = try start([String(repeating: "a", count: 50_001)], on: route)
        #expect(await log.reaches(.failed(.tooLong(count: 50_001, limit: 50_000, unit: .characters))))
        #expect(sent.isEmpty && reviewer.asked.count == 1)
    }
    @Test("超过上限时面板写明字数；不弹确认框，不发") func tooLongOnPanel() async throws {
        let failure = TranslationFailure.tooLong(count: 50_001, limit: 50_000, unit: .characters)
        let model = try await panel(String(repeating: "a", count: 50_001), on: try await add(), until: .failed(failure))
        #expect(model.notice == PanelNotice(lead: .failure, text: "50,001 / 50,000 字符", buttons: [.pickPart]))
        #expect(sent.isEmpty && reviewer.asked.count == 1)
        await model.close()
    }
    @Test("测试没过：写明是哪一项；对方一时故障按 HTTP 状态报", arguments: [
        (401000, ExternalError.rejected("密钥或区域不对")), (401015, .rejected("这是语音服务的密钥")), (403000, .forbidden), (403001, .quotaExceeded), (429000, .rateLimited), (503000, .server(503)),
    ] as [(Int, ExternalError)]) func rejected(_ code: Int, _ expected: ExternalError) async {
        transport.script = .init(status: code / 1000, text: #"{"error":{"code":\#(code),"message":"demo-secret"}}"#)
        let test = await providers.test(draft())
        #expect(throws: expected) { try test.result.get() }
        #expect(!expected.text(service: "微软翻译", purpose: .translate).contains(Self.secret) && transport.requests.count == 1)
    }
}
