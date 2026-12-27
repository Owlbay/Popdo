import Foundation
import Testing
import TranslateCommon
@testable import TranslateNiu

/// 都是纯函数，用固定样本测。
@Suite struct 小牛适配器 {
    private let vendor = NiuVendor(), fields = VendorFields(host: "api.niutrans.com", account: "demo-app")
    private func request(_ segments: [String], from: LanguageID? = nil, to: LanguageID = "zh-Hans") -> TranslationRequest {
        TranslationRequest(segments: segments, from: from, to: to, route: TranslationRoute(engine: "translate.api", service: "niutrans"))
    }
    private func form(_ request: TranslationRequest) throws -> [[String]] {
        guard case .form(let form) = vendor.call(request, fields: fields).body else { throw CocoaError(.coderInvalidValue) }
        return form.map { [$0.name, $0.value] }
    }

    // MARK: 请求

    @Test("正文只有语向、应用 ID 和原文；各行用换行连着；源语言自动写成 auto；两次一样") func call() throws {
        let call = vendor.call(request(["a"]), fields: fields)
        #expect(vendor.kind == "niutrans" && vendor.isMetered && vendor.needsSecret && call.path == "v2/text/translate" && call.query.isEmpty)
        #expect(try form(request(["a & b", "c=d"])) == [["from", "auto"], ["to", "zh"], ["appId", "demo-app"], ["srcText", "a & b\nc=d"]])
        #expect(try form(request(["a"], from: "zh-Hant", to: "nb")) == [["from", "cht"], ["to", "no"], ["appId", "demo-app"], ["srcText", "a"]])
        #expect(try form(request(["a"], from: "ja", to: "en")) == form(request(["a"], from: "ja", to: "en")))
    }
    @Test("条款要求的出处；贴图不受限") func credit() {
        #expect(vendor.credit == VendorCredit(text: "由小牛翻译提供技术支持", link: URL(string: "https://niutrans.com")))
        #expect(vendor.credit?.mustStay == false && vendor.credit?.image == nil)
    }
    @Test("语言表没有重复、写法统一，「译成」里的都在；不在表里的指明是哪种") func languages() {
        #expect(Set(NiuLanguages.all).count == NiuLanguages.all.count && NiuLanguages.all.allSatisfy { Languages.normalized($0) == $0 && Languages.name($0) != $0 })
        #expect(Set(Languages.all).isSubset(of: NiuLanguages.all))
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
    @Test("没有应用 ID、没有密钥都不发", arguments: [nil, ""] as [String?]) func account(_ account: String?) {
        let fields = VendorFields(host: "api.niutrans.com", account: account)
        #expect(vendor.check(request(["a"]), fields: fields) == .needsSetup)
        #expect(throws: VendorMismatch("没有应用 ID")) { try vendor.authenticate(vendor.call(request(["a"]), fields: fields), fields: fields, secret: "demo-secret", now: .now, salt: "1") }
        #expect(throws: VendorMismatch("没有密钥")) { try vendor.authenticate(vendor.call(request(["a"]), fields: self.fields), fields: self.fields, secret: "", now: .now, salt: "1") }
    }
    @Test("费用写计入每天额度，字符数与上限是同一种数法") func cost() {
        #expect(vendor.costNote(request(["Hello, world."]), fields: fields) == "13 字符，计入每天额度")
        #expect(vendor.costNote(request([String(repeating: "a", count: 1230), "👍a"]), fields: fields) == "1,234 字符，计入每天额度")
    }

    // MARK: 签名

    /// 样例取自官方文档「权限字符串生成规则」，密钥与应用 ID 是文档里印着的。只对拼出来的那串：
    /// 文档印的 `authStr` 与它自己这串的 MD5 对不上，不能拿来比。
    @Test("取 MD5 之前的那串与官方样例一致；空的与 authStr 不参加") func plain() {
        let form = [("from", "zh"), ("to", "en"), ("srcText", "欢迎使用我们的翻译系统。"), ("appId", "YcW1740708102939"), ("timestamp", "1689564909")]
        let expected = "apikey=a3a5c0e35bd5382fd85e9efb30c6d218&appId=YcW1740708102939&from=zh&srcText=欢迎使用我们的翻译系统。&timestamp=1689564909&to=en"
        #expect(NiuSign.plain(form, secret: "a3a5c0e35bd5382fd85e9efb30c6d218") == expected)
        #expect(NiuSign.plain(form + [("termLibraryId", "")], secret: "a3a5c0e35bd5382fd85e9efb30c6d218") == expected)
    }
    @Test("签名：与另一种语言算出的固定值一致；时间是毫秒", arguments: [
        ("Hello, world.", nil, "zh-Hans", "e19bd4430bf4d86f123ae51d9cf87c7a"), ("Login failed: incorrect password", "en", "zh-Hant", "f78b061c6818d7d60a8f46a80c0f86ba"),
        ("登录失败：密码不正确\n请重试 & a=b+c 👩‍💻👍🏽", "zh-Hans", "en", "bc666eed35093b77749bbf8d8437b335"),
    ] as [(String, String?, String, String)]) func sign(_ text: String, _ from: String?, _ to: String, _ expected: String) throws {
        let call = vendor.call(request(Segments.split(text), from: from, to: to), fields: fields)
        let auth = try vendor.authenticate(call, fields: fields, secret: "demo-secret", now: Date(timeIntervalSince1970: 1_800_000_000.5), salt: "salt-1")
        #expect(auth.fields.map { [$0.name, $0.value] } == [["timestamp", "1800000000500"], ["authStr", expected]])
        #expect(auth.headers.isEmpty)
    }

    // MARK: 回复

    private func parse(_ text: String, _ request: TranslationRequest, status: Int = 200) -> Result<TranslationOutput, TranslationFailure> { vendor.parse(status: status, body: Data(text.utf8), request: request) }
    private func reply(_ text: String, from: String = "en") throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: ["from": from, "to": "zh", "tgtText": text]), as: UTF8.self)
    }
    @Test("行数对得上才逐行对照，对不上就整块显示") func aligned() throws {
        let two = request(["failed", "denied"])
        #expect(try parse(reply("登录失败\n权限不足"), two) == .success(TranslationOutput(text: "登录失败\n权限不足", segments: ["登录失败", "权限不足"], from: "en")))
        #expect(try parse(reply("登录失败 权限不足"), two) == .success(TranslationOutput(text: "登录失败 权限不足", segments: nil, from: "en")))
        #expect(try parse(reply("登录\n失败\n权限不足"), two).get().segments == nil)
        #expect(try parse(reply("登录\n失败"), request(["failed"])).get().segments == nil)
    }
    @Test("源语言：指明的为准，否则看回复，还写着 auto 就当不知道", arguments: [
        ("en", "en"), ("zh", "zh-Hans"), ("cht", "zh-Hant"), ("no", "nb"), ("fa", "fa"), ("auto", nil), ("AUTO", nil), ("", nil),
    ] as [(String, String?)]) func source(_ code: String, _ expected: String?) throws {
        #expect(try parse(reply("a", from: code), request(["x"], to: "en")).get().from == expected)
        #expect(try parse(reply("a", from: code), request(["x"], from: "de", to: "en")).get().from == "de")
        #expect(try parse(#"{"tgtText":"a"}"#, request(["x"])).get().from == nil)
    }
    @Test("空译文、缺字段、不是 JSON：看不懂，不凑数", arguments: [
        #"{"from":"en","to":"zh"}"#, #"{"tgtText":""}"#, #"{"tgtText":" \n"}"#, #"{"errorCode":"?","tgtText":"a"}"#, "[]", "<html>", "",
    ]) func broken(_ text: String) {
        #expect(parse(text, request(["a"])) == .failure(.badReply))
    }
    @Test("照错误码归类，不管 HTTP 状态是什么；没列的报错误码", arguments: [
        ("20001", .badKey), ("10001", .rateLimited), ("13001", .refused("额度不足，或没开通文本翻译", .changeService)), ("13003", .refused("内容被小牛拦下了", .changeService)),
        ("10003", .server(10003)), ("10005", .server(10005)), ("13005", .server(13005)), ("13008", .server(13008)), ("20002", .server(20002)), ("20003", .server(20003)), ("404", .server(404)),
    ] as [(String, TranslationFailure)]) func code(_ code: String, _ expected: TranslationFailure) {
        for status in [200, 400, 401, 500] {
            #expect(parse(#"{"errorCode":"\#(code)","errorMsg":"x","srcText":"a"}"#, request(["a"]), status: status) == .failure(expected))
        }
    }
    /// 官方同一页的失败示例用的是下划线写法，与返回值表不同。
    @Test("错误码写成 error_code 也一样归类", arguments: [200, 400], [
        ("20001", .badKey), ("10001", .rateLimited), ("13001", .refused("额度不足，或没开通文本翻译", .changeService)), ("10000", .server(10000)),
    ] as [(String, TranslationFailure)]) func underscored(_ status: Int, _ item: (code: String, expected: TranslationFailure)) {
        #expect(parse(#"{"error_code":"\#(item.code)","error_msg":"x","from":"en","to":"zh","src_text":""}"#, request(["a"]), status: status) == .failure(item.expected))
    }
    @Test("说语言不支持：源语言已指明、恰好一门不是中英文才点名，分不出就只报错误码", arguments: [
        ("hi", "zh-Hans", .unsupported("hi")), ("en", "ko", .unsupported("ko")),
        (nil, "ko", .server(13007)), (nil, "zh-Hans", .server(13007)), ("ja", "ko", .server(13007)), ("en", "zh-Hans", .server(13007)),
    ] as [(String?, String, TranslationFailure)]) func unsupported(_ from: String?, _ to: String, _ expected: TranslationFailure) {
        #expect(parse(#"{"errorCode":"13007"}"#, request(["a"], from: from, to: to)) == .failure(expected))
    }
    @Test("嫌太长：本机算出来确实超了才写多少字符") func tooLong() {
        #expect(parse(#"{"errorCode":"10003"}"#, request([String(repeating: "a", count: 5312)])) == .failure(.tooLong(count: 5312, limit: 5000, unit: .characters)))
    }
    @Test("HTTP 本身出错", arguments: [(429, .rateLimited), (403, .server(403)), (404, .server(404)), (500, .server(500)), (503, .server(503))] as [(Int, TranslationFailure)]) func status(_ status: Int, _ expected: TranslationFailure) throws {
        #expect(try parse(reply("a"), request(["a"]), status: status) == .failure(expected) && parse("", request(["a"]), status: status) == .failure(expected))
    }
    @Test("只导入系统框架与翻译公共部分；没有网络、日志、剪贴板") func sources() throws {
        let folder = (0..<3).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }.appending(path: "Sources/Plugins/Translate/Niu")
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
