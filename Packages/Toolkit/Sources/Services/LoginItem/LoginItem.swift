import Words

/// 登录时启动的实际状态，来自系统，自己不另存（QCK-02）。
public enum LoginItemStatus: Sendable, Equatable {
    case off, on
    /// 已登记，但用户在系统设置里没有允许。
    case needsApproval
}

public enum LoginItemError: Error, Equatable {
    /// 系统不允许，只能去系统设置里改。
    case denied
    /// 没有设成。`code` 是系统的错误码，只供诊断；0 表示系统没报错，状态却没变。
    case failed(code: Int)

    /// 写在开关旁的话。状态是 `.needsApproval` 时也用 `.denied` 的这一句。
    public var text: String {
        switch self {
        case .denied: tr("系统未允许")
        case .failed: tr("没有设成")
        }
    }
}

/// 登录时启动。只给宿主的通用页用，所以不是能力，组件领不到。
@MainActor public protocol LoginItem: AnyObject {
    /// 为假时整行不显示。每次 `setEnabled` 之后要重新读。
    var isSupported: Bool { get }
    /// 每次现读系统，没有变化通知：通用页出现、页面开着时应用变活跃、`setEnabled` 之后各读一次。
    var status: LoginItemStatus { get }
    /// 正常返回即已核对过系统状态。抛错后也要重新读 `status` 再显示，开关以它为准。
    /// 状态是 `.needsApproval` 时再开，直接抛 `.denied`，不重复向系统申请。
    func setEnabled(_ on: Bool) throws(LoginItemError)
    /// 打开系统设置的「登录项」。
    func openSystemSettings()
}
