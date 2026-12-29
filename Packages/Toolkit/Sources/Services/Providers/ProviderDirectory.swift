import AppKit
import Contracts
import ExternalRequests

extension Capability where Service == any ProviderDirectory {
    /// 服务配置。组件在动作的 `requires` 或清单的 `optional` 里声明才领得到。
    public static var providers: Self { Self("external.providers") }
}

/// 连接状态：密钥与地址这一层（SVC-04）。
public enum ConnectionState: String, Codable, Sendable { case untested, ok, invalidKey, needsRetest }
/// 能力状态：这个模型能不能做这种用途。只来自测试结果或厂商列表里写明的字段，不看名字。
public enum CapabilityState: Codable, Hashable, Sendable {
    case verified, claimed, untested
    case incompatible(UnsuitableReason)
}
public struct ModelOption: Identifiable, Hashable, Sendable {
    public var id: String, state: CapabilityState
    /// 测试时确实是分段返回的。没测过为 false。
    public var streams: Bool
}
/// 一份已保存的配置，不含密钥。
public struct ProviderEntry: Identifiable, Equatable, Sendable {
    public var service: ServiceConfiguration
    public var symbol: String
    public var connection: ConnectionState
    /// 当前模型的能力。
    public var capability: CapabilityState
    public var streams: Bool
    public var models: [ModelOption]
    /// 上次成功取到列表的时间；没取过为 nil。
    public var modelsUpdated: Date?
    /// 用户在确认框里勾过「不再询问」。
    public var skipsReview: Bool
    public var id: ServiceID { service.id }
}
/// 首选菜单与「仅这次」菜单里的一项。
public struct ProviderChoice: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case ready
        /// 可以选，但设为首选之前要先测试。
        case needsTest
        /// 不能选，写在右侧的原因。
        case blocked(String)
    }
    /// nil 是系统自带。
    public var id: ServiceID?
    public var title: String, symbol: String, state: State
}

/// 表单里正在填的一份。刚测出的结果与刚取到的列表跟着它走，关掉表单就没了；保存时仍与所填内容对得上才算数。
public struct ProviderDraft: Sendable {
    /// nil 是新添加。
    public let id: ServiceID?
    public let kind: ServiceKind
    public var purpose: ServicePurpose
    public var values: [ProviderField.ID: String]
    /// 新填的密钥。nil 或空是不改；换了地址，原来的不会带过去。
    public var secret: Secret?
    public var test: ProviderTest?
    public var models: ModelList?
    public init(_ kind: ProviderKind, for purpose: ServicePurpose) {
        self.init(id: nil, kind: kind.id, purpose: purpose, values: [:])
        for field in kind.fields { values[field.id] = field.options.first?.value }
    }
    init(id: ServiceID?, kind: ServiceKind, purpose: ServicePurpose, values: [ProviderField.ID: String]) {
        self.id = id; self.kind = kind; self.purpose = purpose; self.values = values
    }
}
/// 一次测试的结果，只能由 `ProviderDirectory.test` 产生。
public struct ProviderTest: Sendable {
    public let result: Result<CapabilityState, ExternalError>
    let streams: Bool, connection: Connection?, purpose: ServicePurpose, model: String?
}
/// 一次取到的模型列表，只能由 `ProviderDirectory.refreshModels` 产生。
public struct ModelList: Sendable {
    public let updated: Date
    let models: [ModelInfo], connection: Connection
}

/// 服务配置、首选、列表与测试（CTL-07、SVC-01 至 SVC-06）。请求都经 T13 的出口，这里不联网。
/// 给组件与设置页的这一份取不到密钥，`secret(for:)` 一律抛错；取得到的只交给发送边界。
/// 同样，这一份的 `setReviewConsent` 只能收回，不能记住：记住必须发生在看过确认框之后。
@MainActor public protocol ProviderDirectory: ServiceDirectory {
    /// 只含已交付的类型与用途，按显示次序。为空就没有可添加的服务。
    var kinds: [ProviderKind] { get }
    var entries: [ProviderEntry] { get }
    /// 正在进行的外接请求数，供「只用系统自带？」写明要停几个。
    var inFlight: Int { get }
    /// 打开：待确认的预览、列表、测试与业务请求当场作废；关掉不重放（SVC-06）。
    func setSystemOnly(_ on: Bool)

    /// 系统项在前。首选指着的服务已删除或改了用途时也列出来，提示重选。
    func choices(for purpose: ServicePurpose) -> [ProviderChoice]
    /// 现在生效的首选，nil 是系统自带。它可能已经用不了：照样返回，不替用户换（SVC-01）。
    func preferred(for purpose: ServicePurpose) -> ServiceID?
    /// 只收 `.ready` 的，否则抛 `.needsSetup(原因)`，首选不变。
    func setPreferred(_ id: ServiceID?, for purpose: ServicePurpose) throws(ActionError)

    /// 已保存的一份，供编辑与重新测试。
    func draft(of id: ServiceID) -> ProviderDraft?
    /// 字段 → 原因，都没有才能保存与测试。只在本机看，不联网。
    func problems(in draft: ProviderDraft) -> [ProviderField.ID: String]
    /// 密钥留空时，已存的那把还能不能用。换了地址就不能，要重新填。
    func keepsSecret(_ draft: ProviderDraft) -> Bool
    /// 所填内容此刻的状态：改了地址、账号、密钥或模型，原来的验证当场不算。
    func status(of draft: ProviderDraft) -> (connection: ConnectionState, capability: CapabilityState)
    /// 手头这份列表，按所选用途标好能力。
    func models(for draft: ProviderDraft) -> [ModelOption]
    /// 手头这份列表是什么时候取的；没取过，或换了地址、密钥使它不再算数，为 nil。
    func modelsUpdated(for draft: ProviderDraft) -> Date?
    /// 不联网。返回新服务的编号。
    @discardableResult func save(_ draft: ProviderDraft) async throws(ActionError) -> ServiceID
    /// 相关的确认与请求当场作废，密钥、测试结果与列表一起清掉。
    func remove(_ id: ServiceID) async throws(ActionError)

    /// 只在用户点了刷新时调用。失败时旧列表原样保留。
    func refreshModels(for draft: ProviderDraft) async throws(ExternalError) -> ModelList
    /// 用合成样本测试，先弹确认框。Task 取消即停止。
    func test(_ draft: ProviderDraft, on window: NSWindow?) async -> ProviderTest
}
