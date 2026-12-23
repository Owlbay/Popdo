import AppKit
import Contracts

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, Shell {
    private var lock: InstanceLock?
    private var composition: Composition?
    private var statusMenu: StatusMenu?
    private var searchPanel: SearchPanel?
    private var settings: SettingsWindow?
    private var isQuitting = false

    /// 应用测试跑在本进程里，此时不启动外壳，测试自己装配所需对象。
    private var isTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isTesting else { return }
        // 先于一切装配：第二份不创建任何监听，也不碰偏好。
        guard let lock = InstanceLock(at: InstanceLock.defaultURL) else { InstanceLock.activateOther(); exit(0) }
        self.lock = consume lock
        NSApp.mainMenu = MainMenu.make()
        // 只看启动这一刻：按住 Shift 即恢复启动，全部插件不运行，但仍可在插件中心关掉有问题的那个（PLG-05）。
        let isRecovering = NSEvent.modifierFlags.contains(.shift)
        let composition = Composition(shell: self, recovering: isRecovering), center = composition.center
        self.composition = composition
        statusMenu = StatusMenu(center: center, shortcut: composition.shortcut, runtime: composition.runtime, vault: composition.vault,
                                restart: { [weak self] in self?.restart() })
        searchPanel = SearchPanel(center: center, sources: [CommandSource(center: center, shortcut: composition.shortcut)])
        settings = SettingsWindow(pages: composition.settingsPages(restart: { [weak self] in self?.restart() }, open: { [weak self] in self?.settings?.present($0) }) {
            [weak self] in self?.settings?.window?.close()
        })
        composition.attachDialogs { [weak self] in self?.settings?.window }

        if isRecovering { settings?.present("plugins") } else if !UserDefaults.standard.bool(forKey: "host.welcomed") {
            UserDefaults.standard.set(true, forKey: "host.welcomed")
            settings?.present("welcome")
        }
    }
    /// 已在运行时再次从访达、启动台打开。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { openSettings(); return false }

    /// 退出走与停用相同的询问、保存、收尾。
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
                _ = await Prompt.show(PluginCenterDialogs.failure("还没有退出 MacToolkit", Self.text(for: reason, in: composition.center.catalog)))
            }
            hold.end()
        }
        return .terminateLater
    }
    private static func text(for reason: ActionError, in catalog: Catalog) -> String {
        if case .busy = reason { return "正在停用功能，请等它结束后再退出。" }
        return "\(FailureNotice.text(for: reason, in: catalog))。内容都还在，可以重试。"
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
                _ = await Prompt.show(PluginCenterDialogs.failure("没有重新启动", "请先退出 MacToolkit，再手动打开。"))
            }
        }
    }

    // MARK: Shell
    func openSearch() { searchPanel?.present() }
    func openSettings() { settings?.present() }
    func openPlugins() { settings?.present("plugins") }
    /// 必须离开当前主线程任务再退出：`.terminateLater` 会在 terminate 里嵌套运行循环，
    /// 若仍处在 MainActor 任务中，主队列不再前进，收尾永远跑不完（实测卡死）。
    func quit() { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
}
