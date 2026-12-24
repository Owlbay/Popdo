import Contracts
import Foundation

extension Registration {
    /// 按需权限。全应用一个中心，按 Owner 各发一份门面；另把中心本身登记给装配处，设置区与设置定位要按别的组件编号领。
    static let hostPermissions = permissions(notifications: .default, trustChanged: TrustListener.systemName)

    /// - Parameters: 见 `PermissionCenter`。测试换成自己的：别的套件会真的让应用回到前台。
    static func permissions(notifications: NotificationCenter, trustChanged: Notification.Name) -> Registration {
        Registration(services: { app in
            let center = PermissionCenter(access: app.permissions, catalog: app.center.catalog, notifications: notifications, trustChanged: trustChanged)
            app.capabilities.register(.permissions) { center.gate(for: $0.component, owner: $0) }
            app.capabilities.register(.permissionCenter) { _ in center }
        })
    }
}
