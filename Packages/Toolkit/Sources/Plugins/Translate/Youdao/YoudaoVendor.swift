import Foundation
import TranslateCommon
import Words

/// 有道智云文本翻译，`POST /api`，表单。各行用换行连成一个 `q`。不带术语表、领域、发音等附加参数。
public struct YoudaoVendor: TranslationVendor {
    public init() {}

    public var kind: String { "youdao" }
    public var isMetered: Bool { true }
    public var languages: (from: [LanguageID], to: [LanguageID]) { (YoudaoLanguages.all, YoudaoLanguages.all) }

    private static let limit = 5000
    private func text(_ request: TranslationRequest) -> String { request.segments.joined(separator: "\n") }

    public func check(_ request: TranslationRequest, fields: VendorFields) -> TranslationFailure? {
        if fields.account?.isEmpty != false { return .needsSetup }
        for language in [request.from, request.to].compactMap(\.self) where !YoudaoLanguages.all.contains(language) { return .unsupported(language) }
        return tooLong(request)
    }
    private func tooLong(_ request: TranslationRequest) -> TranslationFailure? {
        let count = YoudaoSign.length(text(request))
        return count > Self.limit ? .tooLong(count: count, limit: Self.limit, unit: .characters) : nil
    }
    public func call(_ request: TranslationRequest, fields: VendorFields) -> VendorCall {
        // 不写 `strict`，它遇到中文、英文会自己换方向，译出来的就不是确认框里写的那种语言。
        VendorCall(path: "api", body: .form([("q", text(request)), ("from", request.from.map(YoudaoLanguages.code) ?? "auto"), ("to", YoudaoLanguages.code(request.to)), ("strict", "true")]))
    }
    public func authenticate(_ call: VendorCall, fields: VendorFields, secret: String, now: Date, salt: String) throws(VendorMismatch) -> VendorAuth {
        guard let account = fields.account, !account.isEmpty else { throw VendorMismatch(tr("没有应用 ID")) }
        guard !secret.isEmpty else { throw VendorMismatch(tr("没有应用密钥")) }
        guard case .form(let form) = call.body, let text = form.first(where: { $0.name == "q" })?.value else { throw VendorMismatch(tr("请求格式不对")) }
        let time = "\(Int(now.timeIntervalSince1970))"
        return VendorAuth(fields: [("appKey", account), ("salt", salt), ("curtime", time), ("signType", "v3"),
                                   ("sign", YoudaoSign.sign(text, account: account, secret: secret, salt: salt, time: time))])
    }
    public func costNote(_ request: TranslationRequest, fields: VendorFields) -> String { tr("\(YoudaoSign.length(text(request))) 字符，按用量计费") }

    /// 业务错误也是 HTTP 200，看 `errorCode`。
    public func parse(status: Int, body: Data, request: TranslationRequest) -> Result<TranslationOutput, TranslationFailure> {
        guard 200..<300 ~= status else { return .failure(status == 429 ? .rateLimited : .server(status)) }
        struct Reply: Decodable { var errorCode: String, translation: [String]?, l: String? }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: body) else { return .failure(.badReply) }
        if reply.errorCode != "0" { return .failure(failure(reply.errorCode, request)) }
        let text = (reply.translation ?? []).joined(separator: "\n"), parts = Segments.split(text)
        guard !parts.isEmpty else { return .failure(.badReply) }
        // 换行保不保留官方没写。行数对不上就整块显示，不猜哪行译哪行。
        return .success(TranslationOutput(text: text, segments: parts.count == request.segments.count ? parts : nil, from: request.from ?? reply.l.flatMap(YoudaoLanguages.source)))
    }
    private func failure(_ code: String, _ request: TranslationRequest) -> TranslationFailure {
        switch code {
        case "102":
            // 它不说是哪一门。中文、英语一定支持，恰好剩一门时才是它；源语言没指明，或剩下不止一门，都分不出，只报错误码。
            guard let from = request.from else { return .server(102) }
            let others = [from, request.to].filter { !["zh-Hans", "en"].contains($0) }
            return others.count == 1 ? .unsupported(others[0]) : .server(102)
        case "103": return tooLong(request) ?? .server(103)   // 没超过已知的上限，就不能写成「300 / 5,000 字符」
        case "108", "202": return .badKey
        case "110": return .forbidden
        case "206": return .clockSkew
        case "401": return .quota(.balance)
        case "411", "412": return .rateLimited
        default: return Int(code).map { .server($0) } ?? .badReply
        }
    }
}
