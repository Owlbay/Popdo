import Foundation
import Testing
import TranslateCommon
@testable import TranslateAzure

/// 都是纯函数，用合成样本测。
@Suite struct 微软适配器 {
    private let vendor = AzureVendor(systemRegion: "CN"), fields = VendorFields(host: "api.cognitive.microsofttranslator.com")
    private func request(_ segments: [String], from: LanguageID? = nil, to: LanguageID = "zh-Hans") -> TranslationRequest {
        TranslationRequest(segments: segments, from: from, to: to, route: TranslationRoute(engine: "translate.api", service: "azure"))
    }
    private func body(_ request: TranslationRequest, _ vendor: AzureVendor? = nil) throws -> Data {
        guard case .json(let data) = (vendor ?? self.vendor).call(request, fields: fields).body else { throw CocoaError(.coderInvalidValue) }
        return data
    }

    @Test("路径、版本与正文；源语言不给就是自动认；同样的输入逐字节相同") func call() throws {
        let call = vendor.call(request(["a"]), fields: fields)
        #expect(vendor.kind == "azure" && vendor.isMetered && vendor.needsSecret && call.path == "translate")
        #expect(call.query.map(\.name) == ["api-version"] && call.query.map(\.value) == ["2026-06-06"])
        #expect(String(decoding: try body(request(["say \"hi\"", "a/b"])), as: UTF8.self)
                == #"{"inputs":[{"targets":[{"language":"zh-Hans"}],"text":"say \"hi\""},{"targets":[{"language":"zh-Hans"}],"text":"a/b"}]}"#)
        #expect(String(decoding: try body(request(["a"], from: "nb", to: "zh-Hant")), as: UTF8.self) == #"{"inputs":[{"language":"nb","targets":[{"language":"zh-Hant"}],"text":"a"}]}"#)
        let full = request(["a", "b"], from: "en")
        #expect(try body(full) == body(full))
    }
    @Test("葡萄牙语的变体照系统地区", arguments: [("BR", "pt"), ("CN", "pt"), (nil, "pt"), ("PT", "pt-pt"), ("AO", "pt-pt")] as [(String?, String)])
    func portuguese(_ region: String?, _ code: String) {
        #expect(AzureLanguages.target("pt", region: region) == code && AzureLanguages.target("en", region: region) == "en")
    }
    @Test("语言表没有重复、写法统一，「译成」里的都在；不在表里的指明是哪种") func languages() {
        #expect(Set(AzureLanguages.all).count == AzureLanguages.all.count && AzureLanguages.all.allSatisfy { Languages.normalized($0) == $0 && Languages.name($0) != $0 })
        #expect(Set(Languages.all).isSubset(of: AzureLanguages.all))
        #expect(vendor.check(request(["a"], from: "bo"), fields: fields) == .unsupported("bo") && vendor.check(request(["a"], to: "bo"), fields: fields) == .unsupported("bo"))
    }
    @Test("1,000 段、50,000 字符放行，多一个拦下") func limits() {
        #expect(vendor.check(request(Array(repeating: "a", count: 1000)), fields: fields) == nil)
        #expect(vendor.check(request(Array(repeating: "a", count: 1001)), fields: fields) == .tooLong(count: 1001, limit: 1000, unit: .segments))
        #expect(vendor.check(request([String(repeating: "a", count: 25_000), String(repeating: "译", count: 25_000)]), fields: fields) == nil)
        #expect(vendor.check(request([String(repeating: "a", count: 50_001)]), fields: fields) == .tooLong(count: 50_001, limit: 50_000, unit: .characters))
    }
    @Test("密钥放头里；填了区域带区域头，前后空白去掉，空的当没填") func auth() throws {
        let call = vendor.call(request(["a"]), fields: fields)
        func headers(_ region: String?) throws -> [String: String] {
            let auth = try vendor.authenticate(call, fields: VendorFields(host: fields.host, region: region), secret: "demo-key", now: Date(timeIntervalSince1970: 0), salt: "")
            #expect(auth.fields.isEmpty)
            return auth.headers
        }
        #expect(try headers(nil) == ["Ocp-Apim-Subscription-Key": "demo-key"] && headers("  ") == ["Ocp-Apim-Subscription-Key": "demo-key"])
        #expect(try headers(" eastasia\n") == ["Ocp-Apim-Subscription-Key": "demo-key", "Ocp-Apim-Subscription-Region": "eastasia"])
        #expect(!String(decoding: try body(request(["a"])), as: UTF8.self).contains("demo-key"))
    }
    @Test("费用一行") func cost() {
        #expect(vendor.costNote(request(["Hello, world."]), fields: fields) == "13 字符，F0 档免费，其他档按量计费")
        #expect(vendor.costNote(request([String(repeating: "a", count: 1000), String(repeating: "👍", count: 234)]), fields: fields) == "1,234 字符，F0 档免费，其他档按量计费")
    }

