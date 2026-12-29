import AppKit
import AppWords
import CapabilityAccess
import CommandRouting
import Contracts
import ExternalRequests
import Hotkeys
import LoginItem
import PluginRuntime
import Providers
import StillCapture
import Updates

/// 唯一的装配处：只创建对象、接线，不含业务判断。
@MainActor final class Composition {
    let ledger = Ledger(), capabilities = CapabilityRegistry(), curtain = Curtain(), systemEvents = SystemEventMonitor()
    let permissions: any PermissionAccess, vault: PreferenceVault, data: DataVault
    let runtime: PluginRuntime, center: CommandRouter, pluginCenter: PluginCenterModel
    let hotkeys: HotkeyCenter, shortcuts: ShortcutModel, providers: ProviderCenter
    /// 供登记闭包取用：打开设置与搜索、让出与交还前台、弹提示窗。
    private(set) weak var shell: (any Shell)?
    private(set) weak var settingsWindow: PopdoSettingsWindow?
    let focus: FocusKeeper, dialogs: DialogHost
    /// 读别的应用里选中的文字，需要时借用 `pasteboard`。
    private let selectedText: SystemSelectedText
    /// 用户的剪贴板、网络与系统「服务」菜单，供登记取用。登记里不自己去拿系统的那一份。
    let pasteboard: NSPasteboard, transport: any ExternalTransport, serviceMenu: (Any) -> Void
    /// 从 GitHub 下载文件的出口，与检查更新用同一个。
    let downloads: any UpdateTransport
    /// 用默认浏览器打开。
    private let openWeb: (URL) -> Bool
    /// 打开网址与搜网页：搜索面板与搜索功能页用同一个。
    private(set) lazy var webSearch = WebSearch(preferences: vault.preferences("host.search", version: 1), open: openWeb)
    /// 搜索面板有哪几个模式、什么次序。
    private(set) lazy var searchModes = SearchModes(preferences: vault.preferences("host.search.modes", version: 1))
    /// 装进来的全部登记。设置区、开启前确认、维护从这里读。
    let registered: [Registration]
    let resumer: ResumeDriver
    let serviceRelay = ServiceRelay()
    /// 外接服务的目录，由服务配置的登记换上，换的先后不影响外接请求的登记。没换时什么都不许发。
    var serviceDirectory: any ServiceDirectory { get { serviceRelay.target } set { serviceRelay.target = newValue } }
    /// 实时采集占着屏幕时返回 `.busy`，由实时采集的登记换上；选区每次开始前现问。
    var liveOccupancy: @MainActor () -> ActionError? = { nil }
    /// 给没有实例的组件造设置上下文，由设置的登记在 `services` 里换上。没换时关着的组件不维护。
    var settingsContext: @MainActor (ComponentID) -> SettingsContext? = { _ in nil }
    /// 到了维护的时机，也看看该不该自动检查更新。
    private var checkUpdates: (@MainActor () -> Void)? {
        guard let updates else { return nil }
        return { [runtime] in updates.checkIfDue(isRecovering: runtime.recovering) }
    }
    private(set) lazy var maintenance = Maintenance(registered.reduce(into: [:]) { $0.merge($1.maintenance) { first, _ in first } },
                                                    runtime: runtime, data: data, checkUpdates: checkUpdates) { [weak self] in self?.settingsContext($0) }
    private(set) lazy var appearance = AppearanceCenter(preferences: vault.preferences("host.appearance", version: 1))
    private(set) lazy var favorites = FavoritesStore(center: center, preferences: vault.preferences("host.favorites", version: 1), shortcut: shortcut)
    /// 登录时启动。没给登录项时没有这一行。
    let login: LoginItemModel?
    /// 语言选项。没给时没有这一行。
    let language: LanguageCenter?
    /// 页头写的版本号。
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
    /// 关于页的检查与更新。没有就只显示版本和链接。
    let updates: UpdateModel?
    private let actionFocus: ActionFocus, defaults: UserDefaults
    /// 现在按下就有用的全局键，供菜单、搜索与各设置页显示。没绑定、关闭或有冲突时为 nil。
    let shortcut: (ActionID) -> KeyCombo?

