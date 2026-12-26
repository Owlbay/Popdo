import Contracts
import Foundation
import Words

/// 这个服务或模型做不了的原因。它会随测试结论存进配置，所以存代号，显示时才变成字。
public enum UnsuitableReason: Hashable, Sendable, Codable {
    case noImages, sampleUnread, noModel
    /// 没有代号的：适配器当场算出来的，如「5,312 / 5,000 字符」；或存着却认不出的。原样显示。
    case other(String)

    public var text: String {
        switch self {
        case .noImages: tr("不收图片")
        case .sampleUnread: tr("认不出样图")
        case .noModel: tr("没有选模型")
        case .other(let text): text
        }
    }
    private var stored: String {
        switch self {
        case .noImages: "noImages"
        case .sampleUnread: "sampleUnread"
        case .noModel: "noModel"
        case .other(let text): text
        }
    }
    /// 落盘仍是一个字符串，外面的结构不变：旧版存的读得出，换回旧版也不会整份读不出。
    public init(from decoder: any Decoder) throws {
        let stored = try decoder.singleValueContainer().decode(String.self)
        self = switch stored {
        case "noImages", "不收图片": .noImages   // 不译：旧版存的就是这几句
        case "sampleUnread", "认不出样图": .sampleUnread   // 不译：同上
        case "noModel", "没有选模型": .noModel   // 不译：同上
        default: .other(stored)
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(stored)
    }
}

/// 外接请求的非成功终态。带文字的几种由适配器给出界面文案，不得放进厂商返回的原文。
public enum ExternalError: Error, Sendable, Equatable {
    case cancelled
    /// 发起的组件已停用。
    case disabled(ComponentID)
    case systemOnly
    /// 确认之后内容、参数或服务变了，或这次确认已经用过。要重新确认。
    case stale
    /// 服务已删除。
    case noService
    case badAddress, insecureAddress
    /// 发送前就不合适，或对方说做不了。
    case unsuitable(UnsuitableReason)
    /// 适配器给的请求不合规则，没有发送。
    case malformed
    case offline
    case unreachable
    /// 服务要求转到别的地址。不跟随。
    case redirected
    case unauthorized, forbidden, rateLimited, quotaExceeded
    /// 按余额扣的账户没钱了。`quotaExceeded` 是这个月的额度用完，下个月自己会恢复，两者的出路不同。
    case insufficientBalance
    /// HTTP 状态码。
    case server(Int)
    /// 可能已经发到，但没有收到完整结果。
    case noReply(mayCharge: Bool)
    case badResponse
    /// 厂商的其他业务错误，如「电脑时间不准」。
    case rejected(String)

    /// 适配器没有特别处理时，按 HTTP 状态归类。
    public init(status: Int) {
        self = switch status {
        case 401: .unauthorized
        case 402: .insufficientBalance
        case 403: .forbidden
        case 429: .rateLimited
        default: .server(status)
        }
    }

    private static var appSecret: String { tr(key: .init("secret.app", defaultValue: "密钥", comment: "放在句子里；有道的那一格叫 App Secret")) }
    /// 一句原因，不带句号。
    /// - Parameter hasAppSecret: 密钥那一格叫 App Secret（有道），报错也这么叫。
    public func text(service name: String, purpose: ServicePurpose, hasAppSecret: Bool = false) -> String {
        switch self {
        case .cancelled: tr("已取消")
        case .disabled: tr("功能未开启")
        case .systemOnly: tr("已设为只用系统自带")
        case .stale: tr("内容或服务变了")
        case .noService: tr("服务已删除")
        case .badAddress: tr("地址无效")
        case .insecureAddress: tr("不是本机地址，要用 https")
        case .unsuitable(let reason): reason.text
        case .rejected(let text): text
        case .malformed: tr("没有发送：请求格式不对")
        case .offline: tr("没有网络")
        case .unreachable: tr("\(name.spaced)连不上")
        case .redirected: tr("\(name.spaced)要转到别的地址，没有继续")
        case .unauthorized where hasAppSecret: tr("\(name.spaced)不接受这个\(Self.appSecret)")
        case .unauthorized: tr("\(name.spaced)不接受这个密钥")
        case .forbidden:
            switch purpose {
            case .ocr: tr("账户没开通识字")
            case .translate: tr("账户没开通文本翻译")
            case .transcribe: tr("账户没开通转写")
            }
        case .rateLimited: tr("\(name.spaced)请求太频繁")
        case .quotaExceeded: tr("\(name.spaced)额度用完了")
        case .insufficientBalance: tr("\(name.spaced)余额不足")
        case .server(let status): tr("\(name.spaced)出错（\(String(status))）")
        case .noReply(mayCharge: true): tr("没收到结果，可能已计费")
        case .noReply(mayCharge: false): tr("没收到完整结果，服务可能已处理过")
        case .badResponse: tr("\(name.spaced)出错（返回格式不对）")
        }
    }
    /// 分两行写时的标题与说明。一句就说完的没有说明。
    public func lines(service name: String, purpose: ServicePurpose) -> (title: String, detail: String?) {
        switch self {
        case .noReply(mayCharge: true): (tr("没收到结果"), tr("可能已计费"))
        case .noReply(mayCharge: false): (tr("没收到完整结果"), tr("服务可能已处理过"))
        default: (text(service: name, purpose: purpose), nil)
        }
    }
    /// 组件的 `perform` 只能抛契约里的错误。
    public func actionError(service name: String, purpose: ServicePurpose) -> ActionError {
        switch self {
        case .cancelled: .cancelled
        case .disabled(let component): .disabled(component)
        case .stale: .stale
        case .systemOnly, .noService: .needsSetup(text(service: name, purpose: purpose))
        default: .failed(.external, text(service: name, purpose: purpose))
        }
    }
    /// 写进日志的类别，不含任何文字内容。
    var code: String {
        switch self {
        case .cancelled: "cancelled"
        case .disabled: "disabled"
        case .systemOnly: "systemOnly"
        case .stale: "stale"
        case .noService: "noService"
        case .badAddress, .insecureAddress: "address"
        case .unsuitable: "unsuitable"
        case .malformed: "malformed"
        case .offline: "offline"
        case .unreachable: "unreachable"
        case .redirected: "redirected"
        case .unauthorized: "unauthorized"
        case .forbidden: "forbidden"
        case .rateLimited: "rateLimited"
        case .quotaExceeded: "quotaExceeded"
        case .insufficientBalance: "insufficientBalance"
        case .server: "server"
        case .noReply: "noReply"
        case .badResponse: "badResponse"
        case .rejected: "rejected"
        }
    }

    /// 系统网络错误只取类别。原错误里带着完整地址，不能往外传。
    init(_ error: any Error, mayCharge: Bool) {
        if case .noReply? = error as? ExternalError { self = .noReply(mayCharge: mayCharge); return }   // 断流由解析方发现，收不收费只有这里知道
        if let error = error as? ExternalError { self = error; return }
        if error is CancellationError { self = .cancelled; return }
        self = switch (error as? URLError)?.code {
        case .cancelled: .cancelled
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: .offline
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed, .appTransportSecurityRequiresSecureConnection,
             .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid: .unreachable
        // 其余都说不准对方收到没有，按收到了算。
        default: .noReply(mayCharge: mayCharge)
        }
    }
}

extension String {
    /// 放在中文前的名字。中文与西文之间空一格：「DeepL 出错」「本机模型出错」；别的语言由句子自己空。
    var spaced: String { Words.language == .zhHans && last?.isASCII == true ? self + " " : self }
}
