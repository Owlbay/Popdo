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
import TranslateYoudao

/// 两家真实适配器放在一起。网络、确认框、偏好、钥匙串是替身。
@MainActor @Suite(.timeLimit(.minutes(1))) struct DeepL与有道 {
    @Test("来回切换：各去各的主机、各用各的密钥，每次都重新确认；一家出错不会改用另一家") func alternate() async throws {
        let kit = TranslateBench(engines: [TranslateAPIComponent.self]), transport = FakeTransport(), reviewer = FakeReviewer()
        let vendors: [any TranslationVendor] = [DeepLVendor(region: "CN"), YoudaoVendor()]
        let providers = kit.bench.addProviders(.translation(.deepL, by: vendors[0]), .translation(.youdao, by: vendors[1]), transport: transport, reviewer: reviewer)
        kit.bench.capabilities.register(.translationVendors) { _ in vendors }
        try kit.bench.runtime.enable(["translate.api"])
        let replies = ["deepl": #"{"translations":[{"detected_source_language":"EN","text":"甲"}]}"#, "youdao": #"{"errorCode":"0","translation":["乙"],"l":"en2zh-CHS"}"#]

        var routes: [String: TranslationRoute] = [:]
        for (kind, key) in [(ProviderKind.deepL, "deepl-secret:fx"), (.youdao, "youdao-secret")] {
            var draft = ProviderDraft(kind, for: .translate)
            if kind.id == "youdao" { draft.values[.account] = "demo-app" }
            draft.secret = Secret(key)
            transport.script = .init(text: try #require(replies[kind.id.rawValue]))
            draft.test = await providers.test(draft)
            routes[kind.id.rawValue] = TranslationRoute(engine: "translate.api", service: try await providers.save(draft).rawValue)
        }
        #expect(kit.directory.routes.map(\.title) == ["DeepL", "有道"] && kit.directory.routes.allSatisfy { $0.state == .ready })

        func send(_ kind: String) async throws -> TranslationEvent? {
            let route = try #require(routes[kind])
            let log = RunLog(try kit.directory.engine(for: route).start(TranslationRequest(segments: ["Hello"], from: "en", to: "zh-Hans", route: route), on: FakeStage()))
            #expect(await log.reaches(.waiting(.confirm)))
            log.run.proceed()
            #expect(await eventually { log.isOver })
            return log.events.last
        }
        for (kind, text) in [("deepl", "甲"), ("youdao", "乙"), ("deepl", "甲"), ("youdao", "乙")] {
            transport.script = .init(text: try #require(replies[kind]))
            #expect(try await send(kind) == .finished(TranslationOutput(text: text, segments: [text], from: "en")))
        }
        transport.script = .init(text: #"{"errorCode":"401"}"#)
        #expect(try await send("youdao") == .failed(.quota(.balance)))

        let sent = transport.requests.dropFirst(2)
        #expect(sent.compactMap { $0.url?.host() } == ["api-free.deepl.com", "openapi.youdao.com", "api-free.deepl.com", "openapi.youdao.com", "openapi.youdao.com"])
        #expect(reviewer.asked.dropFirst(2).map(\.title) == ["发送给 DeepL？", "发送给有道？", "发送给 DeepL？", "发送给有道？", "发送给有道？"])
        for request in sent {
            let isDeepL = request.url?.host() == "api-free.deepl.com", all = "\(request.allHTTPHeaderFields ?? [:]) " + String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(request.value(forHTTPHeaderField: "Authorization") == (isDeepL ? "DeepL-Auth-Key deepl-secret:fx" : nil))
            #expect(!all.contains("youdao-secret") && all.contains("demo-app") != isDeepL && all.contains("deepl-secret") == isDeepL)
        }
    }
}
