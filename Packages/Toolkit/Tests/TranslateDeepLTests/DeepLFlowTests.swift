import Contracts
import ExternalRequests
import Foundation
import Providers
import Testing
import ToolkitTestSupport
import TranslateAPI
import TranslateCommon
import TranslateDeepL
import TranslateTestSupport

/// 适配器接到真实的服务配置与发送边界上，看最后发出去的是什么。网络、确认框、偏好、钥匙串是替身。
@MainActor @Suite(.timeLimit(.minutes(1))) struct DeepL接到出口 {
    private let kit = TranslateBench(engines: [TranslateAPIComponent.self]), transport = FakeTransport(), reviewer = FakeReviewer(), providers: ProviderCenter
    init() throws {
        let vendor = DeepLVendor(region: "CN")
        providers = kit.bench.addProviders(.translation(.deepL, by: vendor), transport: transport, reviewer: reviewer)
        kit.bench.capabilities.register(.translationVendors) { _ in [vendor] }
        try kit.bench.runtime.enable(["translate.api"])
        transport.script = .init(text: #"{"translations":[{"detected_source_language":"EN","text":"你好"}]}"#)
    }
    private func draft(_ plan: String, _ key: String) throws -> ProviderDraft {
        var draft = ProviderDraft(.deepL, for: .translate)
        draft.values[.address] = try #require(ProviderKind.deepL.fields[0].options.first { $0.title == plan }?.value)
        draft.secret = Secret(key)
        return draft
    }

    @Test("套餐决定主机；不要求模型名；测试通过后翻译，恰好一次请求", arguments: [
        ("Free", "demo:fx", "api-free.deepl.com", "计入免费额度"), ("Free", "demo", "api-free.deepl.com", "计入免费额度"), ("Pro", "demo", "api.deepl.com", "按用量计费"),
    ]) func send(_ plan: String, _ key: String, _ host: String, _ fee: String) async throws {
        var draft = try draft(plan, key)
        #expect(providers.problems(in: draft).isEmpty)
        draft.test = await providers.test(draft)
        let id = try await providers.save(draft), route = TranslationRoute(engine: "translate.api", service: id.rawValue)
        #expect(reviewer.asked.first?.title == "测试 DeepL？" && reviewer.asked.first?.rows == [ReviewRow("地址", host), ReviewRow("费用", "13 字符，\(fee)")])
        #expect(kit.directory.routes == [RouteInfo(id: route, title: "DeepL", symbol: "server.rack", isExternal: true)] && transport.requests.count == 1)

        let log = RunLog(try kit.directory.engine(for: route).start(TranslationRequest(segments: ["Hello"], from: "en", to: "zh-Hans", route: route), on: FakeStage()))
        #expect(await log.reaches(.waiting(.confirm)))
        #expect(transport.requests.count == 1)
        log.run.proceed()
        #expect(await log.reaches(.waiting(.confirm), .working(.sending), .finished(TranslationOutput(text: "你好", segments: ["你好"], from: "en"))))
        #expect(reviewer.asked.last?.title == "发送给 DeepL？" && reviewer.asked.last?.rows == [ReviewRow("地址", host), ReviewRow("语言", "英语 → 简体中文"), ReviewRow("费用", "5 字符，\(fee)")])
        let request = try #require(transport.requests.last)
        #expect(transport.requests.count == 2 && request.url?.absoluteString == "https://\(host)/v2/translate" && request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "DeepL-Auth-Key \(key)" && request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self) == #"{"source_lang":"EN","target_lang":"ZH-HANS","text":["Hello"]}"#)
    }
    @Test("免费密钥选了 Pro：两个主机都没有请求，写明对不上的是哪一项") func mismatch() async throws {
        let test = await providers.test(try draft("Pro", "demo:fx"))
        #expect(throws: ExternalError.rejected("密钥是 Free 的，套餐选了 Pro")) { try test.result.get() }
        #expect(transport.requests.isEmpty)
    }
    @Test("选了 Free、密钥不带 :fx 被拒：说密钥无效，只发一次，不去试 Pro 的主机") func refused() async throws {
        transport.script = .init(status: 403)
        let test = await providers.test(try draft("Free", "demo"))
        #expect(throws: ExternalError.unauthorized) { try test.result.get() }
        #expect(transport.requests.map { $0.url?.host() } == ["api-free.deepl.com"])
    }
    @Test("放行过的原文 DeepL 仍嫌太大：只说出错，不写成没超的「1 / 128 KB」") func tooLarge() async throws {
        var draft = try draft("Free", "demo:fx")
        draft.test = await providers.test(draft)
        let id = try await providers.save(draft), route = TranslationRoute(engine: "translate.api", service: id.rawValue)
        transport.script = .init(status: 413)
        let log = RunLog(try kit.directory.engine(for: route).start(TranslationRequest(segments: ["Hello"], from: "en", to: "zh-Hans", route: route), on: FakeStage()))
        #expect(await log.reaches(.waiting(.confirm)))
        log.run.proceed()
        #expect(await log.reaches(.waiting(.confirm), .working(.sending), .failed(.server(413))))
        #expect(transport.requests.count == 2)
    }
    @Test("HTTP 402 说余额不足，不写成「出错（402）」；测试时遇到，原来的「已验证」留着") func balance() async throws {
        var draft = try draft("Free", "demo:fx")
        draft.test = await providers.test(draft)
        let id = try await providers.save(draft), route = TranslationRoute(engine: "translate.api", service: id.rawValue)
        transport.script = .init(status: 402)
        let log = RunLog(try kit.directory.engine(for: route).start(TranslationRequest(segments: ["Hello"], from: "en", to: "zh-Hans", route: route), on: FakeStage()))
        #expect(await log.reaches(.waiting(.confirm)))
        log.run.proceed()
        #expect(await log.reaches(.waiting(.confirm), .working(.sending), .failed(.quota(.balance))))
        let test = await providers.test(try #require(providers.draft(of: id)))
        #expect(throws: ExternalError.insufficientBalance) { try test.result.get() }
        #expect(kit.directory.routes.map(\.state) == [.ready] && transport.requests.count == 3)
    }
    @Test("密钥不对：红框落在密钥格，之后不再拿它去试") func badKey() async throws {
        transport.script = .init(status: 403, text: #"{"message":"Forbidden"}"#)
        var draft = try draft("Free", "demo:fx")
        draft.test = await providers.test(draft)
        #expect(throws: ExternalError.unauthorized) { try draft.test?.result.get() }
        #expect(ProviderKind.deepL.field(for: .unauthorized) == .secret)
        let id = try await providers.save(draft), route = TranslationRoute(engine: "translate.api", service: id.rawValue)
        let log = RunLog(try kit.directory.engine(for: route).start(TranslationRequest(segments: ["Hello"], from: "en", to: "zh-Hans", route: route), on: FakeStage()))
        #expect(await log.reaches(.failed(.badKey)))
        #expect(transport.requests.count == 1 && reviewer.asked.count == 1)
    }
}