    /// 会碰到用户数据或向系统登记的几样都没有默认值：正式的只由 `AppDelegate` 传，漏了就编译不过，不会悄悄用上真的。
    /// 测试走 `AppTests/Support.swift` 里的同名构造，没写的都是替身。
    /// - Parameter serviceMenu: 把处理者交给系统的「服务」菜单。端口名与用户正在用的那份应用相同，测试不能去登记。
    /// - Parameter recovering: 启动时按住 Shift，只有宿主动作可用（PLG-05）。
    /// - Parameter loginItem: 系统的登录项，只有真的应用才给，测试因此不会碰到它。`language` 相同。
    /// - Parameter isTargetCurrent: 目标还在不在。测试里的窗口是假的，核对也要跟着换：借真实窗口的编号，它什么时候离屏由不得测试。
    init(shell: any Shell, recovering: Bool = false, defaults: UserDefaults, dataFolder: URL,
         permissions: any PermissionAccess, focus: FocusKeeper, registrar: any HotkeyRegistrar, secrets: any SecretStore,
         pasteboard: NSPasteboard, transport: any ExternalTransport, downloads: any UpdateTransport, serviceMenu: @escaping (Any) -> Void, openWeb: @escaping (URL) -> Bool,
         loginItem: (any LoginItem)? = nil, language: LanguageCenter? = nil, updates: UpdateModel? = nil,
         isTargetCurrent: @escaping (ScreenTarget) -> Bool = ScreenTargets.isCurrent,
         registrations: [Registration] = Composition.registrations, plugins: [PluginManifest] = Composition.plugins) {
        self.permissions = permissions; self.shell = shell; self.focus = focus; self.defaults = defaults
        self.pasteboard = pasteboard; self.transport = transport; self.downloads = downloads; self.serviceMenu = serviceMenu; self.openWeb = openWeb; registered = registrations; login = loginItem.map(LoginItemModel.init); self.language = language; self.updates = updates
        selectedText = SystemSelectedText(permissions: permissions, probe: SystemSelectionProbe(), board: BorrowedClipboard(pasteboard))
        let vault = PreferenceVault(defaults: defaults), catalog = Catalog(host: HostComponent.manifest, plugins: plugins)
        self.vault = vault
        data = DataVault(root: dataFolder)
        // 开关读不出来时按默认继续；原数据由 vault 保留，「功能」总页据此提示。
        let switches = vault.preferences("host.switches", version: 1)
        let runtime = PluginRuntime(catalog: catalog, types: [HostComponent.self] + registrations.flatMap(\.components),
                                    capabilities: capabilities, ledger: ledger,
                                    switches: (try? switches.load(SwitchBook.self) { _, _ in throw ActionError.stale }) ?? SwitchBook(),
                                    recovering: recovering)
        self.runtime = runtime
        let center = CommandRouter(catalog: catalog, capabilities: capabilities, host: runtime, permissions: permissions,
                                   isTargetCurrent: isTargetCurrent)
        self.center = center
        // 读不出来时从空白开始，不注册任何键；提示与重置和开关走同一条路。
        let keys = vault.preferences("host.hotkeys", version: 1), pauses = vault.preferences("host.hotkeyPauses", version: 1)
        let hotkeys = HotkeyCenter(center: center, registrar: registrar,
                                   bindings: (try? keys.load([ActionID: HotkeyBinding].self) { _, _ in throw ActionError.stale }) ?? [:],
                                   paused: (try? pauses.load(Set<ComponentID>.self) { _, _ in throw ActionError.stale }) ?? [], events: systemEvents)
        hotkeys.persist = { try? keys.save($0) }
        hotkeys.persistPauses = { try? pauses.save($0) }
        self.hotkeys = hotkeys
        shortcut = { [hotkeys] in hotkeys.shortcut(for: $0) }
        let shortcuts = ShortcutModel(hotkeys: hotkeys, center: center, isRecovering: recovering) { [vault] in
            vault.damaged.contains("host.hotkeys") || vault.hasBackup("host.hotkeys")
        }
        self.shortcuts = shortcuts
        let providers = ProviderCenter(preferences: vault.preferences("host.providers", version: 1), secrets: secrets)
        self.providers = providers
        actionFocus = ActionFocus(center: center, focus: focus)
        let dialogs = DialogHost(focus: focus)
        self.dialogs = dialogs
        let pluginCenter = PluginCenterModel(runtime: runtime, center: center, ledger: ledger, vault: vault, data: data, permissions: permissions,
                                             hotkeys: hotkeys,
                                             hostItems: [HostPreference(id: "host.switches", title: tr("功能开关设置"), damaged: tr("功能开关设置读不出来")) { [unowned runtime] in runtime.persist(runtime.switches) },
                                                         HostPreference(id: "host.hotkeys", title: tr("快捷键设置"), damaged: tr("快捷键设置读不出来")) { [unowned hotkeys] in
                                                             hotkeys.persist(hotkeys.bindings)
                                                             hotkeys.changes.send()   // 绑定没变，快捷键页的提示要靠它收起
                                                         },
                                                         HostPreference(id: "host.providers", title: tr("服务设置"), damaged: tr("服务设置读不出来")) { [unowned providers] in providers.finishReset() }],
                                             ask: dialogs.show)
        self.pluginCenter = pluginCenter
        resumer = ResumeDriver(runtime: runtime, center: center, vault: vault) { [data] in data.existingDirectory(for: $0, kind: $1) }

        runtime.persist = { try? switches.save($0) }
        runtime.drain = { [weak center] in await center?.drain($0) }
        runtime.askUnsaved = { [weak runtime] in
            await PluginCenterDialogs.askUnsaved($0, in: catalog, ask: dialogs.show) { items, occasion in
                await UnsavedSheet.ask(items, for: occasion, in: catalog, on: dialogs.window(), focus: focus) { runtime?.liveInstance(of: $0)?.unsaved ?? [] }
            }
        }
        center.onFailure = { [weak pluginCenter, weak shell, weak center, capabilities, ledger] in
            pluginCenter?.record($0, $1)
            FailureNotice.show($0, $1, catalog: catalog, permissions: permissions, openPlugins: { shell?.openPlugins() },
                               openComponent: capabilities.service(.reveal, for: ledger.host).map { door in { door.reveal(.component($0)) } }, center: center,
                               ask: { await dialogs.present($0, nil) }, focus: focus)
        }
        center.onUnattendedFailure = { [weak pluginCenter] in pluginCenter?.record($0, $1) }
        center.onSuccess = { [weak pluginCenter] in pluginCenter?.recordSuccess($0) }

        capabilities.register(.shell) { [unowned shell] _ in shell }
        capabilities.register(.curtain) { [curtain] _ in curtain }
        capabilities.register(.systemEvents) { [systemEvents] _ in systemEvents }
        capabilities.register(.clipboard) { [pasteboard] in SystemClipboard(owner: $0, pasteboard: pasteboard) }
        capabilities.register(.selectedText) { [selectedText] _ in selectedText }
        capabilities.register(.clipboardBorrow) { [selectedText] _ in selectedText }
        capabilities.register(.imageFiles) { [focus] in SystemImageFiles(owner: $0, focus: focus) }
        capabilities.register(.handoff) { [unowned center] in center.handoff(for: $0) }
        capabilities.register(.preferences) { [vault] in
            vault.preferences($0.component, version: catalog.component($0.component)?.settingsVersion ?? 1)
        }
        registrations.forEach { $0.services(self) }
        // 必须是最后一行：能力没登记完时动作都算不可用，已保存的热键会一个也注册不上。
        hotkeys.start()
    }

