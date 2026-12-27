import Contracts
import ExternalRequests
import Foundation
import Providers
import Testing
import ToolkitTestSupport
import TranslateAPI
import TranslateAzure
import TranslateCommon
import TranslateDeepL
import TranslateGoogle
import TranslateLibre
import TranslateModel
import TranslateNiu
import TranslateTestSupport
import TranslateYoudao

/// 界面语言只管给人看的字，发出去的东西不能跟着变。每一家都经真的引擎与发送边界走一遍，比最后那份正文；网络、确认框、偏好、钥匙串是替身。
@MainActor @Suite(.timeLimit(.minutes(2))) struct 发出去的正文 {
    private struct Case {
        var kind: ProviderKind, vendor: (any TranslationVendor)?, reply: String, values: [ProviderField.ID: String] = [:]
        /// 依次是测试的样句、指明了源语言的、源语言自动的。模型测试时先试分段返回，这里的替身不会，之后就不再要求。
        var bodies: [String]
    }
    private static let cases = [
        Case(kind: .deepL, vendor: DeepLVendor(region: "CN"), reply: #"{"translations":[{"text":"甲"}]}"#, bodies: [
            #"{"source_lang":"EN","target_lang":"ZH-HANS","text":["Hello, world."]}"#,
            #"{"source_lang":"EN","target_lang":"ZH-HANS","text":["Login failed: incorrect password"]}"#,
            #"{"target_lang":"ZH-HANS","text":["Login failed: incorrect password"]}"#,
        ]),
        Case(kind: .youdao, vendor: YoudaoVendor(), reply: #"{"errorCode":"0","translation":["甲"]}"#, values: [.account: "demo-app"], bodies: [
            "q=Hello%2C%20world.&from=en&to=zh-CHS&strict=true&appKey=demo-app&salt=&curtime=&signType=v3&sign=",
            "q=Login%20failed%3A%20incorrect%20password&from=en&to=zh-CHS&strict=true&appKey=demo-app&salt=&curtime=&signType=v3&sign=",
            "q=Login%20failed%3A%20incorrect%20password&from=auto&to=zh-CHS&strict=true&appKey=demo-app&salt=&curtime=&signType=v3&sign=",
        ]),
        Case(kind: .google, vendor: GoogleVendor(), reply: #"{"data":{"translations":[{"translatedText":"甲"}]}}"#, bodies: [
            #"{"format":"text","q":["Hello, world."],"source":"en","target":"zh-CN"}"#,
            #"{"format":"text","q":["Login failed: incorrect password"],"source":"en","target":"zh-CN"}"#,
            #"{"format":"text","q":["Login failed: incorrect password"],"target":"zh-CN"}"#,
        ]),
        Case(kind: .azure, vendor: AzureVendor(systemRegion: "CN"), reply: #"{"value":[{"translations":[{"text":"甲"}]}]}"#, bodies: [
            #"{"inputs":[{"language":"en","targets":[{"language":"zh-Hans"}],"text":"Hello, world."}]}"#,
            #"{"inputs":[{"language":"en","targets":[{"language":"zh-Hans"}],"text":"Login failed: incorrect password"}]}"#,
            #"{"inputs":[{"targets":[{"language":"zh-Hans"}],"text":"Login failed: incorrect password"}]}"#,
        ]),
        Case(kind: .niutrans, vendor: NiuVendor(), reply: #"{"tgtText":"甲"}"#, values: [.account: "demo-app"], bodies: [
            "from=en&to=zh&appId=demo-app&srcText=Hello%2C%20world.&timestamp=&authStr=",
            "from=en&to=zh&appId=demo-app&srcText=Login%20failed%3A%20incorrect%20password&timestamp=&authStr=",
            "from=auto&to=zh&appId=demo-app&srcText=Login%20failed%3A%20incorrect%20password&timestamp=&authStr=",
        ]),
        Case(kind: .libreTranslate, vendor: LibreVendor(), reply: #"{"translatedText":"甲"}"#, values: [.address: "http://localhost:5001"], bodies: [
            "q=Hello%2C%20world.&source=en&target=zh&format=text",
            "q=Login%20failed%3A%20incorrect%20password&source=en&target=zh&format=text",
            "q=Login%20failed%3A%20incorrect%20password&source=auto&target=zh&format=text",
        ]),
        Case(kind: .model, vendor: nil, reply: #"{"choices":[{"message":{"content":"甲"},"finish_reason":"stop"}]}"#,
             values: [.name: "本机模型", .address: "http://127.0.0.1:11434", .model: "demo-text-3b"], bodies: [
            #"{"messages":[{"content":"译成简体中文，保留代码和数字，只输出译文","role":"system"},{"content":"Hello, world.","role":"user"}],"model":"demo-text-3b","stream":true}"#,
            #"{"messages":[{"content":"译成简体中文，保留代码和数字，只输出译文","role":"system"},{"content":"Login failed: incorrect password","role":"user"}],"model":"demo-text-3b","stream":false}"#,
            #"{"messages":[{"content":"译成简体中文，保留代码和数字，只输出译文","role":"system"},{"content":"Login failed: incorrect password","role":"user"}],"model":"demo-text-3b","stream":false}"#,
        ]),
    ]

    @Test("中文界面") func inChinese() async throws { try await Self.check() }
    /// 界面语言一个进程只定一次，所以另起一个英文的，比同一份写死的正文。
    @Test("英文界面，与中文时逐字节相同") func inEnglish() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            #expect(Languages.name("zh-Hans") == "Chinese, Simplified")   // 确实是英文界面
            try await 发出去的正文.check()
        }
    }
    private static func check() async throws {
        for one in cases {
            let kit = TranslateBench(engines: [TranslateAPIComponent.self, TranslateModelComponent.self]), transport = FakeTransport()
            let providers = kit.bench.addProviders(one.vendor.map { .translation(one.kind, by: $0) } ?? .chatTranslation, transport: transport, reviewer: FakeReviewer())
            kit.bench.capabilities.register(.translationVendors) { _ in one.vendor.map { [$0] } ?? [] }
            try kit.bench.runtime.enable(["translate.api", "translate.model"])
            transport.script = .init(text: one.reply)
            var draft = ProviderDraft(one.kind, for: .translate)
            draft.values.merge(one.values) { $1 }
            if one.values[.address] == nil { draft.secret = Secret("demo-secret") }
            draft.test = await providers.test(draft)
            let route = TranslationRoute(engine: one.vendor == nil ? "translate.model" : "translate.api", service: try await providers.save(draft).rawValue)
            for from in ["en", nil] as [LanguageID?] {
                let log = RunLog(try kit.directory.engine(for: route).start(TranslationRequest(segments: ["Login failed: incorrect password"], from: from, to: "zh-Hans", route: route), on: FakeStage()))
                #expect(await eventually { log.events.contains(.waiting(.confirm)) }, "\(one.kind.id)")
                log.run.proceed()
                #expect(await eventually { log.isOver }, "\(one.kind.id)")
            }
            #expect(transport.requests.map(body) == one.bodies, "\(one.kind.id)")
        }
    }
    /// 有道与小牛按时刻和随机数签名，这几项每次都不同，只留名字。
    private static func body(_ request: URLRequest) -> String {
        String(decoding: request.httpBody ?? Data(), as: UTF8.self).replacing(/\b(salt|curtime|sign|timestamp|authStr)=[^&]*/) { "\($0.1)=" }
    }
}