    private func parse(_ text: String, _ request: TranslationRequest, status: Int = 200) -> Result<TranslationOutput, TranslationFailure> { vendor.parse(status: status, body: Data(text.utf8), request: request) }
    @Test("译文逐段对齐；源语言取最长那段的，认不出就不写") func reply() throws {
        let text = #"{"value":[{"detectedLanguage":{"language":"nb","score":0.4},"translations":[{"text":"好","language":"zh-Hans"}]},{"detectedLanguage":{"language":"ja","score":1},"translations":[{"text":"权限\n不足","language":"zh-Hans"}]}]}"#
        #expect(parse(text, request(["OK", "ログインに失敗しました"])) == .success(TranslationOutput(text: "好\n权限\n不足", segments: ["好", "权限\n不足"], from: "ja")))
        #expect(try parse(text, request(["OK", "x"], from: "de")).get().from == "de")
        #expect(try parse(#"{"value":[{"translations":[{"text":"a"}]}]}"#, request(["登"])).get().from == nil)
        #expect(try parse(#"{"value":[{"detectedLanguage":{},"translations":[{"text":"a"}]}]}"#, request(["登"])).get().from == nil)
    }
    @Test("段数不符、缺译文、空译文、不是 JSON：看不懂，不凑数", arguments: [
        #"{"value":[{"translations":[{"text":"a"}]}]}"#, #"{"value":[]}"#, #"{"value":[{"translations":[{"text":"a"}]},{"translations":[]}]}"#,
        #"{"value":[{"translations":[{"text":" "}]},{"translations":[{"text":""}]}]}"#, #"[{"translations":[{"text":"a"}]},{"translations":[{"text":"b"}]}]"#, "<html>", "",
    ]) func broken(_ text: String) {
        #expect(parse(text, request(["a", "b"])) == .failure(.badReply))
    }
    @Test("没有业务码时看状态；没列的报错误码", arguments: [
        (401, "", .refused("密钥或区域不对", .setUp)), (429, "<html>", .rateLimited), (403, "", .server(403)), (400, "{}", .server(400)), (503, "", .server(503)),
        (400, #"{"error":{"code":400074}}"#, .server(400074)), (401, #"{"error":{"code":401999}}"#, .server(401999)), (500, #"{"error":{"code":500000}}"#, .server(500000)),
    ] as [(Int, String, TranslationFailure)]) func status(_ status: Int, _ text: String, _ expected: TranslationFailure) {
        #expect(parse(text, request(["a"]), status: status) == .failure(expected))
    }
    @Test("语言不支持：按代码对应源或目标，分不出就报错误码", arguments: [
        (400035, "de", "ja", .unsupported("de")), (400035, nil, "ja", .server(400035)), (400036, "de", "ja", .unsupported("ja")),
        (400019, nil, "ja", .unsupported("ja")), (400019, "en", "ja", .unsupported("ja")), (400019, "de", "zh-Hans", .unsupported("de")),
        (400019, "de", "ja", .server(400019)), (400019, "en", "zh-Hant", .server(400019)),
    ] as [(Int, String?, String, TranslationFailure)]) func unsupported(_ code: Int, _ from: String?, _ to: String, _ expected: TranslationFailure) {
        #expect(parse(#"{"error":{"code":\#(code)}}"#, request(["a"], from: from, to: to), status: 400) == .failure(expected))
    }
    @Test("太长的业务码：超过已知上限才写字数，否则报错误码", arguments: [400050, 400072, 400077]) func tooLong(_ code: Int) {
        let text = #"{"error":{"code":\#(code),"message":"x"}}"#
        #expect(parse(text, request(["a"]), status: 400) == .failure(.server(code)))
        #expect(parse(text, request([String(repeating: "a", count: 50_001)]), status: 400) == .failure(.tooLong(count: 50_001, limit: 50_000, unit: .characters)))
    }
    @Test("只导入系统框架与翻译公共部分；没有网络、日志、剪贴板") func sources() throws {
        let folder = (0..<3).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }.appending(path: "Sources/Plugins/Translate/Azure")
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
