import AppKit
import AppWords
import Contracts
import ExternalRequests
import Hotkeys
import LoginItem
import os
import Providers

extension OSSignposter {
    /// 检查工具从应用外读的路标（T07）。应用自己不计时，也不记任何内容。
    static let stage = OSSignposter(subsystem: "local.popdo.app", category: "stage")
}

/// 正式的偏好、数据目录、权限、全局键、钥匙串、剪贴板与网络只在这一个文件里出现，别处都由参数收下（包测试「正式值」逐个文件核对）。
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, Shell {
    private var lock: InstanceLock?
    private(set) var composition: Composition?
    private let focus = FocusKeeper()
    private var statusMenu: StatusMenu?
    private var searchPanel: SearchPanel?
    private var settings: PopdoSettingsWindow?
    private var relaunch: Relaunch?

    static let dataFolder = URL.applicationSupportDirectory.appending(path: "local.popdo.app/Data")
    static let lockFile = URL.applicationSupportDirectory.appending(path: "local.popdo.app/instance.lock")
    /// 系统设置里「为单个应用选语言」写的也是它。
    private static let languages = "AppleLanguages"

    /// 应用测试跑在本进程里，偏好域也与正式的相同。此时不启动外壳，测试自己装配所需对象。
    private var isTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isTesting else { return }
        let isAtLogin = Self.isAtLogin(NSAppleEventManager.shared().currentAppleEvent)   // 只有启动回调里读得到
        // 先于一切装配：第二份不创建任何监听，也不碰设置。
        guard let lock = InstanceLock(at: Self.lockFile) else { InstanceLock.activateOther(); exit(0) }
        self.lock = consume lock
        NSApp.mainMenu = MainMenu.make()
        // 只看启动这一刻：按住 Shift 即恢复启动，全部功能不运行，但仍可在「功能」总页关掉有问题的那个（PLG-05）。
        let isRecovering = NSEvent.modifierFlags.contains(.shift)
        let composition = Composition(
            shell: self, recovering: isRecovering, defaults: .standard, dataFolder: Self.dataFolder,
            permissions: SystemPermissions(system: .real, defaults: .standard, focus: focus, open: { NSWorkspace.shared.open($0) }), focus: focus,
            registrar: CarbonHotkeys(), secrets: KeychainStore(), pasteboard: .general, transport: SystemTransport(),
            serviceMenu: { NSApp.servicesProvider = $0 }, openWeb: { NSWorkspace.shared.open($0) },
            loginItem: SystemLoginItem(),
            language: LanguageCenter(declared: Bundle.main.localizations, load: {
                CFPreferencesCopyValue(Self.languages as CFString, kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
            }, save: { UserDefaults.standard.set($0, forKey: Self.languages) }, reopen: { [weak self] in self?.relaunch?.request() }))
        self.composition = composition
        relaunch = Relaunch(.init(
            quit: { [weak self] in self?.quit() }, prepare: composition.prepareToQuit, withdrawKeys: composition.hotkeys.pauseAll,
            yieldLock: { [weak self] in self?.lock = nil }, open: Self.openAgain,
            tellFailure: { [focus] in _ = await Prompt.show(PluginCenterDialogs.failure(tr("没有重新打开"), tr("请手动打开。")), focus: focus) }))
        statusMenu = composition.makeStatusMenu { [weak self] in self?.restart() }
        searchPanel = SearchPanel(center: composition.center, sources: composition.makeSearchSources(), modes: composition.searchModes, notices: composition.capabilities.service(.notices, for: composition.ledger.host), ask: { [focus] in await Prompt.show($0, focus: focus) })
        let settings = composition.makeSettings(autosaveName: PopdoSettingsWindow.savedName) { [weak self] in self?.restart() }
        self.settings = settings
        composition.launch()
        composition.openAtLaunch(settings, atLogin: isAtLogin, reopened: CommandLine.arguments.contains(Relaunch.argument))
        RunLoop.main.perform { OSSignposter.stage.emitEvent("menuReady") }   // 启动回调返回之后，图标才点得开
    }
    /// 系统在登录时带起来的，启动事件里有这个标记。
    static func isAtLogin(_ event: NSAppleEventDescriptor?) -> Bool {
        event?.eventID == kAEOpenApplication && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
    /// 已在运行时再次从访达、启动台打开。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { openSettings(); return false }

    /// 退出走与关闭功能相同的询问、保存、收尾。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let composition, let relaunch else { return .terminateNow }
        guard relaunch.begin() else { return .terminateCancel }
        Task {
            let hold = focus.hold()   // 连着问几项时，中间不来回切换应用
            let reason = await relaunch.finish()
            sender.reply(toApplicationShouldTerminate: reason == nil)
            if let reason, reason != .cancelled {
                _ = await Prompt.show(PluginCenterDialogs.failure(tr("没有退出"), Self.text(for: reason, in: composition.center.catalog)), focus: focus)
            }
            hold.end()
        }
        return .terminateLater
    }
    private static func text(for reason: ActionError, in catalog: Catalog) -> String {
        if case .busy = reason { return tr("有功能正在关闭，结束后再退出") }
        return FailureNotice.text(for: reason, in: catalog)
    }
    /// 退出恢复模式。先让出单实例锁，新的一份起来后自己再退出；恢复模式下没有组件在运行，短暂并存没有副作用。
    private func restart() {
        lock = nil
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { app, _ in
            let isOpened = app != nil
            Task { @MainActor in
                if isOpened { self.quit(); return }
                self.lock = InstanceLock(at: Self.lockFile)
                _ = await Prompt.show(PluginCenterDialogs.failure(tr("没有重新启动"), tr("先退出，再手动打开。")), focus: self.focus)
            }
        }
    }

    /// 开新的一份，这一份还在。
    private static func openAgain() async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = [Relaunch.argument]
        return (try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)) != nil
    }

    // MARK: Shell
    func openSearch() { searchPanel?.present() }
    func openSearch(in place: SearchToken) { searchPanel?.present(in: place) }
    func openSettings() { settings?.present() }
    func openSettings(at page: String) { settings?.present(page) }
    func openPlugins() { settings?.present("features") }
    func openWelcome() { composition?.firstRun.present() }
    func appearanceMode() -> AppearanceMode { composition?.appearance.mode ?? .system }
    func chooseAppearance(_ mode: AppearanceMode) { composition?.appearance.choose(mode) }
    /// 必须离开当前主线程任务再退出：`.terminateLater` 会在 terminate 里嵌套运行循环，
    /// 若仍处在 MainActor 任务中，主队列不再前进，收尾永远跑不完（实测卡死）。
    func quit() { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil); self.relaunch?.quitReturned() } } }
}
