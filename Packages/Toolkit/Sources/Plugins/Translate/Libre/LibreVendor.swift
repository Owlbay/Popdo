import Foundation
import TranslateCommon
import Words

/// 用户自己装的 LibreTranslate，`POST /translate`，表单。地址由用户填，密钥可以没有。
public struct LibreVendor: TranslationVendor {
    public init() {}

    public var kind: String { "libretranslate" }
    public var isMetered: Bool { false }
    public var needsSecret: Bool { false }
    public var languages: (from: [LanguageID], to: [LanguageID]) { (LibreLanguages.all, LibreLanguages.all) }

    /// 长度上限每台服务器自己定，查不到，超了由它说。
    public func check(_ request: TranslationRequest, fields: VendorFields) -> TranslationFailure? {
        [request.from, request.to].compactMap(\.self).first { !LibreLanguages.all.contains($0) }.map { .unsupported($0) }
    }
    public func call(_ request: TranslationRequest, fields: VendorFields) -> VendorCall {
        // `q` 写几次它只认第一个，其余悄悄丢掉，所以各行连成一个。
        VendorCall(path: "translate", body: .form([("q", request.segments.joined(separator: "\n")), ("source", request.from.map(LibreLanguages.code) ?? "auto"),
                                                   ("target", LibreLanguages.code(request.to)), ("format", "text")]))
    }
    public func authenticate(_ call: VendorCall, fields: VendorFields, secret: String, now: Date, salt: String) throws(VendorMismatch) -> VendorAuth {
        VendorAuth(fields: secret.isEmpty ? [] : [("api_key", secret)])
    }
    public func costNote(_ request: TranslationRequest, fields: VendorFields) -> String { tr("由这台服务器决定") }

    public func parse(status: Int, body: Data, request: TranslationRequest) -> Result<TranslationOutput, TranslationFailure> {
        guard 200..<300 ~= status else { return .failure(failure(status, body, request)) }
        struct Reply: Decodable {
            struct Detected: Decodable { var language: String }
            var translatedText: String, detectedLanguage: Detected?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: body) else { return .failure(.badReply) }
        let parts = Segments.split(reply.translatedText)
        guard !parts.isEmpty else { return .failure(.badReply) }
        // 行数对不上就整块显示，不猜哪行译哪行。
        return .success(TranslationOutput(text: reply.translatedText, segments: parts.count == request.segments.count ? parts : nil, from: request.from ?? reply.detectedLanguage.map { LibreLanguages.id($0.language) }))
    }
    /// 它没有错误码，只有一句英文 `error`，只用来归类，不给用户看。
    private func failure(_ status: Int, _ body: Data, _ request: TranslationRequest) -> TranslationFailure {
        struct Reply: Decodable { var error: String }
        let text = (try? JSONDecoder().decode(Reply.self, from: body))?.error ?? ""
        switch status {
        case 429: return .rateLimited
        case 403: return text.contains("Invalid API key") ? .badKey : text.contains("Too many request limits violations") ? .rateLimited : .forbidden
        case 400:
            if text.contains("to get an API key") { return .badKey }
            // 对方给的两个数说不通，就不能写成「300 / 5,000 字符」。
            if let numbers = text.firstMatch(of: #/(\d+)\D*exceeds text limit\D*(\d+)/#), let count = Int(numbers.1), let limit = Int(numbers.2), count > limit {
                return .tooLong(count: count, limit: limit, unit: .characters)
            }
            if text.contains("is not available as a target language") { return .unsupported(request.to) }
            if let code = text.firstMatch(of: #/([A-Za-z-]+)\W*is not supported/#)?.1, let language = [request.from, request.to].compactMap(\.self).first(where: { $0 == LibreLanguages.id(String(code)) }) {
                return .unsupported(language)
            }
            return .server(status)
        default: return .server(status)
        }
    }
}
