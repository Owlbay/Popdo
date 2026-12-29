import Contracts

/// 用谁翻译：哪个引擎，外接的再加哪一份服务配置。
public struct TranslationRoute: Hashable, Sendable, Codable {
    public var engine: ComponentID
    /// 服务配置编号；系统翻译为 nil。
    public var service: String?
    public init(engine: ComponentID, service: String? = nil) { self.engine = engine; self.service = service }
    /// 首选是「系统自带」时用的那一条。
    public static let system = TranslationRoute(engine: "translate.system")
}
/// 菜单里的一条路线。
public struct RouteInfo: Sendable, Identifiable, Equatable {
    public enum State: Sendable, Equatable {
        case ready
        /// 菜单里灰显，原因写在右侧，如「密钥无效」。
        case issue(String)
        /// 「只用系统自带」开着。
        case systemOnly
    }
    public var id: TranslationRoute
    public var title: String, symbol: String
    /// 要离开本应用、须先确认的都算，包括本机上的模型服务。
    public var isExternal: Bool
    public var state: State
    /// 译文旁要写的出处。
    public var credit: VendorCredit?
    /// 密钥那一格叫 App Secret：说它不对时照这个叫。中文都叫密钥。
    public var hasAppSecret: Bool
    /// 用户对这个服务记住了确认，自动开始时可以往前走。只供预告：放不放行由发送边界决定。
    public var skipsConfirm: Bool
    public init(id: TranslationRoute, title: String, symbol: String, isExternal: Bool, state: State = .ready, credit: VendorCredit? = nil, hasAppSecret: Bool = false, skipsConfirm: Bool = false) {
        self.id = id; self.title = title; self.symbol = symbol; self.isExternal = isExternal; self.state = state; self.credit = credit; self.hasAppSecret = hasAppSecret
        self.skipsConfirm = skipsConfirm
    }
}
public struct LanguageOption: Sendable, Hashable {
    public var id: LanguageID, needsDownload: Bool
    public init(id: LanguageID, needsDownload: Bool = false) { self.id = id; self.needsDownload = needsDownload }
}

extension Identifier where Tag == CapabilityTag {
    /// 引擎组件在清单 `provides` 里写它，文字翻译因此可用，目录也凭它认出引擎。
    public static var translateEngine: Self { "translate.engine" }
}
extension Identifier where Tag == ScopeTag {
    public static var translatePanel: Self { "translate.panel" }
}
