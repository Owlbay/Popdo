/// 能力 `.shortcuts`。只读、暂停，不能绑：改键仍只在「设置 → 快捷键」一处（CTL-02）。
@MainActor public protocol Shortcuts: AnyObject {
    var changes: ChangeSignal { get }
    /// 现在按下就有用的全局键；没绑、组件关闭、冲突、所属组件的全局键被暂停时为 nil。任何动作都可以问。
    /// 录键与 `pauseGlobalKeys()` 期间只是暂时撤下，照常返回。
    func combo(for action: ActionID) -> KeyCombo?
    /// 本组件的全局键是否被用户整体暂停（窗口布局的「快捷键」开关）。存盘，重启后仍在。
    var isOwnPaused: Bool { get set }
    /// 领一个占用：期间本应用的全局键全部撤下，凭据结束即恢复，组件停用时自动结束。与快捷键页录键走同一条路，可叠加。
    func pauseGlobalKeys() -> Subscription
}
/// 能力 `.permissions`。只放行本组件清单 `permissions` 里写了用途的权限。
@MainActor public protocol PermissionGate: AnyObject {
    /// 请求结束、本应用回到前台时发出。
    var changes: ChangeSignal { get }
    func isGranted(_ permission: Permission) -> Bool
    /// 为真而 `isGranted` 为假，即问过仍没给。
    func wasAsked(_ permission: Permission) -> Bool
    /// 用清单里写的用途说明，走宿主同一套说明窗与系统请求。清单 `permissions` 里没有的权限抛 `.notAccepted`。
    /// Task 取消或组件停用时立即抛 `.cancelled`，不等系统的弹窗（它收不掉），迟到的答复丢弃。
    /// 返回 false 即用户刚在说明窗或系统窗里答过：调用方随后结束时抛 `.failed(.told, …)` 或 `.cancelled`，
    /// 不要抛 `.needsPermission`，否则宿主会再弹一次。
    func request(_ permission: Permission) async throws(ActionError) -> Bool
}

extension Capability where Service == any Shortcuts { public static var shortcuts: Self { Self("host.shortcuts") } }
extension Capability where Service == any PermissionGate { public static var permissions: Self { Self("host.permissions") } }
