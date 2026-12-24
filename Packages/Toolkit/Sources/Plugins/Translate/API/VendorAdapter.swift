import ExternalRequests
import Foundation
import Providers
import TranslateCommon

/// 把任何一家 `TranslationVendor` 接到公共出口上。请求记在自己身上，不走 `Input`：解析回复时要对着它看。
struct VendorAdapter: ExternalAdapter {
    let vendor: any TranslationVendor, request: TranslationRequest
    /// 测试用的合成样本，确认框不列语言。
    var isSample = false
    /// 源语言是自动时本机认出来的，只写在确认框里，不发出去。
    var detected: LanguageID?

    func draft(_ input: Void, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft {
        let fields = VendorFields(service)
        if vendor.check(request, fields: fields) != nil { throw .malformed }   // 引擎先查过，走不到这里；守着不让超限的发出去
        let call = vendor.call(request, fields: fields)
        let body: RequestBody = switch call.body {
        case .json(let data): .data(data, contentType: "application/json")
        case .form(let fields): .form(fields.map(FormField.init))
        }
        let source = request.from.map(Languages.name) ?? detected.map { "\(Languages.name($0))（自动）" } ?? "自动检测"
        return RequestDraft(path: call.path, body: body, content: .text(request.segments.joined(separator: "\n")),
                            details: isSample ? [] : [ReviewRow("语言", "\(source) → \(Languages.name(request.to))")],
                            fee: ServiceFee(vendor.costNote(request, fields: fields), mayCharge: vendor.isMetered))
    }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication {
        guard let secret else { throw .unauthorized }
        let fields = VendorFields(service), auth: VendorAuth
        do throws(VendorMismatch) { auth = try vendor.authenticate(vendor.call(request, fields: fields), fields: fields, secret: secret.value, now: date, salt: UUID().uuidString) } catch { throw .rejected(error.text) }
        return Authentication(headers: auth.headers, fields: auth.fields.map(FormField.init))
    }
    /// 业务失败也当结果交出去：段数、上限这些，公共出口的错误里写不下。
    func reader() -> WholeResponse<Result<TranslationOutput, TranslationFailure>> {
        WholeResponse { [vendor, request] in vendor.parse(status: 200, body: $0, request: request) }
    }
    func failure(status: Int, body: Data) -> ExternalError {
        guard case .failure(let failure) = vendor.parse(status: status, body: body, request: request) else { return .server(status) }
        return ExternalError(failure, status: status)
    }
}
extension VendorFields {
    init(_ service: ServiceConfiguration) { self.init(host: service.endpoint.host, account: service.account) }
}

extension ProviderSupport {
    /// 让一家厂商出现在「添加服务」里。测试与业务走同一个适配器。
    public static func translation(_ kind: ProviderKind, by vendor: any TranslationVendor) -> ProviderSupport {
        let sample = TranslationRequest(segments: ["Hello, world."], from: "en", to: "zh-Hans", route: TranslationRoute(engine: TranslateAPIComponent.manifest.id))
        return ProviderSupport(kind, for: .translate, adapter: VendorAdapter(vendor: vendor, request: sample, isSample: true), sample: {}) { result throws(ExternalError) in
            do throws(TranslationFailure) { _ = try result.get() } catch { throw ExternalError(error, status: 200) }
            return ProviderVerdict()
        }
    }
}

extension ExternalError {
    init(_ failure: TranslationFailure, status: Int) {
        self = switch failure {
        case .badKey: .unauthorized
        case .forbidden: .forbidden
        case .rateLimited: .rateLimited
        case .quota(.monthly): .quotaExceeded
        case .quota(.balance): .insufficientBalance
        case .clockSkew: .rejected("电脑时间不准")
        // 厂商没点名的 402 就是它本来的意思。401、403 不照搬公共归类：有道的业务错误都走 200，这两个状态说明不了密钥或账户。
        case .server(402?) where status == 402: .insufficientBalance
        case .server(let code?): .server(code)
        default: 200..<300 ~= status ? .badResponse : .server(status)
        }
    }
}
extension TranslationFailure {
    init(_ error: ExternalError) {
        self = switch error {
        case .systemOnly: .systemOnly
        case .disabled, .noService, .stale: .engineClosed   // 服务删了或改了
        case .badAddress, .insecureAddress, .unsuitable, .malformed, .rejected: .needsSetup
        case .offline: .offline
        case .unreachable: .unreachable
        case .redirected: .redirected
        case .unauthorized: .badKey
        case .forbidden: .forbidden
        case .rateLimited: .rateLimited
        case .quotaExceeded: .quota(.monthly)
        case .insufficientBalance: .quota(.balance)
        case .server(let status): .server(status)
        case .noReply(let mayCharge): .timeout(billed: mayCharge)
        case .badResponse: .badReply
        case .cancelled: .cancelled
        }
    }
}
