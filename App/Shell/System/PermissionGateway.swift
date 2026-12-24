import AppKit
import Combine
import Contracts

/// 按需权限的唯一一份：谁请求完，全部门面都收到 `changes`，路由替动作请求的也算。说明窗与系统请求都交给 `PermissionAccess`，因此与路由是同一套。
@MainActor final class PermissionCenter {
    let changes = ChangeSignal()
    fileprivate let access: any PermissionAccess, catalog: Catalog
    private var asked: Contracts.Subscription?, activation: AnyCancellable?, trust: TrustListener?

    /// - Parameter access: 请求结束由 `SystemPermissions.finished` 告知；契约里没有这个信号，换成别的实现就收不到。
    /// - Parameter notifications: 本应用自己的通知中心；`trustChanged` 是系统广播的名字。测试换成自己的。
    init(access: any PermissionAccess, catalog: Catalog, notifications: NotificationCenter = .default,
         trustChanged: Notification.Name = TrustListener.systemName) {
        self.access = access; self.catalog = catalog
        asked = (access as? SystemPermissions)?.finished.observe { [weak self] in self?.changes.send() }
        // 用户去系统设置改完再回来。
        activation = notifications.publisher(for: NSApplication.didBecomeActiveNotification).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.changes.send() }
        }
        trust = TrustListener(trustChanged) { [weak self] in self?.changes.send() }
    }

    /// - Parameter component: 放行谁的清单。给组件发时就是 `owner.component`；设置区的 Owner 是宿主租约，传被设置的那个组件。
    func gate(for component: ComponentID, owner: Owner) -> any PermissionGate { PermissionGateway(component: component, owner: owner, center: self) }

    // MARK: 设置定位用（F06）

    /// 先出说明窗再请求。不属于哪个 Owner，也不要求组件声明过这一项：组件没写用途时，用声明过它的各组件的用途。
    @discardableResult func request(_ permission: Permission, for component: ComponentID) async -> Bool {
        if access.isGranted(permission) { return true }
        return await access.request(permission, reason: catalog.component(component)?.permissions[permission] ?? purposes(of: permission))
    }
    /// 打开系统设置的对应面板。
    func openSettings(_ permission: Permission) { access.openSettings(permission) }
    private func purposes(of permission: Permission) -> String {
        var all: [String] = []
        for text in catalog.components.compactMap({ $0.permissions[permission] }) where !all.contains(text) { all.append(text) }
        return all.joined(separator: "\n")
    }
}

/// 能力 `.permissions` 的正式实现。
@MainActor final class PermissionGateway: PermissionGate {
    private let component: ComponentID, owner: Owner, center: PermissionCenter
    init(component: ComponentID, owner: Owner, center: PermissionCenter) { self.component = component; self.owner = owner; self.center = center }

    var changes: ChangeSignal { center.changes }
    func isGranted(_ permission: Permission) -> Bool { center.access.isGranted(permission) }
    func wasAsked(_ permission: Permission) -> Bool { center.access.wasAsked(permission) }

    func request(_ permission: Permission) async throws(ActionError) -> Bool {
        guard let reason = center.catalog.component(component)?.permissions[permission] else { throw .notAccepted }
        try owner.checkActive()
        if Task.isCancelled { throw .cancelled }
        if isGranted(permission) { return true }
        // 系统的弹窗收不掉，所以不等它：取消或停用时立即离开，迟到的答复没人听。
        let (answers, answer) = AsyncStream<Bool>.makeStream()
        let asking = Task { [access = center.access] in answer.yield(await access.request(permission, reason: reason)) }
        let revoked = owner.onRevoke { asking.cancel(); answer.finish() }
        defer { revoked.cancel() }
        var granted: Bool?
        for await reply in answers { granted = reply; break }
        guard owner.isActive else { throw .cancelled }
        guard let granted else {
            asking.cancel()
            // 取消的也发：系统的窗可能已经出来过，「问过没有」变了。答完的由 `finished` 发过了。
            center.changes.send()
            throw .cancelled
        }
        if Task.isCancelled { throw .cancelled }
        return granted
    }
}

/// 辅助功能授权变化的系统广播。未公开依赖：名字没有文档，可能随系统更新失效，那时只剩请求结束与回到前台两个时机。
/// 能不能收到、收到时查询是否已是新值，都还没有真机测过。
final class TrustListener: NSObject {
    static let systemName = Notification.Name("com.apple.accessibility.api")
    private let body: @MainActor @Sendable () -> Void

    init(_ name: Notification.Name, body: @escaping @MainActor @Sendable () -> Void) {
        self.body = body
        super.init()
        // AppKit 在应用退到后台后会扣住广播，等回到前台才送；用户改授权时我们正好在后台。
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(arrived), name: name, object: nil, suspensionBehavior: .deliverImmediately)
    }
    deinit { DistributedNotificationCenter.default().removeObserver(self) }
    /// 晚半秒再说，免得查到的还是旧值。
    @objc private func arrived() {
        Task { @MainActor [body] in
            try? await Task.sleep(for: .milliseconds(500))
            body()
        }
    }
}

extension Capability where Service == PermissionCenter { static var permissionCenter: Self { Self("host.permissionCenter") } }
