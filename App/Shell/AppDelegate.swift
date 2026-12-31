import AppKit
import AppWords
import Contracts
import ExternalRequests
import Hotkeys
import LoginItem
import os
import PluginRuntime
import Providers
import Updates

extension OSSignposter {
    /// 检查工具从应用外读的路标（T07）。应用自己不计时，也不记任何内容。
    static let stage = OSSignposter(subsystem: "local.popdo.app", category: "stage")
}

/// 正式的偏好、数据目录、权限、全局键、钥匙串、剪贴板与网络只在这一个文件里出现，别处都由参数收下（包测试「正式值」逐个文件核对）。
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, Shell {
    private var lock: InstanceLock?
    private var folderCommands: Subscription?
    private(set) var composition: Composition?
    private let focus = FocusKeeper()
    private var statusMenu: StatusMenu?
    private var searchPanel: SearchPanel?
    private var settings: PopdoSettingsWindow?
    private var relaunch: Relaunch?
    private var replacer: UpdateReplacer?

    static let dataFolder = URL.applicationSupportDirectory.appending(path: "local.popdo.app/Data")
    static let lockFile = URL.applicationSupportDirectory.appending(path: "local.popdo.app/instance.lock")
    /// 更新时新旧两版在这里交接，两边都要找得到，不能改。
    static let handoverFolder = URL.applicationSupportDirectory.appending(path: "local.popdo.app/Update")
    /// 下载更新用的是其中的 `Updates`。
    static let caches = URL.cachesDirectory.appending(path: "local.popdo.app")
    static let updatePlace = UpdatePlace(app: Bundle.main.bundleURL, downloads: caches.appending(path: "Updates"))
    private static let handover = UpdateHandover(folder: handoverFolder)
    /// 正在运行的是哪一版。对调以后再去包里读，读到的是另一版，所以启动时就取好。
    private static let edition = { (info: [String: Any]) in UpdateHandover.edition(info["CFBundleShortVersionString"] as? String ?? "", info["CFBundleVersion"] as? String ?? "") }(Bundle.main.infoDictionary ?? [:])
    /// 系统设置里「为单个应用选语言」写的也是它。
    private static let languages = "AppleLanguages"

    /// 应用测试跑在本进程里，偏好域也与正式的相同。此时不启动外壳，测试自己装配所需对象。
    private var isTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isTesting else { return }
        let isAtLogin = Self.isAtLogin(NSAppleEventManager.shared().currentAppleEvent)   // 只有启动回调里读得到
        // 更新后由旧版打开。它已经不等了，就是正要把自己换回来，这一份不能再起来。
        let ticket = UpdateHandover.token(in: CommandLine.arguments).map { UpdateHandover.Ticket(token: $0, edition: Self.edition) }
        let stage = ticket.map(Self.handover.stage)
        if stage == .revoked { exit(0) }
        // 先于一切装配：第二份不创建任何监听，也不碰设置。
        guard let lock = InstanceLock(at: Self.lockFile) else { InstanceLock.activateOther(); exit(0) }
        self.lock = consume lock
        NSApp.mainMenu = MainMenu.make()
        // 只看启动这一刻：按住 Shift 即恢复启动，全部功能不运行，但仍可在「功能」总页关掉有问题的那个（PLG-05）。
        let isRecovering = NSEvent.modifierFlags.contains(.shift)
        let downloads = GitHubTransport(), updates = makeUpdates(downloads)
        let composition = Composition(
            shell: self, recovering: isRecovering, defaults: .standard, dataFolder: Self.dataFolder,
            permissions: SystemPermissions(system: .real, defaults: .standard, focus: focus, open: { NSWorkspace.shared.open($0) }), focus: focus,
            registrar: CarbonHotkeys(), secrets: KeychainStore(), pasteboard: .general, transport: SystemTransport(), downloads: downloads,
            serviceMenu: { NSApp.servicesProvider = $0 }, openWeb: { NSWorkspace.shared.open($0) },
            loginItem: SystemLoginItem(),
            language: LanguageCenter(declared: Bundle.main.localizations, load: {
                CFPreferencesCopyValue(Self.languages as CFString, kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
            }, save: { UserDefaults.standard.set($0, forKey: Self.languages) }, reopen: { [weak self] in self?.relaunch?.request() }), updates: updates)
        self.composition = composition
        relaunch = Relaunch(.init(
            quit: { [weak self] in self?.quit() }, prepare: composition.prepareToQuit,
            // 目录命令的端口也是独占的：旧的占着，新的一份就听不到，要等下次重开。
            withdrawKeys: { [weak self] in self?.folderCommands = nil; return composition.hotkeys.pauseAll() },
            yieldLock: { [weak self] in self?.lock = nil }, open: { await Self.openAgain(Self.updatePlace.app, [Relaunch.argument]) != nil },
            tellFailure: { [focus] in _ = await Prompt.show(PluginCenterDialogs.failure(tr("没有重新打开"), tr("请手动打开。")), focus: focus) }))
        replacer = UpdateReplacer(place: Self.updatePlace, edition: Self.edition, handover: Self.handover, steps: .init(
            open: Self.openAgain, takeLock: { [weak self] in self?.takeLock() ?? false }, yieldLock: { [weak self] in self?.lock = nil },
            prepare: { [focus] trouble in
                let text = switch trouble {
                case .notOpened: tr(key: .init("update.openByHand", defaultValue: "请手动打开。", comment: "「没有重新打开」下面的说明，更新没装成时用，关掉后应用退出"))
                case .stranded: tr("请打开访达中选中的旧版本。")
                }
                let alert = PluginCenterDialogs.failure(tr("没有重新打开"), text)
                return { _ = await Prompt.show(alert, focus: focus) }
            },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) }))
        statusMenu = composition.makeStatusMenu { [weak self] in self?.restart() }
        searchPanel = SearchPanel(center: composition.center, sources: composition.makeSearchSources(), modes: composition.searchModes, notices: composition.capabilities.service(.notices, for: composition.ledger.host), ask: { [focus] in await Prompt.show($0, focus: focus) })
        let settings = composition.makeSettings(autosaveName: PopdoSettingsWindow.savedName) { [weak self] in self?.restart() }
        self.settings = settings
        // 菜单栏图标已经有了，功能一个都还没启动。报到之后旧版就退出，再出错归恢复模式管。
        if let ticket, stage == .awaited, !Self.handover.arrive(ticket) { exit(0) }
        settleUpdate(ticket, hasJustArrived: stage == .awaited, updates)
        composition.launch()
        folderCommands = composition.listenForFolderCommands(in: Self.dataFolder.deletingLastPathComponent())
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

    /// 开新的一份，这一份还在。返回它的进程号，没开成是空。
    private static func openAgain(_ app: URL, _ arguments: [String]) async -> pid_t? {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = arguments
        return try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration).processIdentifier
    }

    // MARK: 更新

    /// 检查与更新。版本号写得不规矩就没有，关于页只剩版本和链接。
    private func makeUpdates(_ transport: any UpdateTransport) -> UpdateModel? {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let current = AppVersion(info["CFBundleShortVersionString"] as? String ?? ""), let build = Int(info["CFBundleVersion"] as? String ?? "") else { return nil }
        let updater = Updater(current: current, build: build, key: UpdateKey(info["PopdoUpdateKey"] as? String ?? ""), system: SystemVersion(ProcessInfo.processInfo.operatingSystemVersion),
                              caches: Self.caches, transport: transport) { folder in
            let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
            return values?.volumeAvailableCapacityForImportantUsage.flatMap { $0 > 0 ? Int($0) : nil } ?? values?.volumeAvailableCapacity
        }
        return UpdateModel(updater: updater, preferences: PreferenceVault(defaults: .standard).preferences(UpdateRecord.id, version: UpdateRecord.version),
                           canReplace: Self.updatePlace.canReplace, now: { .now }) { [weak self] in await self?.installUpdate($0) ?? .postponed }
    }
    /// 换上下载好的新版并重新打开。交给 `UpdateModel` 当安装的那一步。
    func installUpdate(_ staged: StagedUpdate) async -> UpdateOutcome {
        guard let replacer, let relaunch else { return .postponed }
        return await replacer.install(staged, through: relaunch)
    }
    private func takeLock() -> Bool {
        if lock != nil { return true }
        guard let lock = InstanceLock(at: Self.lockFile) else { return false }
        self.lock = consume lock
        return true
    }
    /// 上次更新剩下的收拾掉，没装成的原因报进 `updates`。没有更新过就只清没下载完的。
    /// - Parameter hasJustArrived: 刚用 `ticket` 报到，换下来的旧包可以删了。
    private func settleUpdate(_ ticket: UpdateHandover.Ticket?, hasJustArrived: Bool, _ updates: UpdateModel?) {
        let (hadUpdate, notice) = Self.handover.settle(as: Self.edition, keeping: ticket), place = Self.updatePlace
        updates?.settle(hadUpdate: hadUpdate, notice: notice, hasJustArrived: hasJustArrived, isStray: place.isStray)
        guard hadUpdate, !place.isStray else { return }
        // 先记下现在有哪些，随后新开始的下载不受影响。
        let leftovers = UpdateDisk.leftovers(beside: place.app, downloads: hasJustArrived ? place.downloads : nil)
        Task.detached(priority: .utility) {
            if hasJustArrived { try? await Task.sleep(for: .seconds(2), clock: .suspending) }   // 旧版还在退出，等它用完自己的包
            UpdateDisk.remove(leftovers)
        }
    }

    // MARK: Shell
    func openSearch() { searchPanel?.present() }
    func openSearch(in place: SearchToken) { searchPanel?.present(in: place) }
    func openSearch(on file: SearchToken) { searchPanel?.present(on: file) }
    func openIntake(_ file: FileRef) { searchPanel?.present(taking: file) }
    func openSettings() { settings?.present() }
    func openSettings(at page: String) { settings?.present(page) }
    func checkForUpdates() { openSettings(at: "about"); composition?.updates?.check() }
    func openPlugins() { settings?.present("features") }
    func openWelcome() { composition?.firstRun.present() }
    func appearanceMode() -> AppearanceMode { composition?.appearance.mode ?? .system }
    func chooseAppearance(_ mode: AppearanceMode) { composition?.appearance.choose(mode) }
    /// 必须离开当前主线程任务再退出：`.terminateLater` 会在 terminate 里嵌套运行循环，
    /// 若仍处在 MainActor 任务中，主队列不再前进，收尾永远跑不完（实测卡死）。
    func quit() { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil); self.relaunch?.quitReturned() } } }
}
