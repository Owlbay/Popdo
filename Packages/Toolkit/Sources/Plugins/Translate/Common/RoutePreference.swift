import Contracts

public enum PreferredRoute: Sendable, Equatable { case builtIn, service(String) }
/// 「服务」页里翻译的首选。它可能已经用不了：照样返回，不替用户换（SVC-01）。
@MainActor public protocol RoutePreference: AnyObject {
    var changes: ChangeSignal { get }
    var preferred: PreferredRoute { get }
    /// 首选的名称，如「系统翻译」「DeepL」。
    var title: String { get }
}
extension Capability where Service == any RoutePreference { public static var routePreference: Self { Self("translate.preference") } }
