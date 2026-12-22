import CapabilityAccess
import CommandRouting
import Contracts

/// 唯一的装配处：只创建对象、接线，不含业务判断。
@MainActor final class Composition {
    let ledger = Ledger(), capabilities = CapabilityRegistry(), curtain = Curtain(), systemEvents = SystemEventMonitor()
    let permissions: any PermissionAccess
    let center: CommandRouter
    private let actionFocus: ActionFocus
    /// 动作当前绑定的全局键，供菜单、搜索与设置显示。T04 接上热键中心后改为读它的绑定。
    let shortcut: (ActionID) -> KeyCombo? = { _ in nil }

    /// 测试传入自己的权限与焦点替身，不触碰真实系统。
    init(shell: any Shell, permissions: any PermissionAccess = SystemPermissions(), focus: FocusKeeper = .shared,
         registrations: [Registration] = Composition.registrations, plugins: [PluginManifest] = Composition.plugins) {
        self.permissions = permissions
        let center = CommandRouter(catalog: Catalog(host: HostComponent.manifest, plugins: plugins), capabilities: capabilities,
                                   host: HostOnlyRuntime(capabilities: capabilities, ledger: ledger), permissions: permissions,
                                   isTargetCurrent: { _ in false })   // T10 之前没有使用位置的动作，之后换成 ScreenTargets.isCurrent
        self.center = center
        actionFocus = ActionFocus(center: center, focus: focus)
        center.onFailure = { [unowned center] in FailureNotice.show($0, $1, catalog: center.catalog, permissions: permissions, focus: focus) }

        capabilities.register(.shell) { [unowned shell] _ in shell }
        capabilities.register(.curtain) { [curtain] _ in curtain }
        capabilities.register(.systemEvents) { [systemEvents] _ in systemEvents }
        capabilities.register(.clipboard) { SystemClipboard(owner: $0) }
        capabilities.register(.imageFiles) { SystemImageFiles(owner: $0) }
        capabilities.register(.handoff) { [unowned center] in center.handoff(for: $0) }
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
