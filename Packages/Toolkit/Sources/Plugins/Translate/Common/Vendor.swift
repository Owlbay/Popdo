import Contracts
import Foundation

/// 厂商适配器：纯数据进、纯数据出（CTL-07）。它拿不到网络、钥匙串、日志和主机；发不发、发几次由公共出口决定。
/// 加一家：新目标里写一个它，登记处加一行。各家互不导入。
public protocol TranslationVendor: Sendable {
    /// 与服务类型编号一致，如 `deepl`。
    var kind: String { get }
    /// 收不收费。没收到结果时据此提醒可能已计费。
    var isMetered: Bool { get }
    /// 静态表，不联网。中文写明简繁，其余不带地区。
    var languages: (from: [LanguageID], to: [LanguageID]) { get }
    /// 发之前就知道不行的：语言、长度。`request.from` 为 nil 是交给厂商自己认。
    func check(_ request: TranslationRequest, fields: VendorFields) -> TranslationFailure?
    /// 同样的输入必须得到逐字节相同的结果：确认时与发送时各生成一次来比对。
    func call(_ request: TranslationRequest, fields: VendorFields) -> VendorCall
    /// 确认之后、发出之前调用一次；只有这时拿得到密钥。时间戳、随机数、签名都在这里算。
    /// 密钥与配置对不上就抛出，请求不会发出。
    func authenticate(_ call: VendorCall, fields: VendorFields, secret: String, now: Date, salt: String) throws(VendorMismatch) -> VendorAuth
    /// 确认框「费用」一行。
    func costNote(_ request: TranslationRequest, fields: VendorFields) -> String
    /// HTTP 状态和业务错误码都要看（API-03）。
    func parse(status: Int, body: Data, request: TranslationRequest) -> Result<TranslationOutput, TranslationFailure>
}

/// 服务配置里不保密的几项。
public struct VendorFields: Sendable, Equatable {
    /// 主机，如 `api-free.deepl.com`。只供核对，改不了去处。
    public var host: String
    /// 应用 ID 这类账号。
    public var account: String?
    public init(host: String, account: String? = nil) { self.host = host; self.account = account }
}
/// 一律是 POST；主机取自服务配置。
public struct VendorCall: Sendable {
    public enum Body: Sendable { case json(Data), form([(name: String, value: String)]) }
    public var path: String
    /// 不含时间戳、随机数、密钥与签名。
    public var body: Body
    public init(path: String, body: Body) { self.path = path; self.body = body }
}
public struct VendorAuth: Sendable {
    public var headers: [String: String]
    /// 追加在 `form` 正文之后，不许与正文里的重名。
    public var fields: [(name: String, value: String)]
    public init(headers: [String: String] = [:], fields: [(name: String, value: String)] = []) { self.headers = headers; self.fields = fields }
}
/// 哪一项配置对不上，如「密钥是 Free 的，套餐选了 Pro」。原样给用户看，不得带密钥。
public struct VendorMismatch: Error, Sendable, Equatable {
    public var text: String
    public init(_ text: String) { self.text = text }
}

extension Capability where Service == [any TranslationVendor] {
    /// 装着的厂商适配器，由登记处给出。
    public static var translationVendors: Self { Self("translate.vendors") }
}
