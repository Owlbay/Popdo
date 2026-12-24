import Contracts

extension Registration {
    /// 按需权限。全应用一个中心，按 Owner 各发一份门面；另把中心本身登记给装配处，设置区与设置定位要按别的组件编号领。
    static let hostPermissions = Registration(services: { app in
        let center = PermissionCenter(access: app.permissions, catalog: app.center.catalog)
        app.capabilities.register(.permissions) { center.gate(for: $0.component, owner: $0) }
        app.capabilities.register(.permissionCenter) { _ in center }
    })
}
