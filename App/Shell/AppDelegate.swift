import AppKit
import Contracts
import LoginItem
import os

extension OSSignposter {
    /// 检查工具从应用外读的路标（T07）。应用自己不计时，也不记任何内容。
    static let stage = OSSignposter(subsystem: "local.mactoolkit.app", category: "stage")
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, Shell {
    private var lock: InstanceLock?
    private var composition: Composition?
    private var statusMenu: StatusMenu?
    private var searchPanel: SearchPanel?
    private var settings: TapSettingsWindow?
    private var isQuitting = false

    /// 应用测试跑在本进程里，此时不启动外壳，测试自己装配所需对象。
    private var isTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isTesting else { return }
        let isAtLogin = Self.isAtLogin(NSAppleEventManager.shared().currentAppleEvent)   // 只有启动回调里读得到
        // 先于一切装配：第二份不创建任何监听，也不碰设置。
        guard let lock = InstanceLock(at: InstanceLock.defaultURL) else { InstanceLock.activateOther(); exit(0) }
        self.lock = consume lock
        NSApp.mainMenu = MainMenu.make()
        // 只看启动这一刻：按住 Shift 即恢复启动，全部功能不运行，但仍可在「功能」总页关掉有问题的那个（PLG-05）。
        let isRecovering = NSEvent.modifierFlags.contains(.shift)
        let composition = Composition(shell: self, recovering: isRecovering, loginItem: SystemLoginItem())
        self.composition = composition
        statusMenu = composition.makeStatusMenu { [weak self] in self?.restart() }
        searchPanel = SearchPanel(center: composition.center, sources: composition.makeSearchSources())
        let settings = composition.makeSettings { [weak self] in self?.restart() }
        self.settings = settings
        composition.launch()
        composition.openAtLaunch(settings, atLogin: isAtLogin)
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
        guard let composition else { return .terminateNow }
        // 询问期间再按一次退出：不另开一轮，否则第二轮的答复会把第一轮也一起取消。
        guard !isQuitting else { return .terminateCancel }
        isQuitting = true
        Task {
            let hold = FocusKeeper.shared.hold()   // 连着问几项时，中间不来回切换应用
            let reason = await composition.prepareToQuit()
            isQuitting = false
            sender.reply(toApplicationShouldTerminate: reason == nil)
            if let reason, reason != .cancelled {
                _ = await Prompt.show(PluginCenterDialogs.failure("没有退出", Self.text(for: reason, in: composition.center.catalog)))
            }
            hold.end()
        }
        return .terminateLater
    }
    private static func text(for reason: ActionError, in catalog: Catalog) -> String {
        if case .busy = reason { return "有功能正在关闭，结束后再退出" }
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
                self.lock = InstanceLock(at: InstanceLock.defaultURL)
                _ = await Prompt.show(PluginCenterDialogs.failure("没有重新启动", "先退出，再手动打开。"))
            }
        }
    }

    // MARK: Shell
    func openSearch() { searchPanel?.present() }
    func openSettings() { settings?.present() }
    func openSettings(at page: String) { settings?.present(page) }
    func openPlugins() { settings?.present("features") }
    func openWelcome() { composition?.firstRun.present() }
    /// 必须离开当前主线程任务再退出：`.terminateLater` 会在 terminate 里嵌套运行循环，
    /// 若仍处在 MainActor 任务中，主队列不再前进，收尾永远跑不完（实测卡死）。
    func quit() { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
}
