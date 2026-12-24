import Contracts

/// 按需权限替身。授权与答案都在 `FakePermissions` 里，与路由在 `perform` 前查的是同一份。
@MainActor public final class FakePermissionGate {
    public let access: FakePermissions
    /// 请求结束时自动发；模拟「回到前台」由测试自己发。
    public let changes = ChangeSignal()
    /// 每次请求带的用途说明。
    public private(set) var reasons: [String] = []
    private let purposes: (ComponentID) -> [Permission: String]
    /// - Parameter purposes: 组件清单的 `permissions`；`Bench` 传目录里的那一份。
    public init(_ access: FakePermissions = FakePermissions(), purposes: @escaping (ComponentID) -> [Permission: String]) {
        self.access = access; self.purposes = purposes
    }
    /// - Parameter component: 放行谁的清单。设置区的 Owner 是宿主租约，所以单独传；给组件发时不用填。
    public func service(for owner: Owner, component: ComponentID? = nil) -> any PermissionGate {
        Door(fake: self, owner: owner, component: component ?? owner.component)
    }
    private func request(_ permission: Permission, _ component: ComponentID, _ owner: Owner) async throws(ActionError) -> Bool {
        guard let reason = purposes(component)[permission] else { throw .notAccepted }
        try owner.checkActive()
        if Task.isCancelled { throw .cancelled }
        if access.isGranted(permission) { return true }
        reasons.append(reason)
        // 系统的弹窗收不掉，所以不等它：取消或停用时立即离开，迟到的答复没人听。
        let (answers, answer) = AsyncStream<Bool>.makeStream()
        Task { answer.yield(await access.request(permission, reason: reason)); changes.send() }
        let revoked = owner.onRevoke { answer.finish() }
        defer { revoked.cancel() }
        for await granted in answers where !Task.isCancelled && owner.isActive { return granted }
        throw .cancelled
    }
    private final class Door: PermissionGate {
        let fake: FakePermissionGate, owner: Owner, component: ComponentID
        init(fake: FakePermissionGate, owner: Owner, component: ComponentID) { self.fake = fake; self.owner = owner; self.component = component }
        var changes: ChangeSignal { fake.changes }
        func isGranted(_ permission: Permission) -> Bool { fake.access.isGranted(permission) }
        func wasAsked(_ permission: Permission) -> Bool { fake.access.wasAsked(permission) }
        func request(_ permission: Permission) async throws(ActionError) -> Bool { try await fake.request(permission, component, owner) }
    }
}
