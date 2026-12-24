import LoginItem

/// 登录启动替身，绝不碰真实的登录项。直接改 `status` 即模拟用户在系统设置里改了。
@MainActor public final class FakeLoginItem: LoginItem {
    public enum Answer: Sendable, Equatable {
        case allow
        /// 登记上了，等用户在系统设置里允许。
        case needsApproval
        /// 系统拒绝，没有登记上。
        case deny
        case fail(code: Int)
    }
    public var isSupported = true
    public var status: LoginItemStatus
    /// 系统怎样回应下一次开。关只看 `.fail`，其余都成功。
    public var answer = Answer.allow
    /// 真正向系统提过的请求，用来核对没有反复申请。
    public private(set) var requests: [Bool] = []
    public private(set) var settingsOpened = 0
    public init(_ status: LoginItemStatus = .off) { self.status = status }

    public func setEnabled(_ on: Bool) throws(LoginItemError) {
        if on, status == .needsApproval { throw .denied }
        if on == (status != .off) { return }
        requests.append(on)
        if case .fail(let code) = answer { throw .failed(code: code) }
        guard on else { status = .off; return }
        switch answer {
        case .needsApproval: status = .needsApproval; throw .denied
        case .deny: throw .denied
        default: status = .on
        }
    }
    public func openSystemSettings() { settingsOpened += 1 }
}
