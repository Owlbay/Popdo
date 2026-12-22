import AppKit
import Contracts

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, Shell {
    private var lock: InstanceLock?
    private var composition: Composition?
    private var statusMenu: StatusMenu?
    private var searchPanel: SearchPanel?
    private var settings: SettingsWindow?

    /// 应用测试跑在本进程里，此时不启动外壳，测试自己装配所需对象。
    private var isTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isTesting else { return }
        // 先于一切装配：第二份不创建任何监听，也不碰偏好。
        guard let lock = InstanceLock(at: InstanceLock.defaultURL) else { InstanceLock.activateOther(); exit(0) }
        self.lock = consume lock
        NSApp.mainMenu = MainMenu.make()
        let composition = Composition(shell: self), center = composition.center
        self.composition = composition
        center.onFailure = { [unowned center, permissions = composition.permissions] in
            FailureNotice.show($0, $1, catalog: center.catalog, permissions: permissions)
        }
        statusMenu = StatusMenu(center: center, shortcut: composition.shortcut)
        searchPanel = SearchPanel(center: center, sources: [CommandSource(center: center, shortcut: composition.shortcut)])
        settings = SettingsWindow(pages: composition.settingsPages { [weak self] in self?.settings?.window?.close() })

        if !UserDefaults.standard.bool(forKey: "host.welcomed") {
            UserDefaults.standard.set(true, forKey: "host.welcomed")
            settings?.present("welcome")
        }
    }
    /// 已在运行时再次从访达、启动台打开。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { openSettings(); return false }

    // MARK: Shell
    func openSearch() { searchPanel?.present() }
    func openSettings() { settings?.present() }
    func openPlugins() { settings?.present("plugins") }
    /// 必须离开当前主线程任务再退出：T03 接上收尾后走 `.terminateLater`，它会在 terminate 里嵌套运行循环，
    /// 若仍处在 MainActor 任务中，主队列不再前进，收尾永远跑不完（实测卡死）。
    func quit() { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
}