    /// 启动完成时由 AppDelegate 调一次，依次执行各登记的 `launch`。
    func launch() { registered.forEach { $0.launch(self) }; resumer.start() }

    /// 搜索面板的来源：命令在前，然后是没开启的动作与功能，之后是各登记给的与网址。
    func makeSearchSources() -> [any SearchSource] {
        let reveal: (RevealTarget) -> Void = { [weak self] in if let self { capabilities.service(.reveal, for: ledger.host)?.reveal($0) } }
        return [CommandSource(center: center, shortcut: shortcut, favorites: favorites) { [favorites] in favorites.isOverLimit = true; reveal(.general) },
                FeatureSource(center: center, features: pluginCenter, isOn: { [runtime] in runtime.isOn($0) }, reveal: reveal)] + registered.flatMap { $0.searchSources(self) } + [WebSource(webSearch)]
    }

    /// 关闭、清数据的询问贴在哪个窗口上；没有就居中显示。
    func attachDialogs(to window: @escaping () -> NSWindow?) { dialogs.window = window }

    /// 退出前收尾：询问未保存内容、停下全部组件（SES-04）。返回 nil 即可以退出，否则是留下来的原因。
    func prepareToQuit() async -> ActionError? {
        do throws(ActionError) { try await runtime.prepareToQuit(); return nil } catch {
            // 没放干净不妨碍退出，进程结束时系统会收回；取消、保存失败或正在关闭则留下。
            if case .failed(.release, _) = error { return nil }
            return error
        }
    }

    /// 菜单栏图标与菜单。
    func makeStatusMenu(restart: @escaping () -> Void = {}) -> StatusMenu {
        let menu = StatusMenu(center: center, shortcut: shortcut, runtime: runtime, vault: vault, favorites: favorites, updates: updates, front: ScreenTargets.frontWindow,
                              openAbout: { [weak shell] in shell?.openSettings(at: "about") }, restart: restart)
        pluginCenter.onHostReset = { [weak menu] in menu?.refreshIcon() }
        return menu
    }

