import Foundation
import ServiceManagement

/// `SMAppService` 里用到的三样。单列出来，测试才不会碰到用户真实的登录项。
protocol LoginRegistry {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}
extension SMAppService: LoginRegistry {}

/// 只登记应用本身，不带辅助程序、不装 LaunchAgent：关掉后就没有别的自启动入口。
@MainActor public final class SystemLoginItem: LoginItem {
    private let registry: any LoginRegistry
    public private(set) var isSupported = true

    public convenience init() { self.init(registry: SMAppService.mainApp) }
    init(registry: any LoginRegistry) { self.registry = registry }

    public var status: LoginItemStatus { Self.status(registry.status) }

    public func setEnabled(_ on: Bool) throws(LoginItemError) {
        switch (on, status) {
        case (true, .on), (false, .off): return
        case (true, .needsApproval): throw .denied
        default: break
        }
        var problem: NSError?
        do { try on ? registry.register() : registry.unregister() } catch { problem = error as NSError }
        // 成没成以事后的状态为准：重复登记、重复注销会报错但其实已经是要的样子；等用户批准时系统可能报错也可能不报。
        switch (on, status) {
        case (true, .on), (false, .off): return
        case (true, .needsApproval): throw .denied
        default:
            if on, Self.code(problem) == kSMErrorInvalidSignature { isSupported = false }
            throw Self.error(problem)
        }
    }

    public func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }

    nonisolated static func status(_ status: SMAppService.Status) -> LoginItemStatus {
        switch status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        case .notRegistered, .notFound: .off
        @unknown default: .off
        }
    }
    nonisolated static func error(_ problem: NSError?) -> LoginItemError {
        code(problem) == kSMErrorLaunchDeniedByUser ? .denied : .failed(code: problem?.code ?? 0)
    }
    /// 别的错误域里相同的数字是别的意思。
    private nonisolated static func code(_ problem: NSError?) -> Int? {
        problem?.domain == SMAppServiceErrorDomain ? problem?.code : nil
    }
}
