import Foundation
import Testing
import TranslateCommon
@testable import TranslateLibre

/// 都是纯函数，用合成样本测。
@Suite struct LibreTranslate适配器 {
    private let vendor = LibreVendor(), fields = VendorFields(host: "localhost:5001")
    private func request(_ segments: [String], from: LanguageID? = nil, to: LanguageID = "zh-Hans") -> TranslationRequest {
        TranslationRequest(segments: segments, from: from, to: to, route: TranslationRoute(engine: "translate.api", service: "libretranslate"))
    }
    private func form(_ request: TranslationRequest) throws -> [[String]] {
        guard case .form(let form) = vendor.call(request, fields: fields).body else { throw CocoaError(.coderInvalidValue) }
        return form.map { [$0.name, $0.value] }
    }

    // MARK: 请求

    @Test("只有一个 q，各行用换行连着；源语言自动写成 auto；中文发 zh、zt") func call() throws {
        #expect(vendor.kind == "libretranslate" && !vendor.isMetered && !vendor.needsSecret && vendor.credit == nil)
        let call = vendor.call(request(["a"]), fields: fields)
        #expect(call.path == "translate" && call.query.isEmpty)
        #expect(try form(request(["a & b", "c=d"])) == [["q", "a & b\nc=d"], ["source", "auto"], ["target", "zh"], ["format", "text"]])
        #expect(try form(request(["a"], from: "zh-Hant", to: "nb")) == [["q", "a"], ["source", "zt"], ["target", "nb"], ["format", "text"]])
        #expect(try form(request(["a"], from: "zh-Hans", to: "zh-Hant")) == [["q", "a"], ["source", "zh"], ["target", "zt"], ["format", "text"]])
        #expect(try form(request(["a", "b"])) == form(request(["a", "b"])))
    }
    @Test("密钥只在鉴权里追加；没填就没有 api_key") func secret() throws {
        let request = request(["a"]), call = vendor.call(request, fields: fields)
        let with = try vendor.authenticate(call, fields: fields, secret: "demo-secret", now: .now, salt: "1"), without = try vendor.authenticate(call, fields: fields, secret: "", now: .now, salt: "1")
        #expect(with.fields.map { [$0.name, $0.value] } == [["api_key", "demo-secret"]] && with.headers.isEmpty && without.fields.isEmpty && without.headers.isEmpty)
        #expect(!"\(call)".contains("demo-secret") && !"\(call)".contains("api_key"))
    }
    @Test("语言表没有重复、写法统一，「译成」里的都在；不在表里的指明是哪种；长度不预检") func check() {
        #expect(Set(LibreLanguages.all).count == LibreLanguages.all.count && LibreLanguages.all.allSatisfy { Languages.normalized($0) == $0 && Languages.name($0) != $0 && LibreLanguages.id(LibreLanguages.code($0)) == $0 })
        #expect(Set(Languages.all).isSubset(of: LibreLanguages.all))
        #expect(vendor.check(request(["a"], from: "bo"), fields: fields) == .unsupported("bo") && vendor.check(request(["a"], to: "bo"), fields: fields) == .unsupported("bo"))
        #expect(vendor.check(request([String(repeating: "a", count: 200_000)]), fields: fields) == nil)
    }
    @Test("费用由服务器决定") func cost() { #expect(vendor.costNote(request(["a"]), fields: fields) == "由这台服务器决定") }

    // MARK: 回复

    private func parse(_ text: String, _ request: TranslationRequest, status: Int = 200) -> Result<TranslationOutput, TranslationFailure> { vendor.parse(status: status, body: Data(text.utf8), request: request) }
    private func reply(_ text: String, _ language: String? = nil) throws -> String {
        var json: [String: Any] = ["translatedText": text]
        if let language { json["detectedLanguage"] = ["confidence": 90.5, "language": language] }
        return String(decoding: try JSONSerialization.data(withJSONObject: json), as: UTF8.self)
    }
    private func parse(error: String, _ status: Int, from: LanguageID? = "en", to: LanguageID = "zh-Hant") throws -> TranslationFailure? {
        let body = String(decoding: try JSONEncoder().encode(["error": error]), as: UTF8.self)
        if case .failure(let failure) = parse(body, request(["a"], from: from, to: to), status: status) { return failure }
        return nil
    }
    @Test("行数对得上才逐行对照，对不上就整块显示") func aligned() throws {
        let two = request(["failed", "denied"], from: "en")
        #expect(try parse(reply("登录失败\n权限不足"), two) == .success(TranslationOutput(text: "登录失败\n权限不足", segments: ["登录失败", "权限不足"], from: "en")))
        #expect(try parse(reply("登录失败 权限不足"), two) == .success(TranslationOutput(text: "登录失败 权限不足", segments: nil, from: "en")))
        #expect(try parse(reply("登录\n失败"), request(["failed"])).get().segments == nil)
    }
    @Test("源语言：指明的为准，否则看回复；新旧两种中文代码都认", arguments: [("en", "en"), ("zh", "zh-Hans"), ("zh-Hans", "zh-Hans"), ("zt", "zh-Hant"), ("zh-Hant", "zh-Hant"), ("pt-BR", "pt"), (nil, nil)] as [(String?, String?)])
    func source(_ code: String?, _ expected: String?) throws {
        #expect(try parse(reply("a", code), request(["x"], to: "ja")).get().from == expected)
        #expect(try parse(reply("a", code), request(["x"], from: "de", to: "ja")).get().from == "de")
    }
    @Test("空译文、缺字段、不是 JSON：看不懂，不凑数", arguments: [#"{}"#, #"{"translatedText":""}"#, #"{"translatedText":" \n"}"#, #"{"translatedText":["a"]}"#, #"{"error":"x"}"#, "<html>", ""]) func broken(_ text: String) {
        #expect(parse(text, request(["a"])) == .failure(.badReply))
    }
    @Test("400：说哪门语言不支持就点名哪门，新旧写法都对得上；对不上只报 400", arguments: [
        ("en is not supported", .unsupported("en")), ("zt is not supported", .unsupported("zh-Hant")), ("zh-Hant is not supported", .unsupported("zh-Hant")),
        ("zh is not supported", .server(400)), ("fr is not supported", .server(400)), ("auto is not supported", .server(400)), ("is not supported", .server(400)),
        ("English (en) is not available as a target language from Chinese (zt)", .unsupported("zh-Hant")),
    ] as [(String, TranslationFailure)]) func unsupported(_ text: String, _ expected: TranslationFailure) throws {
        #expect(try parse(error: text, 400) == expected)
    }
    @Test("源语言是自动：说到的只可能是目标语言") func automatic() throws {
        #expect(try parse(error: "ja is not supported", 400, from: nil, to: "ja") == .unsupported("ja") && parse(error: "en is not supported", 400, from: nil, to: "ja") == .server(400))
    }
    @Test("嫌太长：两个数都取得到、确实超了才写多少字符", arguments: [
        ("Invalid request: request (5312) exceeds text limit (5000)", .tooLong(count: 5312, limit: 5000, unit: .characters)),
        ("Invalid request: request exceeds text limit", .server(400)), ("Invalid request: request (5312) exceeds text limit", .server(400)), ("Invalid request: request exceeds text limit (5000)", .server(400)),
        ("Invalid request: request (300) exceeds text limit (5000)", .server(400)), ("request (99999999999999999999) exceeds text limit (5000)", .server(400)),
    ] as [(String, TranslationFailure)]) func tooLong(_ text: String, _ expected: TranslationFailure) throws {
        #expect(try parse(error: text, 400) == expected)
    }
    @Test("那几句只在各自的状态下算数；没列的报状态码", arguments: [
        ("Invalid API key", 400, .server(400)), ("Visit https://example.invalid to get an API key", 403, .forbidden), ("en is not supported", 500, .server(500)),
        ("Internal error", 500, .server(500)), ("Not found", 404, .server(404)), ("Unauthorized", 401, .server(401)),
    ] as [(String, Int, TranslationFailure)]) func others(_ text: String, _ status: Int, _ expected: TranslationFailure) throws {
        #expect(try parse(error: text, status) == expected)
    }
    @Test("正文不是它的格式（多半来自反向代理）：只看状态码", arguments: [(400, .server(400)), (403, .forbidden), (429, .rateLimited), (502, .server(502))] as [(Int, TranslationFailure)]) func foreign(_ status: Int, _ expected: TranslationFailure) {
        for text in ["", "<html>Invalid API key</html>", #"{"error":null}"#] { #expect(parse(text, request(["a"]), status: status) == .failure(expected)) }
    }
    @Test("只导入系统框架与翻译公共部分；没有网络、日志、剪贴板") func sources() throws {
        let folder = (0..<3).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }.appending(path: "Sources/Plugins/Translate/Libre")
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
