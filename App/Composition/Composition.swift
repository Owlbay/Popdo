import Contracts

/// 唯一的装配处：只创建对象、接线，不含业务判断。
@MainActor final class Composition {
    let ledger = Ledger(), capabilities = HostCapabilities(), curtain = Curtain(), systemEvents = SystemEventMonitor()
    let permissions: any PermissionAccess
    let center: HostOnlyCenter
    /// 动作当前绑定的全局键，供菜单、搜索与设置显示。T04 接上热键中心后改为读它的绑定。
    let shortcut: (ActionID) -> KeyCombo? = { _ in nil }

    /// 测试传入自己的权限替身与清单，不触碰真实系统。
    init(shell: any Shell, permissions: any PermissionAccess = SystemPermissions(),
         registrations: [Registration] = Composition.registrations, plugins: [PluginManifest] = Composition.plugins) {
        self.permissions = permissions
        center = HostOnlyCenter(catalog: Catalog(host: HostComponent.manifest, plugins: plugins),
                                capabilities: capabilities, ledger: ledger)

        capabilities.register(.shell) { [unowned shell] _ in shell }
        capabilities.register(.curtain) { [curtain] _ in curtain }
        capabilities.register(.systemEvents) { [systemEvents] _ in systemEvents }
        capabilities.register(.clipboard) { SystemClipboard(owner: $0) }
        capabilities.register(.imageFiles) { SystemImageFiles(owner: $0) }
        registrations.forEach { $0.services(self) }
    }

    /// 设置窗口的页面与顺序。插件中心、快捷键等卡在这里换上或加入自己的一页。
    func settingsPages(close: @escaping () -> Void) -> [SettingsPage] {
        [
            SettingsPage("welcome", "开始使用", symbol: "sparkles") { [center, shortcut] in
                WelcomePage(center: center, shortcut: shortcut, close: close)
            },
            SettingsPage("plugins", "插件中心", symbol: "puzzlepiece") { [center] in PluginOverviewPage(catalog: center.catalog) },
        ]
    }
}
