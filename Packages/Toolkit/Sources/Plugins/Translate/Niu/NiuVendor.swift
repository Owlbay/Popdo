import Foundation
import TranslateCommon
import Words

/// 小牛翻译云平台文本翻译，`POST /v2/text/translate`，表单。各行用换行连成一个 `srcText`。不带术语表、记忆库。
public struct NiuVendor: TranslationVendor {
    public init() {}

    public var kind: String { "niutrans" }
    public var isMetered: Bool { true }
    /// 用户协议第四节第 4 条要写明这一句。官网没有英文版本，不自译。
    public var credit: VendorCredit? { VendorCredit(text: "由小牛翻译提供技术支持", link: URL(string: "https://niutrans.com")) }   // 不译：条款规定的原文
    public var languages: (from: [LanguageID], to: [LanguageID]) { (NiuLanguages.all, NiuLanguages.all) }

    private static let limit = 5000
    private func text(_ request: TranslationRequest) -> String { request.segments.joined(separator: "\n") }
    /// 官方按 Java 的 `String.length()` 数，也就是 UTF-16 码元，换行也算。
    private func count(_ request: TranslationRequest) -> Int { text(request).utf16.count }

    public func check(_ request: TranslationRequest, fields: VendorFields) -> TranslationFailure? {
        if fields.account?.isEmpty != false { return .needsSetup }
        for language in [request.from, request.to].compactMap(\.self) where !NiuLanguages.all.contains(language) { return .unsupported(language) }
        return tooLong(request)
    }
    private func tooLong(_ request: TranslationRequest) -> TranslationFailure? {
        let count = count(request)
        return count > Self.limit ? .tooLong(count: count, limit: Self.limit, unit: .characters) : nil
    }
    public func call(_ request: TranslationRequest, fields: VendorFields) -> VendorCall {
        VendorCall(path: "v2/text/translate", body: .form([("from", request.from.map(NiuLanguages.code) ?? "auto"), ("to", NiuLanguages.code(request.to)),
                                                           ("appId", fields.account ?? ""), ("srcText", text(request))]))
    }
    public func authenticate(_ call: VendorCall, fields: VendorFields, secret: String, now: Date, salt: String) throws(VendorMismatch) -> VendorAuth {
        if fields.account?.isEmpty != false { throw VendorMismatch(tr("没有应用 ID")) }
        if secret.isEmpty { throw VendorMismatch(tr("没有密钥")) }
        guard case .form(let form) = call.body else { throw VendorMismatch(tr("请求格式不对")) }
        let time = (name: "timestamp", value: "\(Int(now.timeIntervalSince1970 * 1000))")   // 毫秒
        return VendorAuth(fields: [time, ("authStr", NiuSign.sign(form + [time], secret: secret))])
    }
    public func costNote(_ request: TranslationRequest, fields: VendorFields) -> String { tr("\(count(request)) 字符，计入每天额度") }

    /// 业务错误用哪个 HTTP 状态官方没写，所以先看错误码。它的字段名官方同一页写了两种：返回值表是 `errorCode`，失败示例是 `error_code`，两种都认。
    public func parse(status: Int, body: Data, request: TranslationRequest) -> Result<TranslationOutput, TranslationFailure> {
        struct Reply: Decodable { var tgtText: String?, from: String?, errorCode: String?, error_code: String? }
        let reply = try? JSONDecoder().decode(Reply.self, from: body)
        if let code = reply?.errorCode ?? reply?.error_code, !code.isEmpty { return .failure(failure(code, request)) }
        guard 200..<300 ~= status else { return .failure(status == 429 ? .rateLimited : .server(status)) }
        let text = reply?.tgtText ?? "", parts = Segments.split(text)
        guard !parts.isEmpty else { return .failure(.badReply) }
        // 各行分别译、行数不变只在常见问题里提过一句。对不上就整块显示，不猜哪行译哪行。
        return .success(TranslationOutput(text: text, segments: parts.count == request.segments.count ? parts : nil, from: request.from ?? reply?.from.flatMap(NiuLanguages.source)))
    }
    private func failure(_ code: String, _ request: TranslationRequest) -> TranslationFailure {
        switch code {
        case "10001": return .rateLimited
        case "10003": return tooLong(request) ?? .server(10003)   // 没超过已知的上限，就不能写成「300 / 5,000 字符」
        case "13001": return .refused(tr("额度不足，或没开通文本翻译"), .changeService)
        case "13003": return .refused(tr("内容被小牛拦下了"), .changeService)
        case "13007":
            // 它不说是哪一门。中文、英语一定支持，恰好剩一门时才是它；源语言没指明，或剩下不止一门，都分不出，只报错误码。
            guard let from = request.from else { return .server(13007) }
            let others = [from, request.to].filter { !["zh-Hans", "en"].contains($0) }
            return others.count == 1 ? .unsupported(others[0]) : .server(13007)
        case "20001": return .badKey
        default: return Int(code).map { .server($0) } ?? .badReply
        }
    }
}