    /// 侧栏上段的次序，按页面编号。各登记的页面要能插到固定的几页中间，所以集中定在这里；表里没有的排在最后。
    private static let generalPages = ["features", "general", "hotkeys", "services", "permissions", "running", "about"]
    private static func ordered(_ entries: [SidebarEntry]) -> [SidebarEntry] {
        // 只排上段：功能页的编号可能与上段的相同，次序由插件头定。
        generalPages.flatMap { id in entries.filter { $0.section == .general && $0.id == id } }
            + entries.filter { $0.section != .general || !generalPages.contains($0.id) }
    }

    /// 设置窗口与它的全部页面：固定的几页加各登记的 `pages`。
    /// - Parameter autosaveName: 窗口位置存进应用自己的偏好域，测试也在同一个域里，所以测试给空的。
    /// - Parameter restart: 恢复模式里的「正常启动」。
    func makeSettings(autosaveName: String, restart: @escaping () -> Void = {}) -> PopdoSettingsWindow {
        let data = PermissionsDataModel(center: pluginCenter, commands: center, permissions: permissions)
        // 两个模型由窗口启停，不由各页：换到别的页时侧栏的计数和三角还要靠它们更新。
        let settings = PopdoSettingsWindow(focus: focus, autosaveName: autosaveName, shortcuts: shortcuts, onPresented: { [pluginCenter, shortcuts] isPresented in
            if isPresented { pluginCenter.start(); shortcuts.start() } else { pluginCenter.stop(); shortcuts.stop() }
        }) { [self, pluginCenter, shortcuts] in
            let keys = name("快捷键"), access = name("权限与数据")
            return Self.ordered(pluginCenter.entries(shortcuts: shortcuts, restart: restart) + [
                SidebarEntry("hotkeys", keys.text, symbol: "keyboard", section: .general, needsAttention: shortcuts.hasConflict, hasFind: true,
                             searchNames: SearchNames(keys)) { ShortcutsPage(model: shortcuts) },
                SidebarEntry("permissions", access.text, symbol: "lock", section: .general,
                             searchNames: SearchNames(access).adding(aliasesOf: [SearchNames(aliases: Permission.allCases.flatMap(\.searchNames) + Permission.settingsSearchNames)])) { PermissionsDataPage(model: data) },
                AboutPage.entry(updates: updates, version: version, build: build, open: { [openWeb] in _ = openWeb($0) },
                                reveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) }),
            ] + registered.flatMap { $0.pages(self) })
        }
        settingsWindow = settings
        attachDialogs { [weak self, weak settings] in DialogHost.parent(among: [self?.firstRun.window, settings?.window]) }
        shortcuts.openFeature = { [weak settings, catalog = center.catalog] component in
            if let plugin = catalog.plugin(of: component) { settings?.present(plugin.rawValue) }
        }
        shortcuts.resetDamaged = { [weak pluginCenter] in
            guard let pluginCenter, let item = pluginCenter.hostItems.first(where: { $0.id == "host.hotkeys" }) else { return }
            Task { await pluginCenter.resetHostPreference(item) }
        }
        return settings
    }

    // MARK: 首次打开

    private static let welcomed = "host.welcomed"
    private(set) lazy var firstRun = FirstRunWindow(center: center, hotkeys: hotkeys, focus: focus, isFirst: { [defaults] in !defaults.bool(forKey: Self.welcomed) },
                                                    hasSetKeys: { [vault] in vault.hasSaved("host.hotkeys") }, isEnabled: { [runtime] in runtime.isOn($0) },
                                                    isAutomatic: updates.map { updates in { updates.isAutomatic } }, confirm: { [pluginCenter] in await pluginCenter.agrees(to: $0) }) { [weak self] in self?.finishFirstRun($0) }

    /// 启动时自动打开的那扇窗：上次更新没装成就到「关于」页，有事要处理就到「功能」总页，否则第一次用时打开首次设置，平时什么都不开。
    /// - Parameter atLogin: 登录时由系统带起来的，只出现菜单栏图标，有事也只靠它提醒（QCK-02）。
    /// - Parameter reopened: 换了语言重新打开的。
    func openAtLaunch(_ settings: PopdoSettingsWindow, atLogin: Bool = false, reopened: Bool = false) {
        if let page = pageAtLaunch(atLogin: atLogin, reopened: reopened) { settings.present(page) } else if !atLogin, !defaults.bool(forKey: Self.welcomed) { firstRun.present() }
    }
    /// 启动时打开设置的哪一页，空就是不开设置。
    func pageAtLaunch(atLogin: Bool, reopened: Bool) -> String? {
        // 刚启动就是失败，只会是上次更新没装成报进来的。点了更新，重新打开的却还是旧版，要当场看到为什么。
        if !atLogin, case .failed = updates?.state { return "about" }
        // 平时启动什么窗都不开，这时不开，用户会以为没换成功。别的事留到下一次启动再提。
        if reopened { return "general" }
        return !atLogin && pluginCenter.showsOverview ? "features" : nil
    }
    func finishFirstRun(_ outcome: FirstRunOutcome) {
        defaults.set(true, forKey: Self.welcomed)
        guard case .started(let chosen, let choice) = outcome else { return }
        // 用户到这里才同意联网；直接关窗的不改，仍是关着。
        if let updates, let isOn = choice.checksUpdates {
            updates.isAutomatic = isOn
            updates.checkIfDue(isRecovering: runtime.recovering)
        }
        // 点过「开始」就算设过键，一个都没留也算：下次打开不替他勾回来。
        if chosen.isEmpty, !vault.hasSaved("host.hotkeys") { hotkeys.persist(hotkeys.bindings) }
        let closing = Set(choice.components.filter { !$0.value }.keys).filter(runtime.isOn)
        let closed = pluginCenter.closed(in: chosen).union(choice.components.filter(\.value).keys.filter { !runtime.isOn($0) }).subtracting(closing)
        func waits(_ id: ActionID, for closed: Set<ComponentID>) -> Bool { center.catalog.owner(of: id).map(closed.contains) ?? false }
        // 功能已经开着的当场设好，中途退出也不丢；要等还没开的功能让出键来的，留到后面与它一起设。
        var now = chosen
        if !closed.isEmpty || !closing.isEmpty {
            now = now.filter { $0.value == nil || !waits($0.key, for: closed) }
            while case let blocked = hotkeys.preview(now), !blocked.isEmpty { now = now.filter { blocked[$0.key] == nil } }
        }
        var failures = hotkeys.apply(now)
        guard !closed.isEmpty || !closing.isEmpty || !failures.isEmpty else { return }
        let hold = focus.hold()   // 当场占用，不等 Task 开始：首次打开的窗一收好就会交还前台
        Task {
            if !closed.isEmpty || !closing.isEmpty {
                // 先改开关再绑键：键能不能绑要看动作此刻可不可用。逐个来，一个没做成只说它，其余照常。
                for id in closing.sorted() { await pluginCenter.setComponent(id, on: false) }
                for id in closed.sorted() { await pluginCenter.open([id], agreed: choice.agreed) }
                // 没开成的（没答应、没停干净）不替它占着键。
                let left = pluginCenter.closed(in: chosen)
                failures.merge(hotkeys.apply(chosen.filter { !now.keys.contains($0.key) && !waits($0.key, for: left) })) { $1 }
            }
            if !failures.isEmpty { _ = await dialogs.show(PluginCenterDialogs.failure(tr("快捷键没有设成"), text(for: failures, of: chosen))) }
            hold.end()
        }
    }
    private func text(for failures: [ActionID: BindFailure], of changes: [ActionID: HotkeyBinding?]) -> String {
        failures.sorted { $0.key < $1.key }.map { id, failure in
            let title = center.catalog.action(id)?.title ?? id.rawValue, reason = shortcuts.text(for: failure)
            guard let combo = changes[id].flatMap({ $0 })?.combo.displayText else { return tr("「\(title)」：\(reason)") }
            return tr("「\(title)」 \(combo)：\(reason)")
        }.joined(separator: "\n")
    }
}

/// 提示窗贴在设置窗口或首次打开窗上；没开着，或已经贴着一个时居中显示。
@MainActor final class DialogHost {
    var window: () -> NSWindow? = { nil }
    /// 真正弹出来的那一步。测试换成记账的，走完整条接线也不弹窗。
    var present: @MainActor (NSAlert, NSWindow?) async -> NSApplication.ModalResponse
    /// 几扇都开着时贴在用户正在操作的那扇上，看不出是哪扇就取第一扇。
    static func parent(among windows: [NSWindow?]) -> NSWindow? {
        let open = windows.compactMap(\.self)
        return open.first { $0.isKeyWindow || $0.attachedSheet?.isKeyWindow == true } ?? open.first
    }
    init(focus: FocusKeeper) { present = { await Prompt.show($0, on: $1, focus: focus) } }
    func show(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        let parent = window().flatMap { $0.isVisible && $0.attachedSheet == nil ? $0 : nil }
        return await present(alert, parent)
    }
}
