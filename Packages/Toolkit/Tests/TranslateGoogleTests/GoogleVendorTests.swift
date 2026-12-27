import Foundation
import Testing
import TranslateCommon
@testable import TranslateGoogle

/// 都是纯函数，用固定样本测。
@Suite struct 谷歌适配器 {
    private let vendor = GoogleVendor(), fields = VendorFields(host: "translation.googleapis.com")
    private func request(_ segments: [String], from: LanguageID? = nil, to: LanguageID = "zh-Hans") -> TranslationRequest {
        TranslationRequest(segments: segments, from: from, to: to, route: TranslationRoute(engine: "translate.api", service: "google"))
    }
    private func body(_ request: TranslationRequest) throws -> Data {
        guard case .json(let data) = vendor.call(request, fields: fields).body else { throw CocoaError(.coderInvalidValue) }
        return data
    }

    @Test("正文只有原文、语言与纯文本格式，不带模型；同样输入两次逐字节相同") func call() throws {
        let call = vendor.call(request(["a"]), fields: fields)
        #expect(vendor.kind == "google" && vendor.isMetered && vendor.needsSecret && call.path == "language/translate/v2" && call.query.isEmpty)
        let tricky = request(["a & b < c", "say \"hi\"/🙂"], from: "en")
        #expect(String(decoding: try body(tricky), as: UTF8.self) == #"{"format":"text","q":["a & b < c","say \"hi\"/🙂"],"source":"en","target":"zh-CN"}"#)
        #expect(String(decoding: try body(request(["a"], to: "zh-Hant")), as: UTF8.self) == #"{"format":"text","q":["a"],"target":"zh-TW"}"#)
        #expect(try body(tricky) == body(tricky))
    }
    @Test("密钥只在请求头里") func key() throws {
        let call = vendor.call(request(["a"]), fields: fields), auth = try vendor.authenticate(call, fields: fields, secret: "demo", now: Date(timeIntervalSince1970: 0), salt: "")
        #expect(auth.headers == ["x-goog-api-key": "demo"] && auth.fields.isEmpty)
    }
    @Test("出处照署名页：用它的图，链接是它指定的，必须一直带着") func credit() {
        #expect(vendor.credit == VendorCredit(text: "由 Google 翻译提供支持", image: "GoogleTranslateCredit", link: URL(string: "http://translate.google.com"), mustStay: true))
    }
    @Test("语言代码来回都对；它的另一种写法也认得", arguments: [
        ("zh-Hans", "zh-CN"), ("zh-Hant", "zh-TW"), ("nb", "no"), ("he", "iw"), ("en", "en"), ("fil", "fil"),
    ]) func codes(_ id: LanguageID, _ code: String) {
        #expect(GoogleLanguages.code(id) == code && GoogleLanguages.detected(code) == id)
    }
    @Test("回来的别名与没认出来", arguments: [("zh", "zh-Hans"), ("he", "he"), ("tl", "fil"), ("pt-BR", "pt"), ("und", nil), ("", nil)] as [(String, LanguageID?)])
    func aliases(_ code: String, _ id: LanguageID?) { #expect(GoogleLanguages.detected(code) == id) }
    @Test("语言表没有重复、写法统一，「译成」里的都在；不在表里的指明是哪种") func languages() {
        #expect(Set(GoogleLanguages.all).count == GoogleLanguages.all.count)
        for id in GoogleLanguages.all { #expect(Languages.normalized(id) == id && Languages.name(id) != id && GoogleLanguages.detected(GoogleLanguages.code(id)) == id, "\(id)") }
        #expect(Set(Languages.all).isSubset(of: GoogleLanguages.all))
        #expect(vendor.check(request(["a"], from: "bo"), fields: fields) == .unsupported("bo") && vendor.check(request(["a"], to: "bo"), fields: fields) == .unsupported("bo"))
    }
    @Test("128 段放行，129 段拦下") func segments() {
        #expect(vendor.check(request(Array(repeating: "a", count: 128)), fields: fields) == nil)
        #expect(vendor.check(request(Array(repeating: "a", count: 129)), fields: fields) == .tooLong(count: 129, limit: 128, unit: .segments))
    }
    @Test("整个正文正好 100,000 字节放行，多一个字节拦下；转义与多字节都按编码后算", arguments: ["a", "\"", "译", "🙂"]) func size(_ filler: String) throws {
        let limit = 100_000, empty = try body(request([""])).count, unit = try body(request([filler])).count - empty
        let fit = String(repeating: filler, count: (limit - empty) / unit) + String(repeating: "a", count: (limit - empty) % unit)
        #expect(try body(request([fit])).count == limit && vendor.check(request([fit]), fields: fields) == nil)
        #expect(vendor.check(request([fit + "a"]), fields: fields) == .tooLong(count: 101, limit: 100, unit: .kilobytes))
    }
    @Test("费用一行照规格；按码点算，空格算，没发出去的换行不算") func cost() {
        #expect(vendor.costNote(request(["Hello, world."]), fields: fields) == "13 字符，每月超出 50 万会扣费")
        #expect(vendor.costNote(request(["👨‍👩‍👧", "a b"]), fields: fields) == "8 字符，每月超出 50 万会扣费")
    }

    private func parse(_ text: String, _ request: TranslationRequest, status: Int = 200) -> Result<TranslationOutput, TranslationFailure> { vendor.parse(status: status, body: Data(text.utf8), request: request) }
    @Test("译文逐段对齐，段里有换行也不错位；符号原样") func reply() {
        let text = #"{"data":{"translations":[{"translatedText":"甲 & 乙 < \"丙\"","detectedSourceLanguage":"en"},{"translatedText":"权限\n不足","detectedSourceLanguage":"en","model":"nmt"}]}}"#
        #expect(parse(text, request(["failed", "denied"])) == .success(TranslationOutput(text: "甲 & 乙 < \"丙\"\n权限\n不足", segments: ["甲 & 乙 < \"丙\"", "权限\n不足"], from: "en")))
    }
    @Test("源语言：指明的为准，否则取最长那段的") func source() throws {
        let mixed = #"{"data":{"translations":[{"translatedText":"a","detectedSourceLanguage":"no"},{"translatedText":"b","detectedSourceLanguage":"zh-TW"}]}}"#
        #expect(try parse(mixed, request(["OK", "登入失敗了"], to: "en")).get().from == "zh-Hant")
        #expect(try parse(mixed, request(["OK", "x"], from: "de")).get().from == "de")
        #expect(try parse(#"{"data":{"translations":[{"translatedText":"a"}]}}"#, request(["登"], to: "en")).get().from == nil)
    }
    @Test("段数不符、空译文、不是 JSON：看不懂，不凑数", arguments: [
        #"{"data":{"translations":[{"translatedText":"a"}]}}"#, #"{"data":{"translations":[]}}"#, #"{"data":{"translations":[{"translatedText":" "},{"translatedText":"\n"}]}}"#, #"{"error":{"code":403}}"#, "<html>", "",
    ]) func broken(_ text: String) {
        #expect(parse(text, request(["a", "b"])) == .failure(.badReply))
    }
    @Test("回复缺项、形状不对时只看状态", arguments: [
        (400, .server(400)), (401, .server(401)), (403, .forbidden), (404, .server(404)), (413, .server(413)), (429, .rateLimited), (500, .unknownLanguage), (503, .server(503)),
    ] as [(Int, TranslationFailure)]) func status(_ status: Int, _ expected: TranslationFailure) {
        for text in ["", "<html>", #"{"error":"x"}"#, #"{"error":{"code":1,"message":null,"details":"x"}}"#, #"{"error":{"message":"x","details":[1,{"reason":2},{"@type":"x"}]}}"#] {
            #expect(parse(text, request(["a"]), status: status) == .failure(expected), "\(text)")
        }
    }
    @Test("指定了源语言时的 500 就是服务出错") func internalError() {
        #expect(parse("", request(["a"], from: "en"), status: 500) == .failure(.server(500)))
    }
    @Test("嫌太长：本机算出来确实超了才写多少") func tooLong() {
        #expect(parse("", request([String(repeating: "a", count: 120_000)]), status: 400) == .failure(.tooLong(count: 121, limit: 100, unit: .kilobytes)))
        #expect(parse("", request(Array(repeating: "a", count: 200)), status: 400) == .failure(.tooLong(count: 200, limit: 128, unit: .segments)))
    }
    @Test("403 的次序：每日上限、太频繁、说清原因、无权使用；看不清的理由后面还有认得的就用它", arguments: [
        ("Daily Limit Exceeded", ["RATE_LIMIT_EXCEEDED"], .refused("到了你设的每日上限", .setUp)), ("User Rate Limit Exceeded", ["SERVICE_DISABLED"], .rateLimited),
        ("x", ["BILLING_DISABLED", "RATE_LIMIT_EXCEEDED"], .rateLimited), ("x", ["OTHER", "BILLING_DISABLED"], .refused("结算账号没开或已关闭", .setUp)), ("x", ["API_KEY_IP_ADDRESS_BLOCKED"], .forbidden),
    ] as [(String, [String], TranslationFailure)]) func order(_ message: String, _ reasons: [String], _ expected: TranslationFailure) {
        let details = reasons.map { #"{"reason":"\#($0)"}"# }.joined(separator: ",")
        #expect(parse(#"{"error":{"code":403,"message":"\#(message)","details":[\#(details)]}}"#, request(["a"]), status: 403) == .failure(expected))
    }
    @Test("只导入系统框架与翻译公共部分；没有网络、日志、剪贴板") func sources() throws {
        let folder = (0..<3).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }.appending(path: "Sources/Plugins/Translate/Google")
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
