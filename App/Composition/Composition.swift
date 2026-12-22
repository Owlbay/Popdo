import AppKit
import CapabilityAccess
import CommandRouting
import Contracts
import PluginRuntime

/// 唯一的装配处：只创建对象、接线，不含业务判断。
@MainActor final class Composition {
    let ledger = Ledger(), capabilities = CapabilityRegistry(), curtain = Curtain(), systemEvents = SystemEventMonitor()
    let permissions: any PermissionAccess, vault: PreferenceVault, data: DataVault
    let runtime: PluginRuntime, center: CommandRouter, pluginCenter: PluginCenterModel
    private let actionFocus: ActionFocus, dialogs: DialogHost
    /// 动作当前绑定的全局键，供菜单、搜索与设置显示。T04 接上热键中心后改为读它的绑定。
    let shortcut: (ActionID) -> KeyCombo? = { _ in nil }

    static let dataFolder = URL.applicationSupportDirectory.appending(path: "local.mactoolkit.app/Data")

    /// 测试传入自己的偏好、数据目录、权限与焦点替身，不触碰真实系统。
    /// - Parameter recovering: 启动时按住 Shift，只有宿主动作可用（PLG-05）。
    init(shell: any Shell, recovering: Bool = false, defaults: UserDefaults = .standard, dataFolder: URL = Composition.dataFolder,
         permissions: any PermissionAccess = SystemPermissions(), focus: FocusKeeper = .shared,
         registrations: [Registration] = Composition.registrations, plugins: [PluginManifest] = Composition.plugins) {
        self.permissions = permissions
        let vault = PreferenceVault(defaults: defaults), catalog = Catalog(host: HostComponent.manifest, plugins: plugins)
        self.vault = vault
        data = DataVault(root: dataFolder)
        // 开关读不出来时按默认继续；原数据由 vault 保留，插件中心据此提示。
        let switches = vault.preferences("host.switches", version: 1)
        let runtime = PluginRuntime(catalog: catalog, types: [HostComponent.self] + registrations.flatMap(\.components),
                                    capabilities: capabilities, ledger: ledger,
                                    switches: (try? switches.load(SwitchBook.self) { _, _ in throw ActionError.stale }) ?? SwitchBook(),
                                    recovering: recovering)
        self.runtime = runtime
        let center = CommandRouter(catalog: catalog, capabilities: capabilities, host: runtime, permissions: permissions,
                                   isTargetCurrent: { _ in false })   // T10 之前没有使用位置的动作，之后换成 ScreenTargets.isCurrent
        self.center = center
        actionFocus = ActionFocus(center: center, focus: focus)
        let dialogs = DialogHost(focus: focus)
        self.dialogs = dialogs
        let pluginCenter = PluginCenterModel(runtime: runtime, center: center, ledger: ledger, vault: vault, data: data, permissions: permissions,
                                             hostItems: [HostPreference(id: "host.switches", title: "插件开关设置") { [unowned runtime] in runtime.persist(runtime.switches) }],
                                             ask: dialogs.show)
        self.pluginCenter = pluginCenter

        runtime.persist = { try? switches.save($0) }
        runtime.drain = { [weak center] in await center?.drain($0) }
        runtime.askUnsaved = { await PluginCenterDialogs.askUnsaved($0, in: catalog, ask: dialogs.show) }
        center.onFailure = { [weak pluginCenter] in
            pluginCenter?.record($0, $1)
            FailureNotice.show($0, $1, catalog: catalog, permissions: permissions, focus: focus)
        }
        center.onSuccess = { [weak pluginCenter] in pluginCenter?.recordSuccess($0) }

        capabilities.register(.shell) { [unowned shell] _ in shell }
        capabilities.register(.curtain) { [curtain] _ in curtain }
        capabilities.register(.systemEvents) { [systemEvents] _ in systemEvents }
        capabilities.register(.clipboard) { SystemClipboard(owner: $0) }
        capabilities.register(.imageFiles) { SystemImageFiles(owner: $0) }
        capabilities.register(.handoff) { [unowned center] in center.handoff(for: $0) }
        capabilities.register(.preferences) { [vault] in
            vault.preferences($0.component, version: catalog.component($0.component)?.settingsVersion ?? 1)
        }
        registrations.forEach { $0.services(self) }
    }

    /// 停用、清数据的询问贴在哪个窗口上；没有就居中显示。
    func attachDialogs(to window: @escaping () -> NSWindow?) { dialogs.window = window }

    /// 退出前收尾：询问未保存内容、停下全部组件（SES-04）。返回 nil 即可以退出，否则是留下来的原因。
    func prepareToQuit() async -> ActionError? {
        do throws(ActionError) { try await runtime.prepareToQuit(); return nil } catch {
            // 没放干净不妨碍退出，进程结束时系统会收回；取消、保存失败或正在停用则留下。
            if case .failed(.release, _) = error { return nil }
            return error
        }
    }

    /// 设置窗口的页面与顺序。插件中心、快捷键等卡在这里换上或加入自己的一页。
    func settingsPages(restart: @escaping () -> Void = {}, close: @escaping () -> Void) -> [SettingsPage] {
        [
            SettingsPage("welcome", "开始使用", symbol: "sparkles") { [center, shortcut] in
                WelcomePage(center: center, shortcut: shortcut, close: close)
            },
            SettingsPage("plugins", "插件中心", symbol: "puzzlepiece") { [pluginCenter] in PluginCenterPage(model: pluginCenter, restart: restart) },
        ]
    }
}

/// 提示窗贴在设置窗口上；它没开着，或已经贴着一个时居中显示。
@MainActor private final class DialogHost {
    var window: () -> NSWindow? = { nil }
    private let focus: FocusKeeper
    init(focus: FocusKeeper) { self.focus = focus }
    func show(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        let parent = window().flatMap { $0.isVisible && $0.attachedSheet == nil ? $0 : nil }
        return await Prompt.show(alert, on: parent, focus: focus)
    }
}
