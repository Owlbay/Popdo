import Foundation
import TranslateCommon
import Words

/// `POST /translate?api-version=2026-06-06`。一段一个 `inputs` 项，译文逐段对齐。
/// 不写部署、语气等选项：它们按别的方式收费。
public struct AzureVendor: TranslationVendor {
    private let systemRegion: String?
    /// - Parameter systemRegion: 系统地区，决定葡萄牙语用哪种变体；与服务里填的 Azure 区域无关。
    public init(systemRegion: String? = Locale.current.region?.identifier) { self.systemRegion = systemRegion }   // 不译：系统地区决定译成哪种变体，与界面语言无关

    public var kind: String { "azure" }
    public var isMetered: Bool { true }
    /// 条款只要求让人看出是自动翻译。
    public var credit: VendorCredit? { VendorCredit(text: tr("由微软机器翻译"), link: URL(string: "https://www.microsoft.com/translator/")) }
    public var languages: (from: [LanguageID], to: [LanguageID]) { (AzureLanguages.all, AzureLanguages.all) }

    private static let segmentLimit = 1000, characterLimit = 50_000
    /// 按 Unicode 码点计。各段分开发，没有连接用的换行。
    private func characters(_ request: TranslationRequest) -> Int { request.segments.reduce(0) { $0 + $1.unicodeScalars.count } }

    public func check(_ request: TranslationRequest, fields: VendorFields) -> TranslationFailure? {
        for language in [request.from, request.to].compactMap(\.self) where !AzureLanguages.all.contains(language) { return .unsupported(language) }
        return tooLong(request)
    }
    private func tooLong(_ request: TranslationRequest) -> TranslationFailure? {
        if request.segments.count > Self.segmentLimit { return .tooLong(count: request.segments.count, limit: Self.segmentLimit, unit: .segments) }
        let count = characters(request)
        return count > Self.characterLimit ? .tooLong(count: count, limit: Self.characterLimit, unit: .characters) : nil
    }
    public func call(_ request: TranslationRequest, fields: VendorFields) -> VendorCall {
        struct Target: Encodable { var language: String }
        struct Input: Encodable { var text: String, language: String?, targets: [Target] }
        struct Body: Encodable { var inputs: [Input] }
        let from = request.from, target = Target(language: AzureLanguages.target(request.to, region: systemRegion))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // 只有字符串，编码不会失败。
        let body = (try? encoder.encode(Body(inputs: request.segments.map { Input(text: $0, language: from, targets: [target]) }))) ?? Data()
        return VendorCall(path: "translate", query: [("api-version", "2026-06-06")], body: .json(body))
    }
    public func authenticate(_ call: VendorCall, fields: VendorFields, secret: String, now: Date, salt: String) throws(VendorMismatch) -> VendorAuth {
        var headers = ["Ocp-Apim-Subscription-Key": secret]
        // 区域资源必须带区域头，全球资源不带。填错了不替用户换别的试。
        if let region = fields.region?.trimmingCharacters(in: .whitespacesAndNewlines), !region.isEmpty { headers["Ocp-Apim-Subscription-Region"] = region }
        return VendorAuth(headers: headers)
    }
    public func costNote(_ request: TranslationRequest, fields: VendorFields) -> String { tr("\(characters(request)) 字符，F0 档免费，其他档按量计费") }

    public func parse(status: Int, body: Data, request: TranslationRequest) -> Result<TranslationOutput, TranslationFailure> {
        guard 200..<300 ~= status else { return .failure(failure(status, body, request)) }
        struct Reply: Decodable {
            struct Item: Decodable {
                struct Detected: Decodable { var language: String? }
                struct Translation: Decodable { var text: String }
                var detectedLanguage: Detected?, translations: [Translation]
            }
            var value: [Item]
        }
        // 段数对不上就不知道哪句译哪句，不能凑。
        guard let items = try? JSONDecoder().decode(Reply.self, from: body).value, items.count == request.segments.count else { return .failure(.badReply) }
        let parts = items.compactMap(\.translations.first?.text), text = parts.joined(separator: "\n")
        guard parts.count == items.count, text.contains(where: { !$0.isWhitespace }) else { return .failure(.badReply) }
        // 各段分别认语言，短的容易认错，以最长的那段为准。
        let longest = zip(request.segments, items).max { $0.0.count < $1.0.count }?.1
        return .success(TranslationOutput(text: text, segments: parts, from: request.from ?? longest?.detectedLanguage?.language.map(Languages.normalized)))
    }
    /// 业务码六位，前三位是 HTTP 状态；先看它，再看状态。
    private func failure(_ status: Int, _ body: Data, _ request: TranslationRequest) -> TranslationFailure {
        struct Reply: Decodable {
            struct Detail: Decodable { var code: Int }
            var error: Detail
        }
        let code = try? JSONDecoder().decode(Reply.self, from: body).error.code
        let unlisted = TranslationFailure.server(code ?? status)
        switch code {
        case 401000: return .refused(tr("密钥或区域不对"), .setUp)
        case 401015: return .refused(tr("这是语音服务的密钥"), .setUp)
        case 403000: return .forbidden
        case 403001: return .quota(.monthly)
        case 400050, 400072, 400077: return tooLong(request) ?? unlisted   // 没超过已知的上限，就不能写成「300 / 50,000 字符」
        case 400019: return either(request) ?? unlisted
        case 400035: return request.from.map { .unsupported($0) } ?? unlisted
        case 400036: return .unsupported(request.to)
        case let code? where code / 1000 == 429: return .rateLimited
        // 没有业务码时只能看状态。401 分不出是密钥错还是区域错。
        case nil where status == 401: return .refused(tr("密钥或区域不对"), .setUp)
        case nil where status == 429: return .rateLimited
        default: return unlisted
        }
    }
    /// 它不说是哪一门。中文、英语一定支持，恰好剩一门时才是它；源语言没指明就只可能是目标。
    private func either(_ request: TranslationRequest) -> TranslationFailure? {
        guard let from = request.from else { return .unsupported(request.to) }
        let others = [from, request.to].filter { !["en", "zh-Hans", "zh-Hant"].contains($0) }
        return others.count == 1 ? .unsupported(others[0]) : nil
    }
}
