import Foundation
import Testing
import TranslateCommon
@testable import TranslateDeepL

/// 都是纯函数，用固定样本测。
@Suite struct DeepL适配器 {
    private let vendor = DeepLVendor(region: "CN"), free = VendorFields(host: "api-free.deepl.com"), pro = VendorFields(host: "api.deepl.com")
    private func request(_ segments: [String], from: LanguageID? = nil, to: LanguageID = "zh-Hans") -> TranslationRequest {
        TranslationRequest(segments: segments, from: from, to: to, route: TranslationRoute(engine: "translate.api", service: "deepl"))
    }
    private func body(_ request: TranslationRequest, _ vendor: DeepLVendor? = nil) throws -> Data {
        guard case .json(let data) = (vendor ?? self.vendor).call(request, fields: free).body else { throw CocoaError(.coderInvalidValue) }
        return data
    }

    @Test("正文只有原文与目标语言；源语言可省") func call() throws {
        #expect(vendor.kind == "deepl" && vendor.isMetered && vendor.call(request(["a"]), fields: free).path == "v2/translate")
        #expect(String(decoding: try body(request(["say \"hi\"", "a/b"])), as: UTF8.self) == #"{"target_lang":"ZH-HANS","text":["say \"hi\"","a/b"]}"#)
        #expect(String(decoding: try body(request(["a"], from: "zh-Hant", to: "ja")), as: UTF8.self) == #"{"source_lang":"ZH","target_lang":"JA","text":["a"]}"#)
    }
    @Test("英语、葡萄牙语的变体照系统地区", arguments: [
        ("US", "EN-US", "PT-BR"), ("CN", "EN-US", "PT-BR"), ("CA", "EN-US", "PT-BR"), ("GB", "EN-GB", "PT-BR"), ("AU", "EN-GB", "PT-BR"), ("HK", "EN-GB", "PT-BR"),
        ("BR", "EN-GB", "PT-BR"), ("PT", "EN-GB", "PT-PT"), ("AO", "EN-GB", "PT-PT"), (nil, "EN-US", "PT-BR"),
    ] as [(String?, String, String)]) func variants(_ region: String?, _ english: String, _ portuguese: String) {
        #expect(DeepLLanguages.target("en", region: region) == english && DeepLLanguages.target("pt", region: region) == portuguese)
        #expect(DeepLLanguages.target("zh-Hant", region: region) == "ZH-HANT" && DeepLLanguages.source("en") == "EN")
    }
    @Test("语言表没有重复、写法统一，「译成」里的都在；不在表里的指明是哪种") func languages() {
        #expect(Set(DeepLLanguages.all).count == DeepLLanguages.all.count && DeepLLanguages.all.allSatisfy { Languages.normalized($0) == $0 && Languages.name($0) != $0 })
        #expect(Set(Languages.all).isSubset(of: DeepLLanguages.all))
        #expect(vendor.check(request(["a"], from: "bo"), fields: free) == .unsupported("bo") && vendor.check(request(["a"], to: "bo"), fields: free) == .unsupported("bo"))
    }
    @Test("49、50 段放行，51 段拦下") func segments() {
        for count in [49, 50] { #expect(vendor.check(request(Array(repeating: "a", count: count)), fields: free) == nil) }
        #expect(vendor.check(request(Array(repeating: "a", count: 51)), fields: free) == .tooLong(count: 51, limit: 50, unit: .segments))
    }
    @Test("整个请求体正好 128 KiB 放行，多一个字节拦下；转义与多字节都按编码后算", arguments: ["a", "\"", "译", "🙂"]) func size(_ filler: String) throws {
        let limit = 128 * 1024, empty = try body(request([""])).count, unit = try body(request([filler])).count - empty
        let fit = String(repeating: filler, count: (limit - empty) / unit) + String(repeating: "a", count: (limit - empty) % unit)
        #expect(try body(request([fit])).count == limit && vendor.check(request([fit]), fields: free) == nil)
        #expect(vendor.check(request([fit + "a"]), fields: free) == .tooLong(count: 129, limit: 128, unit: .kilobytes))
        #expect(vendor.check(request([String(fit.dropLast())]), fields: free) == nil)
    }
    @Test("密钥放鉴权头；免费密钥选了 Pro 就不给鉴权，写明是哪一项，不带密钥") func plan() throws {
        let call = vendor.call(request(["a"]), fields: free)
        func auth(_ fields: VendorFields, _ secret: String) throws(VendorMismatch) -> VendorAuth { try vendor.authenticate(call, fields: fields, secret: secret, now: Date(timeIntervalSince1970: 0), salt: "") }
        #expect(try auth(free, "demo:fx").headers == ["Authorization": "DeepL-Auth-Key demo:fx"] && auth(pro, "demo").headers == ["Authorization": "DeepL-Auth-Key demo"])
        #expect(try auth(free, "demo:fx").fields.isEmpty)
        #expect(throws: VendorMismatch("密钥是 Free 的，套餐选了 Pro")) { try auth(pro, "demo:fx") }
        #expect(try auth(free, "demo").headers == ["Authorization": "DeepL-Auth-Key demo"])   // 说不准是哪一档，照发
    }
    @Test("费用一行照画板；Pro 按用量收费，照实写；表情按码点算") func cost() {
        #expect(vendor.costNote(request(["Login failed: incorrect password", "Permission denied (publickey)"]), fields: free) == "62 字符，计入免费额度")
        #expect(vendor.costNote(request(["Hello, world."]), fields: free) == "13 字符，计入免费额度")
        #expect(vendor.costNote(request(["👨‍👩‍👧"]), fields: pro) == "5 字符，按用量计费")
    }

    private func parse(_ text: String, _ request: TranslationRequest, status: Int = 200) -> Result<TranslationOutput, TranslationFailure> { vendor.parse(status: status, body: Data(text.utf8), request: request) }
    @Test("译文逐段对齐，段里有换行也不错位") func reply() {
        let text = #"{"translations":[{"detected_source_language":"EN","text":"登录失败"},{"detected_source_language":"EN","text":"权限\n不足"}]}"#
        #expect(parse(text, request(["failed", "denied"])) == .success(TranslationOutput(text: "登录失败\n权限\n不足", segments: ["登录失败", "权限\n不足"], from: "en")))
    }
    @Test("源语言：指明的为准，否则取最长那段的；只说是中文时不谎报简繁") func source() throws {
        let mixed = #"{"translations":[{"detected_source_language":"NB","text":"a"},{"detected_source_language":"JA","text":"b"}]}"#
        #expect(try parse(mixed, request(["OK", "ログインに失敗しました"])).get().from == "ja")
        #expect(try parse(mixed, request(["OK", "x"], from: "de")).get().from == "de")
        #expect(try parse(#"{"translations":[{"detected_source_language":"ZH","text":"a"}]}"#, request(["登"], to: "en")).get().from == nil)
        #expect(try parse(#"{"translations":[{"text":"a"}]}"#, request(["登"], to: "en")).get().from == nil)
    }
    @Test("段数不符、空译文、不是 JSON：看不懂，不凑数", arguments: [
        #"{"translations":[{"text":"a"}]}"#, #"{"translations":[]}"#, #"{"translations":[{"text":" "},{"text":"\n"}]}"#, #"{"message":"ok"}"#, "<html>", "",
    ]) func broken(_ text: String) {
        #expect(parse(text, request(["a", "b"])) == .failure(.badReply))
    }
    @Test("状态码归类", arguments: [
        (403, .badKey), (429, .rateLimited), (529, .rateLimited), (456, .quota(.monthly)), (413, .server(413)),
        (400, .server(400)), (404, .server(404)), (500, .server(500)), (503, .server(503)), (504, .server(504)),
    ] as [(Int, TranslationFailure)]) func status(_ status: Int, _ expected: TranslationFailure) {
        #expect(parse(#"{"message":"x","translations":[{"text":"a"}]}"#, request(["a"]), status: status) == .failure(expected))
    }
    @Test("嫌太大：本机算出来确实超了才写多少 KB") func tooLarge() {
        #expect(parse("", request([String(repeating: "a", count: 129 << 10)]), status: 413) == .failure(.tooLong(count: 130, limit: 128, unit: .kilobytes)))
    }
    @Test("只导入系统框架与翻译公共部分；没有网络、日志、剪贴板") func sources() throws {
        let folder = (0..<3).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }.appending(path: "Sources/Plugins/Translate/DeepL")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let imports = text.split(separator: "\n").filter { $0.hasPrefix("import ") }.map { $0.dropFirst(7) }
            #expect(Set(imports).isSubset(of: ["Foundation", "TranslateCommon", "Words"]))
            for word in ["URLSession", "URLRequest", "Logger", "os_log", "print(", "NSPasteboard"] { #expect(!text.contains(word), "\(file.lastPathComponent)：\(word)") }
        }
    }
}
