import ExternalRequests
import Foundation
@testable import Providers
import Testing
import ToolkitTestSupport

/// 用户已经在用的配置。结构是上一版（原因还存成句子时）真的存出来的；编号换短、改了几个名字，另添「没有选模型」「图太大」两条原因。
private let old = #"""
{"hasOrphans":false,"isSystemOnly":false,"preferred":["translate","m1"],"trash":[],"records":[
{"address":"https://api.example.invalid/v1","credential":{"id":"k1","origin":"https://api.example.invalid","version":1},"health":{"connection":"ok","models":[],"verdicts":{"demo-vision-7b":{"state":{"verified":{}},"streams":true}}},"id":"m1","kind":"model","model":"demo-vision-7b","name":"模型接口","purpose":"translate"},
{"address":"https://api.example.invalid/v1","credential":{"id":"k2","origin":"https://api.example.invalid","version":1},"health":{"connection":"ok","models":[],"verdicts":{"blind":{"state":{"incompatible":{"_0":"不收图片"}},"streams":false},"big":{"state":{"incompatible":{"_0":"图太大"}},"streams":false},"cat":{"state":{"incompatible":{"_0":"认不出样图"}},"streams":false},"none":{"state":{"incompatible":{"_0":"没有选模型"}},"streams":false},"sees":{"state":{"verified":{}},"streams":false}}},"id":"m2","kind":"model","model":"blind","name":"模型","purpose":"ocr"},
{"address":"https://translation.googleapis.com","credential":{"id":"k3","origin":"https://translation.googleapis.com","version":1},"health":{"connection":"ok","models":[],"verdicts":{"":{"state":{"verified":{}},"streams":false}}},"id":"g1","kind":"google","name":"谷歌翻译","purpose":"translate"},
{"address":"https://translation.googleapis.com","credential":{"id":"k4","origin":"https://translation.googleapis.com","version":1},"health":{"connection":"ok","models":[],"verdicts":{"":{"state":{"verified":{}},"streams":false}}},"id":"g2","kind":"google","name":"谷歌翻译 2","purpose":"translate"},
{"address":"https://translation.googleapis.com","credential":{"id":"k5","origin":"https://translation.googleapis.com","version":1},"health":{"connection":"ok","models":[],"verdicts":{"":{"state":{"verified":{}},"streams":false}}},"id":"g3","kind":"google","name":"谷歌翻译（工作）","purpose":"translate"}]}
"""#

/// 换了语言以后的样子：类型名是英文，中文名只用来认。
private func english(_ kind: ProviderKind, _ title: String) -> ProviderKind {
    var english = kind
    english.title = title; english.otherTitles = [kind.title]
    return english
}
private struct Plain: ExternalAdapter {
    func draft(_ input: Void, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft { RequestDraft(content: .text("样本")) }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication { .bearer(secret) }
    func reader() -> WholeResponse<String> { WholeResponse { String(decoding: $0, as: UTF8.self) } }
}
@MainActor private func desk(_ google: ProviderKind = .google) async -> Desk {
    let secrets = MemorySecrets()
    for index in 1...5 { _ = await secrets.write(Secret(Desk.key), "k\(index)") }
    return Desk(.chatTranslation, .chatVision, ProviderSupport(google, for: .translate, adapter: Plain()) {}, preferences: MemoryPreferences(Data(old.utf8)), secrets: secrets)
}

@MainActor @Suite struct 上一版存下的配置 {
    @Test func 验证过的仍是验证过_首选照旧_不用重新测试就能发() async throws {
        let desk = await desk(), providers = desk.providers
        #expect(!providers.isSystemOnly && providers.entries.map(\.id) == ["m1", "m2", "g1", "g2", "g3"] && providers.entries.allSatisfy { $0.connection == .ok })
        for id in ["m1", "g1", "g2", "g3"] as [ServiceID] { #expect(try desk.entry(id).capability == .verified, "\(id)") }
        #expect(try desk.entry("m1").streams && providers.preferred(for: .translate) == "m1")
        #expect(providers.choices(for: .translate).map(\.state) == Array(repeating: .ready, count: 5))
        _ = try await desk.client.send(desk.call("m1"), approval: try await desk.approve(desk.call("m1")))
        #expect(desk.sent == 1)
        // 换到测过的那个模型，也不用再测。
        var draft = try #require(providers.draft(of: "m2"))
        draft.values[.model] = "sees"
        #expect(providers.status(of: draft) == (.ok, .verified))
        try await providers.save(draft)
        try providers.setPreferred("m2", for: .ocr)
        #expect(desk.sent == 1)
    }
    @Test func 认得的句子换成代号_认不出的原样显示_再存就是代号() async throws {
        let desk = await desk(), providers = desk.providers
        #expect(try desk.entry("m2").capability == .incompatible(.noImages) && providers.choices(for: .ocr).last?.state == .blocked("不收图片"))
        var draft = try #require(providers.draft(of: "m2"))
        for (model, reason, text) in [("blind", UnsuitableReason.noImages, "不收图片"), ("cat", .sampleUnread, "认不出样图"), ("none", .noModel, "没有选模型"), ("big", .other("图太大"), "图太大")] {
            draft.values[.model] = model
            #expect(providers.status(of: draft) == (.ok, .incompatible(reason)) && reason.text == text)
        }
        try await providers.save(draft)   // 停在「图太大」那个模型上
        #expect(["noImages", "sampleUnread", "noModel", "图太大"].allSatisfy(desk.isSaved) && !["不收图片", "认不出样图", "没有选模型"].contains(where: desk.isSaved))
        // 外面的结构没变，换回上一版也读得出。
        #expect(desk.isSaved(#"{"incompatible":{"_0":"noImages"}}"#) && desk.isSaved(#"{"verified":{}}"#))
        let next = desk.relaunched().providers
        #expect(next.entries.map(\.capability) == [.verified, .incompatible(.other("图太大")), .verified, .verified, .verified] && next.choices(for: .ocr).last?.state == .blocked("图太大"))
    }
}

@MainActor @Suite struct 服务的默认名 {
    @Test func 没改过名的跟着语言走_改过的与名称必填的不动() async throws {
        #expect(await desk().providers.entries.map(\.service.name) == ["模型接口", "模型", "谷歌翻译", "谷歌翻译 2", "谷歌翻译（工作）"])
        let desk = Desk(ProviderSupport(english(.model, "Model API"), for: .translate, adapter: Plain()) {}, ProviderSupport(english(.google, "Google Translate"), for: .translate, adapter: Plain()) {},
                        preferences: MemoryPreferences(Data(old.utf8))), providers = desk.providers
        let names = ["模型接口", "模型", "Google Translate", "Google Translate 2", "谷歌翻译（工作）"]
        #expect(providers.entries.map(\.service.name) == names)
        // 每个出口都一样：表单、首选菜单、交给组件与发送边界的。
        #expect(providers.entries.map(\.id).map { providers.draft(of: $0)?.values[.name] } == names && providers.entries.map(\.id).map { providers.source.configuration(of: $0)?.name } == names)
        #expect(providers.choices(for: .translate).map(\.title) == ["系统翻译", "模型接口", "Google Translate", "Google Translate 2", "谷歌翻译（工作）"])
        #expect(desk.isSaved("谷歌翻译 2"))   // 只是显示，不去改存着的

        // 新加的接着编号，不与换了说法的那几份重名。
        var draft = ProviderDraft(.google, for: .translate)
        draft.secret = Secret("k")
        let id = try await providers.save(draft)
        #expect(try desk.entry(id).service.name == "Google Translate 3" && desk.isSaved("Google Translate 3"))
        // 用英文存下的，换回中文也认得。
        let back = Desk(ProviderSupport(.google, for: .translate, adapter: Plain()) {}, preferences: MemoryPreferences(desk.preferences.data), secrets: desk.secrets)
        #expect(try back.entry(id).service.name == "谷歌翻译 3" && back.entry("g2").service.name == "谷歌翻译 2" && back.entry(id).connection == .untested)
    }
    /// 译名在翻译表里，改了那边，用旧名存下的就认不出了。
    @Test func 名字随语言变的类型_都带着另一种语言的名字() {
        let kinds: [ProviderKind] = [.youdao, .google, .azure, .niutrans]
        #expect(kinds.map(\.title) == ["有道", "谷歌翻译", "微软翻译", "小牛翻译"] && kinds.map(\.otherTitles) == [["Youdao"], ["Google Translate"], ["Azure Translator"], ["NiuTrans"]])
        #expect([ProviderKind.deepL, .libreTranslate, .paddleOCR, .whisper].flatMap(\.otherTitles) == [])
    }
    /// 存下的配置里只有名称是字，英文名换过也不影响中文的：原样读出，不改存着的。
    @Test func 微软的英文名换了_中文存下的照旧() async throws {
        let saved = old.replacing("谷歌翻译", with: "微软翻译").replacing(#""kind":"google""#, with: #""kind":"azure""#).replacing("translation.googleapis.com", with: "api.cognitive.microsofttranslator.com")
        func desk(_ kind: ProviderKind) -> Desk { Desk(ProviderSupport(kind, for: .translate, adapter: Plain()) {}, preferences: MemoryPreferences(Data(saved.utf8))) }
        let chinese = desk(.azure), other = desk(english(.azure, "Azure Translator")), ids = ["g1", "g2", "g3"] as [ServiceID]
        #expect(try ids.map { try chinese.entry($0).service.name } == ["微软翻译", "微软翻译 2", "微软翻译（工作）"])
        #expect(try ids.allSatisfy { try chinese.entry($0).capability == .verified && chinese.entry($0).connection == .ok })
        #expect(try ids.map { try other.entry($0).service.name } == ["Azure Translator", "Azure Translator 2", "微软翻译（工作）"])
        #expect(chinese.isSaved("微软翻译 2") && other.isSaved("微软翻译 2"))
    }
    @Test func 改了名就不再跟着走_清空就回到默认名() async throws {
        let desk = Desk(ProviderSupport(english(.google, "Google Translate"), for: .translate, adapter: Plain()) {}, preferences: MemoryPreferences(Data(old.utf8)))
        for (typed, shown) in [("我的", "我的"), ("", "Google Translate"), ("谷歌翻译 1", "谷歌翻译 1"), ("谷歌翻译 02", "谷歌翻译 02"), ("谷歌翻译2", "谷歌翻译2"), ("谷歌翻译 12", "Google Translate 12")] {
            var draft = try #require(desk.providers.draft(of: "g1"))
            draft.values[.name] = typed
            try await desk.providers.save(draft)
            #expect(try desk.entry("g1").service.name == shown && desk.entry("g1").capability == .verified, "\(typed)")   // 改名不影响验证
        }
    }
}
