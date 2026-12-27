import Foundation
import TranslateCommon
import Words

/// Cloud Translation Basic，`POST /language/translate/v2`。一行一段，译文逐段对齐。
/// 不带 `model`：免费的只有默认模型。
public struct GoogleVendor: TranslationVendor {
    public init() {}

    public var kind: String { "google" }
    public var isMetered: Bool { true }
    public var languages: (from: [LanguageID], to: [LanguageID]) { (GoogleLanguages.all, GoogleLanguages.all) }
    /// 条款要求它给的图紧挨任何译文，图与链接都是署名页指定的。
    public var credit: VendorCredit? {
        VendorCredit(text: tr("由 Google 翻译提供支持"), image: "GoogleTranslateCredit", link: URL(string: "http://translate.google.com"), mustStay: true)
    }

    private static let segmentLimit = 128, byteLimit = 100_000

    public func check(_ request: TranslationRequest, fields: VendorFields) -> TranslationFailure? {
        for language in [request.from, request.to].compactMap(\.self) where !GoogleLanguages.all.contains(language) { return .unsupported(language) }
        return tooLong(request)
    }
    /// 字节数算的是编码后的整个正文，转义都在内。不足 1 KB 进成 1，超一个字节也看得出来。
    private func tooLong(_ request: TranslationRequest) -> TranslationFailure? {
        if request.segments.count > Self.segmentLimit { return .tooLong(count: request.segments.count, limit: Self.segmentLimit, unit: .segments) }
        let count = body(request).count
        return count > Self.byteLimit ? .tooLong(count: (count + 999) / 1000, limit: Self.byteLimit / 1000, unit: .kilobytes) : nil
    }
    private func body(_ request: TranslationRequest) -> Data {
        // `format` 不写就当成 HTML，`&` 会译成 `&amp;`。
        struct Body: Encodable { var q: [String], source: String?, target: String, format = "text" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // 只有字符串，编码不会失败。
        return (try? encoder.encode(Body(q: request.segments, source: request.from.map(GoogleLanguages.code), target: GoogleLanguages.code(request.to)))) ?? Data()
    }
    public func call(_ request: TranslationRequest, fields: VendorFields) -> VendorCall { VendorCall(path: "language/translate/v2", body: .json(body(request))) }

    /// 官方也收网址里的 `key`，但网址会进日志。
    public func authenticate(_ call: VendorCall, fields: VendorFields, secret: String, now: Date, salt: String) throws(VendorMismatch) -> VendorAuth {
        VendorAuth(headers: ["x-goog-api-key": secret])
    }
    /// 按 Unicode 码点计费，空格也算；各行分开发，换行没有发出去。
    public func costNote(_ request: TranslationRequest, fields: VendorFields) -> String {
        tr("\(request.segments.reduce(0) { $0 + $1.unicodeScalars.count }) 字符，每月超出 50 万会扣费")
    }
    public func parse(status: Int, body: Data, request: TranslationRequest) -> Result<TranslationOutput, TranslationFailure> {
        guard 200..<300 ~= status else { return .failure(failure(status, body, request)) }
        struct Reply: Decodable {
            struct List: Decodable { var translations: [Item] }
            struct Item: Decodable { var translatedText: String, detectedSourceLanguage: String? }
            var data: List
        }
        // 段数对不上就不知道哪句译哪句，不能凑。
        guard let items = try? JSONDecoder().decode(Reply.self, from: body).data.translations, items.count == request.segments.count else { return .failure(.badReply) }
        let parts = items.map(\.translatedText), text = parts.joined(separator: "\n")
        guard text.contains(where: { !$0.isWhitespace }) else { return .failure(.badReply) }
        // 各段分别认语言，短的容易认错，以最长的那段为准。
        let longest = zip(request.segments, items).max { $0.0.count < $1.0.count }?.1
        return .success(TranslationOutput(text: text, segments: parts, from: request.from ?? longest?.detectedSourceLanguage.flatMap(GoogleLanguages.detected)))
    }
    private func failure(_ status: Int, _ body: Data, _ request: TranslationRequest) -> TranslationFailure {
        // `details` 里各项的形状不一样，也可能整个没有，逐项取，取不到不影响别的。
        let error = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["error"] as? [String: Any]
        let reasons = (error?["details"] as? [Any] ?? []).compactMap { ($0 as? [String: Any])?["reason"] as? String }
        func says(_ text: String) -> Bool { status == 403 && (error?["message"] as? String)?.contains(text) == true }
        // 这个上限是用户自己在谷歌云设的，不是免费额度用完：超出免费额度它照常翻译、照常扣费。
        if says("Daily Limit Exceeded") { return .refused(tr("到了你设的每日上限"), .setUp) }
        // 文档说限流用 403，实际也有 429。
        if status == 429 || reasons.contains("RATE_LIMIT_EXCEEDED") || says("User Rate Limit Exceeded") { return .rateLimited }
        for reason in reasons {
            switch reason {
            case "API_KEY_INVALID": return .badKey
            case "SERVICE_DISABLED": return .refused(tr("没开启 Cloud Translation"), .setUp)
            case "BILLING_DISABLED": return .refused(tr("结算账号没开或已关闭"), .setUp)
            case "API_KEY_SERVICE_BLOCKED": return .refused(tr("这个密钥不许用于翻译"), .setUp)
            default: continue
            }
        }
        return switch status {
        case 400: tooLong(request) ?? .server(status)   // 没超过已知的上限，就不能写成太长
        case 403: .forbidden
        case 500 where request.from == nil: .unknownLanguage   // 它认不出源语言时就回这个
        default: .server(status)
        }
    }
}
