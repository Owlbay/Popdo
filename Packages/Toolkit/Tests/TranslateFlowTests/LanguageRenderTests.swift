import AppKit
import Contracts
import ExternalRequests
import Look
import Providers
@testable import RequestReview
import SwiftUI
import Testing
import ToolkitTestSupport
@testable import TranslateAPI
import TranslateAzure
import TranslateCommon
import TranslateDeepL
import TranslateGoogle
import TranslateLibre
import TranslateModel
import TranslateNiu
@testable import TranslatePanel
import TranslateSystem
import TranslateTestSupport
import TranslateYoudao
import Words

/// 适配器给的字要拼进确认框、译文卡和「服务」页才看得到，别处的目录也写上。
private let sources = ["Packages/Toolkit/Sources/Plugins/Translate", "Packages/Toolkit/Sources/Services/ExternalRequests", "Packages/Toolkit/Sources/Services/Providers", "Packages/Toolkit/Sources/Shared/RequestReview"]
private let text = "Login failed: incorrect password\nPermission denied (publickey)", chinese = ["登录失败：密码不正确", "权限不足（公钥）"]
private let made = text.split(separator: "\n").map(String.init) + chinese + [text, "Hello, world.", "DeepL", "LibreTranslate", "本机模型", "demo-text-3b", "译成简体中文，保留代码和数字，只输出译文", "由小牛翻译提供技术支持",
                    "translation.googleapis.com", "api.cognitive.microsofttranslator.com", "api.niutrans.com", "localhost:5001", "api-free.deepl.com", "api.deepl.com", "openapi.youdao.com", "127.0.0.1:11434"]
    + ["en", "zh-Hans"].map(Languages.name)   // 语言名是系统给的

