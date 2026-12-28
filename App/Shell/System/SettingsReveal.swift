import Contracts

/// 打开设置并停到指定的那一处，全应用一份。
@MainActor final class SettingsRouter {
    /// 都归装配处所有。能力表握着这里，再强引用回去就成了环。
    private weak var shell: (any Shell)?, features: PluginCenterModel?, shortcuts: ShortcutModel?
    private let access: any PermissionAccess
    private let permissions: () -> PermissionCenter?

    /// - Parameter permissions: 用到时才取：能力登记的先后不定。
    init(shell: (any Shell)?, features: PluginCenterModel, shortcuts: ShortcutModel, access: any PermissionAccess, permissions: @escaping () -> PermissionCenter?) {
        self.shell = shell; self.features = features; self.shortcuts = shortcuts; self.access = access; self.permissions = permissions
    }

    /// 目标页还没有时只打开设置窗。
    func reveal(_ target: RevealTarget) {
        switch target {
        case .feature(let plugin, let anchor, let argument): open(plugin.rawValue, .init(page: plugin.rawValue, anchor: anchor, argument: argument))
        case .component(let id):
            guard let plugin = features?.catalog.plugin(of: id)?.rawValue else { return open(nil) }
            // 公共部分没有组件行，到页面为止。
            open(plugin, .init(page: plugin, component: features?.catalog.component(id)?.isShared == true ? nil : id))
        // 开窗时快捷键页的模型会重新开始，所以先开窗再叫它。
        case .shortcuts: open("hotkeys")
        case .shortcut(let action):
            // 键帽摆在功能页自己的设置区里的，停到那一块。
            guard let features, features.section(placing: action) != nil, let page = features.catalog.owner(of: action).flatMap(features.catalog.plugin(of:))?.rawValue else { open("hotkeys"); shortcuts?.reveal(action); return }
            open(page, .init(page: page, anchor: action.rawValue))
        case .keyPreset(let component): open("hotkeys"); shortcuts?.previewPreset(of: component)
        case .permission(let permission): allow(permission)
        case .services(let purpose): open("services", purpose.map { .init(page: "services", anchor: $0) })
        case .addService(let purpose, let kinds): open("services", .init(page: "services", anchor: purpose, adding: kinds))
        case .running: open("running")
        case .general: open("general")
        }
    }
    private func open(_ page: String?, _ landing: SettingsLanding? = nil) {
        features?.landing = landing   // 先放好：页面一出现就来取
        if let page { shell?.openSettings(at: page) } else { shell?.openSettings() }
    }
    /// 没问过的先说明再请求；问过没给的，系统不会再弹窗，只能去系统设置里改；已经给了的看那一行。
    private func allow(_ permission: Permission) {
        if access.isGranted(permission) { open("permissions", .init(page: "permissions", anchor: permission.rawValue)) } else if access.wasAsked(permission) {
            permissions()?.openSettings(permission)
        } else {
            // 不带组件，说明窗里写的就是「权限与数据」页这一行的用途。
            Task { [permissions, weak features] in
                await permissions()?.request(permission, for: .host)
                features?.permissionsChanged()
            }
        }
    }
}

/// 能力 `.reveal`。停用、关掉的设置区不能再把设置窗叫出来。
@MainActor final class SettingsReveal: Revealing {
    private let owner: Owner, router: SettingsRouter
    init(owner: Owner, router: SettingsRouter) { self.owner = owner; self.router = router }
    func reveal(_ target: RevealTarget) { if owner.isActive { router.reveal(target) } }
}
