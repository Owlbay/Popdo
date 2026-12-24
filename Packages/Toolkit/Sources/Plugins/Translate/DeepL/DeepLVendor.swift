import Foundation
import TranslateCommon

/// `POST /v2/translate`。一行一段，译文逐段对齐。不带上下文、术语表等附加参数。
public struct DeepLVendor: TranslationVendor {
    private let region: String?
    /// - Parameter region: 系统地区，决定英语、葡萄牙语用哪种变体。
    public init(region: String? = Locale.current.region?.identifier) { self.region = region }

    public var kind: String { "deepl" }
    public var isMetered: Bool { true }
    public var languages: (from: [LanguageID], to: [LanguageID]) { (DeepLLanguages.all, DeepLLanguages.all) }

    private static let segmentLimit = 50, kilobyteLimit = 128, freeHost = "api-free.deepl.com"

    public func check(_ request: TranslationRequest, fields: VendorFields) -> TranslationFailure? {
        for language in [request.from, request.to].compactMap(\.self) where !DeepLLanguages.all.contains(language) { return .unsupported(language) }
        if request.segments.count > Self.segmentLimit { return .tooLong(count: request.segments.count, limit: Self.segmentLimit, unit: .segments) }
        return tooLarge(request)
    }
    /// 上限算的是编码后的整个请求体，引号、换行的转义都在内。不足 1 KB 进成 1，超一个字节也看得出来。
    private func tooLarge(_ request: TranslationRequest) -> TranslationFailure? {
        let count = body(request).count
        return count > Self.kilobyteLimit << 10 ? .tooLong(count: (count + 1023) >> 10, limit: Self.kilobyteLimit, unit: .kilobytes) : nil
    }
    private func body(_ request: TranslationRequest) -> Data {
        struct Body: Encodable { var text: [String], source_lang: String?, target_lang: String }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // 只有字符串，编码不会失败。
        return (try? encoder.encode(Body(text: request.segments, source_lang: request.from.map(DeepLLanguages.source), target_lang: DeepLLanguages.target(request.to, region: region)))) ?? Data()
    }
    public func call(_ request: TranslationRequest, fields: VendorFields) -> VendorCall { VendorCall(path: "v2/translate", body: .json(body(request))) }

    public func authenticate(_ call: VendorCall, fields: VendorFields, secret: String, now: Date, salt: String) throws(VendorMismatch) -> VendorAuth {
        // 免费密钥以 `:fx` 结尾。发错主机必然被拒，也不去试另一个（API-01）。
        let isFreeKey = secret.hasSuffix(":fx"), isFreePlan = fields.host == Self.freeHost
        if isFreeKey != isFreePlan { throw VendorMismatch(isFreeKey ? "密钥是 Free 的，套餐选了 Pro" : "密钥是 Pro 的，套餐选了 Free") }
        return VendorAuth(headers: ["Authorization": "DeepL-Auth-Key \(secret)"])
    }
    /// 按 Unicode 码点计费。
    public func costNote(_ request: TranslationRequest, fields: VendorFields) -> String {
        let count = request.segments.joined(separator: "\n").unicodeScalars.count
        return "\(count.formatted()) 字符，" + (fields.host == Self.freeHost ? "计入每月额度" : "按用量计费")
    }
    public func parse(status: Int, body: Data, request: TranslationRequest) -> Result<TranslationOutput, TranslationFailure> {
        switch status {
        case 200..<300: break
        case 401, 403: return .failure(.badKey)
        case 413: return .failure(tooLarge(request) ?? .server(status))   // 没超过已知的上限，就不能写成「1 / 128 KB」
        case 429, 529: return .failure(.rateLimited)
        case 456: return .failure(.quota(.monthly))
        default: return .failure(.server(status))
        }
        struct Reply: Decodable {
            struct Item: Decodable { var detected_source_language: String?, text: String }
            var translations: [Item]
        }
        // 段数对不上就不知道哪句译哪句，不能凑。
        guard let items = try? JSONDecoder().decode(Reply.self, from: body).translations, items.count == request.segments.count else { return .failure(.badReply) }
        let parts = items.map(\.text), text = parts.joined(separator: "\n")
        guard text.contains(where: { !$0.isWhitespace }) else { return .failure(.badReply) }
        // 各段分别认语言，短的容易认错，以最长的那段为准。
        let longest = zip(request.segments, items).max { $0.0.count < $1.0.count }?.1
        return .success(TranslationOutput(text: text, segments: parts, from: request.from ?? longest?.detected_source_language.flatMap(DeepLLanguages.detected)))
    }
}