/// 几家厂商与模型的字：确认框里的语言与费用、译文旁的出处、各家自己的原因。都经真的引擎与发送边界，网络是替身。写法见 `LookTests/LanguageRenderTests.swift`。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private func draw(_ name: String, _ make: () throws -> Offscreen) throws {
        let leaks = try Gallery.draw("TranslateFlowTests-\(name)", from: sources, made: made, make)
        #expect(leaks == [], "\(name)")
    }
    private struct Case {
        var name: String, kind: ProviderKind, vendor: (any TranslationVendor)?, reply: (String) -> String, values: [ProviderField.ID: String] = [:], from: LanguageID? = "en"
    }
    private static func json(_ value: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: value, options: .sortedKeys), as: UTF8.self) }
    private static func parts(_ text: String) -> [String] { text == "Hello, world." ? [chinese[0]] : chinese }
    /// 一家一份，测试通过，再走一遍翻译：两张确认框、一张译文卡。
    @Test func 确认框与译文卡() async throws {
        let cases = [
            Case(name: "谷歌", kind: .google, vendor: GoogleVendor()) { Self.json(["data": ["translations": Self.parts($0).map { ["translatedText": $0] }]]) },
            Case(name: "微软", kind: .azure, vendor: AzureVendor(systemRegion: "CN"), reply: { Self.json(["value": Self.parts($0).map { ["translations": [["text": $0]]] }]) }, from: nil),
            Case(name: "小牛", kind: .niutrans, vendor: NiuVendor(), reply: { Self.json(["tgtText": Self.parts($0).joined(separator: "\n")]) }, values: [.account: "demo-app"]),
            Case(name: "LibreTranslate", kind: .libreTranslate, vendor: LibreVendor(), reply: { Self.json(["translatedText": Self.parts($0).joined(separator: "\n")]) }, values: [.address: "http://localhost:5001"]),
            Case(name: "DeepL", kind: .deepL, vendor: DeepLVendor(region: "CN"), reply: { Self.json(["translations": Self.parts($0).map { ["text": $0] }]) }),
            Case(name: "DeepL-Pro", kind: .deepL, vendor: DeepLVendor(region: "CN"), reply: { Self.json(["translations": Self.parts($0).map { ["text": $0] }]) }, values: [.address: ProviderKind.deepL.fields[0].options.last!.value]),
            Case(name: "有道", kind: .youdao, vendor: YoudaoVendor(), reply: { Self.json(["errorCode": "0", "translation": [Self.parts($0).joined(separator: "\n")]]) }, values: [.account: "demo-app"]),
            Case(name: "模型", kind: .model, vendor: nil, reply: { Self.json(["choices": [["message": ["content": Self.parts($0).joined(separator: "\n")], "finish_reason": "stop"]]]) },
                 values: [.name: "本机模型", .address: "http://127.0.0.1:11434", .model: "demo-text-3b"]),
        ]
        for one in cases {
            let kit = TranslateBench(engines: [TranslateAPIComponent.self, TranslateModelComponent.self]), transport = FakeTransport(), reviewer = FakeReviewer()
            let providers = kit.bench.addProviders(one.vendor.map { .translation(one.kind, by: $0) } ?? .chatTranslation, transport: transport, reviewer: reviewer)
            kit.bench.capabilities.register(.translationVendors) { _ in one.vendor.map { [$0] } ?? [] }
            try kit.bench.runtime.enable(["translate.api", "translate.model"])
            var draft = ProviderDraft(one.kind, for: .translate)
            draft.values.merge(one.values) { $1 }
            if ![ProviderKind.libreTranslate.id, ProviderKind.model.id].contains(one.kind.id) { draft.secret = Secret("demo-secret") }
            transport.script = .init(text: one.reply("Hello, world."))
            draft.test = await providers.test(draft)
            let id = try await providers.save(draft)
            transport.script = .init(text: one.reply(text))
            kit.preference.preferred = .service(id.rawValue)
            let owner = Owner(component: "translate.panel", ledger: kit.bench.ledger), stage = FakeStage()
            let model = PanelModel(.lines(text.split(separator: "\n").map { TextLine(String($0), confidence: 1) }), target: "zh-Hans",
                                   tools: .init(owner: owner, directory: kit.directory, preference: kit.preference, clipboard: kit.clipboard, handoff: kit.handoff, reveal: kit.bench.fakes.reveal.service(for: owner)))
            model.stage = stage
            model.setSource(one.from)
            model.begin()
            #expect(await eventually { model.phase == .waiting(.confirm) }, "\(one.name)")
            model.press(.send)
            #expect(await eventually { !model.pairs.isEmpty }, "\(one.name)")
            for (kind, summary) in zip(["测试", "发送"], reviewer.asked) {
                try draw("确认框-\(one.name)-\(kind)") { Offscreen.host(RequestReviewView(summary: summary) { _ in }.background(.page)) }
            }
            try draw("译文卡-\(one.name)") {
                let card = RegionCard(model) { _ in }
                return Offscreen.host(card, width: card.intrinsicContentSize.width, height: card.intrinsicContentSize.height)
            }
            await model.close()?.value
        }
    }
    /// 各家自己的原因：翻译时写在面板上，测试没过时写在「服务」表单里。
    @Test func 各家的原因() throws {
        let route = TranslationRoute(engine: "translate.api"), request = TranslationRequest(segments: ["Hello"], from: "en", to: "zh-Hans", route: route)
        func google(_ reason: String) -> String { Self.json(["error": ["message": "x", "details": [["reason": reason]]]]) }
        let replies: [(ProviderKind, any TranslationVendor, [(Int, String)])] = [
            (.google, GoogleVendor(), [(403, Self.json(["error": ["message": "Daily Limit Exceeded"]])), (403, google("SERVICE_DISABLED")), (403, google("BILLING_DISABLED")), (403, google("API_KEY_SERVICE_BLOCKED"))]),
            (.azure, AzureVendor(), [(401, #"{"error":{"code":401000}}"#), (401, #"{"error":{"code":401015}}"#)]),
            (.niutrans, NiuVendor(), [(200, #"{"errorCode":"13001"}"#), (200, #"{"errorCode":"13003"}"#)]),
        ]
        var notices: [PanelNotice] = [], errors: [String] = []
        for (kind, vendor, all) in replies {
            for (status, body) in all {
                guard case .failure(let failure) = vendor.parse(status: status, body: Data(body.utf8), request: request) else { Issue.record("\(body)"); continue }
                notices.append(try #require(PanelCopy.notice(for: .failed(failure), route: RouteInfo(id: route, title: kind.title, symbol: kind.symbol, isExternal: true), canUseSystem: true)))
                errors.append(ExternalError(failure, status: status).text(service: kind.title, purpose: .translate))
            }
        }
        errors.append(ExternalError(TranslationFailure.clockSkew, status: 200).text(service: ProviderKind.youdao.title, purpose: .translate))
        let form = VendorCall(path: "", body: .form([("q", "a")])), json = VendorCall(path: "", body: .json(Data())), full = VendorFields(host: "a", account: "a"), empty = VendorFields(host: "a")
        let mismatches: [(ProviderKind, any TranslationVendor, VendorCall, VendorFields, String)] = [
            (.deepL, DeepLVendor(), json, VendorFields(host: "api.deepl.com"), "a:fx"), (.niutrans, NiuVendor(), form, empty, "a"), (.niutrans, NiuVendor(), form, full, ""), (.niutrans, NiuVendor(), json, full, "a"),
            (.youdao, YoudaoVendor(), form, empty, "a"), (.youdao, YoudaoVendor(), form, full, ""), (.youdao, YoudaoVendor(), json, full, "a"),
        ]
        for (kind, vendor, call, fields, secret) in mismatches {
            do throws(VendorMismatch) { _ = try vendor.authenticate(call, fields: fields, secret: secret, now: .now, salt: "1"); Issue.record("没拦下") } catch {
                errors.append(ExternalError.rejected(error.text).text(service: kind.title, purpose: .translate))
            }
        }
        for (name, style, width) in [("窗口", NoticeView.Style.page, 271), ("选区卡", .card, 442)] as [(String, NoticeView.Style, CGFloat)] {
            try draw("原因-\(name)") {
                Offscreen.host(VStack(alignment: .leading, spacing: 16) { ForEach(notices.indices, id: \.self) { Hosted(NoticeView(notices[$0], style) { _, _ in }, width) } }.padding(16))
            }
        }
        // 表单里放控件的那一列就这么宽。
        try draw("原因-服务表单") {
            Offscreen.host(VStack(alignment: .leading, spacing: 8) { ForEach(errors.indices, id: \.self) { Text(errors[$0]).font(.callout).fixedSize(horizontal: false, vertical: true) } }.frame(width: 238, alignment: .leading).padding(16))
        }
    }
    private struct Hosted: NSViewRepresentable {
        let view: NoticeView, width: CGFloat
        init(_ view: NoticeView, _ width: CGFloat) { self.view = view; self.width = width }
        func makeNSView(context: Context) -> NoticeView { view }
        func updateNSView(_ view: NoticeView, context: Context) {}
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: NoticeView, context: Context) -> CGSize? { CGSize(width: width, height: view.height(width: width)) }
    }
    /// 「翻译」页里各引擎下面的几样。
    @Test func 设置里的几行() throws {
        let kit = TranslateBench(engines: [TranslateAPIComponent.self, TranslateModelComponent.self])
        kit.bench.addProviders(.translation(.niutrans, by: NiuVendor()), .chatTranslation, transport: FakeTransport(), reviewer: FakeReviewer())
        kit.bench.capabilities.register(.translationVendors) { _ in [NiuVendor()] }
        try kit.bench.runtime.enable(["translate.api", "translate.model"])
        let api = kit.bench.settingsContext(for: "translate.api"), model = kit.bench.settingsContext(for: "translate.model")
        defer { api.close(); model.close() }
        try draw("设置里的几行") {
            Offscreen.host(VStack(alignment: .trailing, spacing: 12) {
                LanguagePacksRow()
                TranslateAPI.AddServiceAccessory(api)
                TranslateModel.AddServiceAccessory(model)
                ForEach([TranslateSystemComponent.manifest.title, TranslateAPIComponent.manifest.title, TranslateModelComponent.manifest.title], id: \.self) { Text(verbatim: "\($0)") }
            }.frame(width: 588).padding(16))
        }
    }
}
