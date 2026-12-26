import Foundation
import Testing
import TranslateCommon
@testable import TranslateYoudao

/// 都是纯函数，用固定样本测。
@Suite struct 有道适配器 {
    private let vendor = YoudaoVendor(), fields = VendorFields(host: "openapi.youdao.com", account: "demo-app")
    private func request(_ segments: [String], from: LanguageID? = nil, to: LanguageID = "zh-Hans") -> TranslationRequest {
        TranslationRequest(segments: segments, from: from, to: to, route: TranslationRoute(engine: "translate.api", service: "youdao"))
    }
    private func form(_ request: TranslationRequest) throws -> [[String]] {
        guard case .form(let form) = vendor.call(request, fields: fields).body else { throw CocoaError(.coderInvalidValue) }
        return form.map { [$0.name, $0.value] }
    }

    // MARK: 请求

    @Test("正文只有原文、语向和「照语向译」；各行用换行连着；源语言自动写成 auto") func call() throws {
        #expect(vendor.kind == "youdao" && vendor.isMetered && vendor.call(request(["a"]), fields: fields).path == "api")
        #expect(try form(request(["a & b", "c=d"])) == [["q", "a & b\nc=d"], ["from", "auto"], ["to", "zh-CHS"], ["strict", "true"]])
        #expect(try form(request(["a"], from: "zh-Hant", to: "nb")) == [["q", "a"], ["from", "zh-CHT"], ["to", "no"], ["strict", "true"]])
        #expect(try form(request(["a"], from: "ja", to: "en")) == [["q", "a"], ["from", "ja"], ["to", "en"], ["strict", "true"]])
    }
    @Test("语言表没有重复、写法统一，「译成」里的都在；不在表里的指明是哪种") func languages() {
        #expect(Set(YoudaoLanguages.all).count == YoudaoLanguages.all.count && YoudaoLanguages.all.allSatisfy { Languages.normalized($0) == $0 && Languages.name($0) != $0 })
        #expect(Set(Languages.all).isSubset(of: YoudaoLanguages.all))
        #expect(vendor.check(request(["a"], from: "bo"), fields: fields) == .unsupported("bo") && vendor.check(request(["a"], to: "bo"), fields: fields) == .unsupported("bo"))
    }
    @Test("4,999、5,000 放行，5,001 拦下；行间的换行也算") func length() {
        for count in [4999, 5000] { #expect(vendor.check(request([String(repeating: "译", count: count)]), fields: fields) == nil) }
        #expect(vendor.check(request([String(repeating: "a", count: 5001)]), fields: fields) == .tooLong(count: 5001, limit: 5000, unit: .characters))
        let half = String(repeating: "a", count: 2500)
        #expect(vendor.check(request([half, half]), fields: fields) == .tooLong(count: 5001, limit: 5000, unit: .characters))
        #expect(vendor.check(request([half, String(half.dropLast())]), fields: fields) == nil)
    }
    @Test("表情、组合字符按码元算：看着不到 5,000 个也会拦", arguments: [("👍", 2), ("e\u{301}", 2), ("👨‍👩‍👧", 8)]) func composed(_ character: String, _ units: Int) {
        let fit = String(repeating: character, count: 5000 / units)
        #expect(vendor.check(request([fit]), fields: fields) == nil)
        #expect(vendor.check(request([fit + "a"]), fields: fields) == .tooLong(count: 5001, limit: 5000, unit: .characters))
    }
    @Test("没有应用 ID 就不发", arguments: [nil, ""] as [String?]) func account(_ account: String?) {
        let fields = VendorFields(host: "openapi.youdao.com", account: account)
        #expect(vendor.check(request(["a"]), fields: fields) == .needsSetup)
        #expect(throws: VendorMismatch("没有应用 ID")) { try vendor.authenticate(vendor.call(request(["a"]), fields: fields), fields: fields, secret: "demo-secret", now: .now, salt: "1") }
        #expect(throws: VendorMismatch("没有应用密钥")) { try vendor.authenticate(vendor.call(request(["a"]), fields: self.fields), fields: self.fields, secret: "", now: .now, salt: "1") }
    }
    @Test("费用照有道的收法写，字符数与上限是同一种数法") func cost() {
        #expect(vendor.costNote(request(["Hello, world."]), fields: fields) == "13 字符，按用量计费")
        #expect(vendor.costNote(request(["Login failed: incorrect password", "Permission denied (publickey)"]), fields: fields) == "62 字符，按用量计费")
    }

    // MARK: 签名

    @Test("签名输入：20 及以内用全文，21 起取前 10、长度、后 10", arguments: [
        ("a", "a"), ("abcdefghijklmnopqrst", "abcdefghijklmnopqrst"), ("abcdefghijklmnopqrstu", "abcdefghij21lmnopqrstu"),
        ("一二三四五六七八九十一二三四五六七八九十", "一二三四五六七八九十一二三四五六七八九十"), ("一二三四五六七八九十甲一二三四五六七八九十", "一二三四五六七八九十21一二三四五六七八九十"),
        ("abcdefghi\nabcdefghijk", "abcdefghi\n21bcdefghijk"),
        // 10 个表情正好 20 个码元；再多一个字母就要截，切开的半个表情写成「?」。
        (String(repeating: "👍", count: 10), String(repeating: "👍", count: 10)), (String(repeating: "👍", count: 10) + "a", "👍👍👍👍👍21?👍👍👍👍a"),
        // 组合字符会被拆开，但一个码元都不少。
        (String(repeating: "e\u{301}", count: 11), "e\u{301}e\u{301}e\u{301}e\u{301}e\u{301}22e\u{301}e\u{301}e\u{301}e\u{301}e\u{301}"),
        ("123456789👍123456789👍12", "123456789?24456789👍12"),
    ]) func input(_ text: String, _ expected: String) {
        #expect(Array(YoudaoSign.input(text).utf16) == Array(expected.utf16))
    }
    @Test("v3 签名：与另一种语言算出的固定值一致", arguments: [
        ("Hello, world.", "f57b7212a02e41bc9574474e8077c351de6b899bf3bc00a5055ea5be735542e0"), ("Login failed: incorrect password", "29f74c87ece5d0ef22d135043ac47ad5bbc3369073ebc187146a6855d086a800"), ("登录失败：密码不正确\n请重试 👩‍💻👍🏽", "b66667712df8818e9a757f572936b55a1079cd04231eb27e8936010bf7fa4ac5"),
    ]) func sign(_ text: String, _ expected: String) throws {
        let request = request(Segments.split(text)), call = vendor.call(request, fields: fields)
        let auth = try vendor.authenticate(call, fields: fields, secret: "demo-secret", now: Date(timeIntervalSince1970: 1_800_000_000.9), salt: "salt-1")
        #expect(auth.fields.map { [$0.name, $0.value] } == [["appKey", "demo-app"], ["salt", "salt-1"], ["curtime", "1800000000"], ["signType", "v3"], ["sign", expected]])
        #expect(auth.headers.isEmpty)
    }

    // MARK: 回复

    private func parse(_ text: String, _ request: TranslationRequest, status: Int = 200) -> Result<TranslationOutput, TranslationFailure> { vendor.parse(status: status, body: Data(text.utf8), request: request) }
    private func reply(_ text: String, _ pair: String = "EN2zh-CHS") throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: ["errorCode": "0", "translation": [text], "l": pair]), as: UTF8.self)
    }
    @Test("行数对得上才逐行对照，对不上就整块显示") func aligned() throws {
        let two = request(["failed", "denied"])
        #expect(try parse(reply("登录失败\n权限不足"), two) == .success(TranslationOutput(text: "登录失败\n权限不足", segments: ["登录失败", "权限不足"], from: "en")))
        #expect(try parse(reply("登录失败 权限不足"), two) == .success(TranslationOutput(text: "登录失败 权限不足", segments: nil, from: "en")))
        #expect(try parse(reply("登录\n失败\n权限不足"), two).get().segments == nil)
        #expect(try parse(reply("登录\n失败"), request(["failed"])).get().segments == nil)
    }
    @Test("源语言：指明的为准，否则看回复；简繁分得清", arguments: [
        ("EN2zh-CHS", "en"), ("zh-CHS2en", "zh-Hans"), ("zh-CHT2en", "zh-Hant"), ("ZH-CHS2EN", "zh-Hans"), ("no2en", "nb"), ("fa2en", "fa"), ("auto2en", nil), ("", nil),
    ] as [(String, String?)]) func source(_ pair: String, _ expected: String?) throws {
        #expect(try parse(reply("a", pair), request(["x"], to: "en")).get().from == expected)
        #expect(try parse(reply("a", pair), request(["x"], from: "de", to: "en")).get().from == "de")
    }
    @Test("空译文、缺字段、不是 JSON：看不懂，不凑数", arguments: [
        #"{"errorCode":"0"}"#, #"{"errorCode":"0","translation":[]}"#, #"{"errorCode":"0","translation":[" \n"]}"#, #"{"translation":["a"]}"#, #"{"errorCode":"?"}"#, "<html>", "",
    ]) func broken(_ text: String) {
        #expect(parse(text, request(["a"])) == .failure(.badReply))
    }
    @Test("业务错误在 HTTP 200 里，照错误码归类；时间不准单独一种", arguments: [
        ("108", .badKey), ("202", .badKey), ("206", .clockSkew), ("401", .quota(.balance)), ("411", .rateLimited), ("412", .rateLimited), ("110", .forbidden),
        ("103", .server(103)), ("101", .server(101)), ("203", .server(203)), ("207", .server(207)), ("303", .server(303)), ("304", .server(304)),
    ] as [(String, TranslationFailure)]) func code(_ code: String, _ expected: TranslationFailure) {
        #expect(parse(#"{"errorCode":"\#(code)","translation":["a"]}"#, request(["a"])) == .failure(expected))
    }
    @Test("说语言不支持：源语言已指明、恰好一门不是中英文才点名，分不出就只报错误码", arguments: [
        ("hi", "zh-Hans", .unsupported("hi")), ("en", "ko", .unsupported("ko")),
        (nil, "ko", .server(102)), (nil, "zh-Hans", .server(102)), ("ja", "ko", .server(102)), ("en", "zh-Hans", .server(102)),
    ] as [(String?, String, TranslationFailure)]) func unsupported(_ from: String?, _ to: String, _ expected: TranslationFailure) {
        #expect(parse(#"{"errorCode":"102"}"#, request(["a"], from: from, to: to)) == .failure(expected))
    }
    @Test("嫌太长：本机算出来确实超了才写多少字符") func tooLong() {
        #expect(parse(#"{"errorCode":"103"}"#, request([String(repeating: "a", count: 5312)])) == .failure(.tooLong(count: 5312, limit: 5000, unit: .characters)))
    }
    @Test("HTTP 本身出错", arguments: [(429, .rateLimited), (403, .server(403)), (500, .server(500)), (503, .server(503))] as [(Int, TranslationFailure)]) func status(_ status: Int, _ expected: TranslationFailure) throws {
        #expect(try parse(reply("a"), request(["a"]), status: status) == .failure(expected) && parse("", request(["a"]), status: status) == .failure(expected))
    }
    @Test("只导入系统框架与翻译公共部分；没有网络、日志、剪贴板") func sources() throws {
        let folder = (0..<3).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }.appending(path: "Sources/Plugins/Translate/Youdao")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let imports = text.split(separator: "\n").filter { $0.hasPrefix("import ") }.map { $0.dropFirst(7) }
            #expect(Set(imports).isSubset(of: ["CryptoKit", "Foundation", "TranslateCommon", "Words"]))
            for word in ["URLSession", "URLRequest", "Logger", "os_log", "print(", "NSPasteboard"] { #expect(!text.contains(word), "\(file.lastPathComponent)：\(word)") }
        }
    }
}
