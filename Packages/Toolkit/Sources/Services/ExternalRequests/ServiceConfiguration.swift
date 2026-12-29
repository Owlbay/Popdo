import Contracts
import CryptoKit
import Foundation

public enum ServiceTag {}
public enum ServiceKindTag {}
public typealias ServiceID = Identifier<ServiceTag>
/// 厂商协议，如 "deepl"。由各适配器自己定名。
public typealias ServiceKind = Identifier<ServiceKindTag>
/// 一份服务配置只管一种用途（SVC-02）。
public enum ServicePurpose: String, Codable, Sendable, CaseIterable { case ocr, translate, transcribe }

/// 请求发往哪里。能造出来就已经校验过：远端一定是 HTTPS，只有写明的本机地址可以用 HTTP。
public struct ServiceEndpoint: Hashable, Sendable {
    public let url: URL
    /// 给用户看的主机，非默认端口带在后面。国际化域名显示成 punycode，免得形近字冒充。
    public let host: String
    public let isLoopback: Bool
    /// 凭据绑定到它：换了协议、主机或端口，旧密钥就不再可用。
    public var origin: String { "\(url.scheme!)://\(host)" }

    /// 服务器自己决定不了去处，所以账号、查询和片段一律不收，查询参数由适配器另给。
    public init(_ text: String) throws(ExternalError) {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = parts.encodedHost?.lowercased(), !host.isEmpty, host != "[]",
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { throw .badAddress }
        isLoopback = Self.isLoopback(host)
        guard scheme == "https" || isLoopback else { throw .insecureAddress }
        parts.scheme = scheme; parts.encodedHost = host
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        guard let url = parts.url else { throw .badAddress }
        self.url = url
        self.host = host + (parts.port.map { ":\($0)" } ?? "")
    }
    /// 只认规范写法。`127.1`、十进制整数这类变体系统也会解析到别处，一律当远端。
    private static func isLoopback(_ host: String) -> Bool {
        if host == "localhost" || host == "[::1]" { return true }
        var address = in_addr()
        return host.split(separator: ".").count == 4 && inet_pton(AF_INET, host, &address) == 1 && UInt32(bigEndian: address.s_addr) >> 24 == 127
    }

    /// 在这个地址后面接路径与查询。主机、端口、协议因此只能来自配置，适配器改不了。
    func url(path: String, query: [URLQueryItem]) throws(ExternalError) -> URL {
        let steps = path.split(separator: "/", omittingEmptySubsequences: true)
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), !steps.contains(where: { $0 == ".." || $0 == "." }) else { throw .malformed }
        if !steps.isEmpty {
            var base = parts.percentEncodedPath
            while base.hasSuffix("/") { base.removeLast() }
            guard let tail = steps.joined(separator: "/").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { throw .malformed }
            parts.percentEncodedPath = base + "/" + tail
        }
        if !query.isEmpty {
            parts.queryItems = query
            // 系统不编码加号，多数服务器却把它读成空格。
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = parts.url else { throw .malformed }
        return url
    }
}

/// 钥匙串里某份专属密钥的引用。偏好与配置里只有它，没有密钥本身。
public struct CredentialReference: Hashable, Codable, Sendable {
    public var id: String
    /// 换一次密钥加一。旧确认、旧验证据此失效。
    public var version: Int
    /// 存密钥时的 `ServiceEndpoint.origin`。与现在的地址对不上就不取用，也不发送。
    public var origin: String
    public init(id: String, version: Int, origin: String) { self.id = id; self.version = version; self.origin = origin }
}

/// 取出来的密钥，只在发送前交给适配器一次。打印、转储都看不到内容。
public struct Secret: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let value: String
    public init(_ value: String) { self.value = value }
    public var description: String { "<密钥>" }   // 不译：只会出现在日志与调试里
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// 一份服务配置此刻的样子。除名称外任何一项变化，都会使已有的确认和在途请求作废。
public struct ServiceConfiguration: Hashable, Sendable, Identifiable {
    public var id: ServiceID
    public var name: String
    public var kind: ServiceKind
    public var purpose: ServicePurpose
    public var endpoint: ServiceEndpoint
    public var region: String?
    /// 应用 ID 这类不保密的账号。
    public var account: String?
    public var credential: CredentialReference?
    public var model: String?
    /// 单张图片最多多少字节，发送前就能说「12 MB，服务上限 10 MB」。nil 是没有把握：照常发送，超了由服务说。
    /// 随种类走（`ProviderKind.imageLimit`），不是用户填的，也不存盘。
    public var imageLimit: Int?
    public init(id: ServiceID, name: String, kind: ServiceKind, purpose: ServicePurpose, endpoint: ServiceEndpoint,
                region: String? = nil, account: String? = nil, credential: CredentialReference? = nil, model: String? = nil, imageLimit: Int? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.purpose = purpose; self.endpoint = endpoint
        self.region = region; self.account = account; self.credential = credential; self.model = model; self.imageLimit = imageLimit
    }
    /// 只改名不影响已经发出的请求。
    func isSame(as other: ServiceConfiguration?) -> Bool {
        guard var other else { return false }
        other.name = name
        return self == other
    }
}

/// 用户勾过的「以后发给它不再询问」。只有发送边界造得出；里面是当时那份配置与 `ExternalCall.reviewKey` 的摘要，对不上就要重新询问。
public struct ReviewConsent: Hashable, Codable, Sendable {
    private let digest: String
    /// 名称不算；图片上限随种类走，也不算。
    init(_ service: ServiceConfiguration, key: String) {
        let credential = service.credential
        let parts = [service.kind.rawValue, service.purpose.rawValue, service.endpoint.url.absoluteString, service.region, service.account,
                     credential?.id, credential.map { String($0.version) }, credential?.origin, service.model, key]
        // 先编成 JSON：直接拼起来，相邻两项的字挪个位置也会相同。
        digest = SHA256.hash(data: try! JSONEncoder().encode(parts)).map { String(format: "%02x", $0) }.joined()
    }
}

/// 服务配置、密钥与「只用系统自带」的唯一出处（T14）。发送边界每一步都向它重新核对，不信调用方带来的副本。
@MainActor public protocol ServiceDirectory: AnyObject {
    /// 只用系统自带：业务、列表、测试全部不许发，本机地址也不行。
    var isSystemOnly: Bool { get }
    /// 已删除返回 nil。正在添加、还没保存的那份也要能查到，否则没法先测试再保存。
    func configuration(of id: ServiceID) -> ServiceConfiguration?
    /// 只读本机钥匙串。取不到抛 `.unauthorized`。
    func secret(for credential: CredentialReference) async throws(ExternalError) -> Secret
    /// 用户对这个服务勾过的「不再询问」。
    func reviewConsent(of id: ServiceID) -> ReviewConsent?
    /// 记住，或收回（nil）。只有发送边界能记住；配置除名称外一变、服务一删，目录自己清掉。
    func setReviewConsent(_ consent: ReviewConsent?, of id: ServiceID)
    /// 上面任何一项变化时**当场**发出，不要合并或延后：开了又关「只用系统自带」，旧确认也必须作废。
    var changes: ChangeSignal { get }
}
extension ServiceDirectory {
    /// 发给它的短文字此刻会不会不问就放行，供界面预告。真正放不放行以 `ExternalClient.confirm` 为准。
    /// - Parameter key: 与 `ExternalCall.reviewKey` 填同一份。
    public func skipsReview(of id: ServiceID, key: String = "") -> Bool {
        guard !isSystemOnly, let service = configuration(of: id), service.purpose == .translate else { return false }
        return reviewConsent(of: id) == ReviewConsent(service, key: key)
    }
}
