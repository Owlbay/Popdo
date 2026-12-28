import AppKit
import AppWords
import Contracts
import CryptoKit
import Foundation
import PluginRuntime
@testable import Popdo
import SwiftUI
import Synchronization
import Testing
import Updates

/// 不联网的出口：发布列表由测试给，别的地址一直等着，记下问过哪些。
private final class Answers: UpdateTransport {
    private let state: Mutex<(list: Data, asked: [URL], waited: [Bool])>
    init(_ list: String) { state = Mutex((Data(list.utf8), [], [])) }
    var list: String { get { state.withLock { String(decoding: $0.list, as: UTF8.self) } } set { state.withLock { $0.list = Data(newValue.utf8) } } }
    var asked: [URL] { state.withLock { $0.asked } }
    /// 每一次请求等不等网络。
    var waited: [Bool] { state.withLock { $0.waited } }
    func get(_ url: URL, limit: Int, waitsForNetwork: Bool, receive: @escaping @Sendable (Data) throws -> Void) async throws {
        let list = state.withLock { $0.asked.append(url); $0.waited.append(waitsForNetwork); return $0.list }
        guard url == UpdateRepository.popdo.list else { try await Task.sleep(for: .seconds(600)); return }
        try receive(list)
    }
}

/// 接好更新的一份装配。偏好在临时目录里，时钟由测试拨，唤醒与换日发到自己的通知中心。
@MainActor final class UpdateDesk {
    static let new = """
    [{"tag_name": "v0.3.0", "html_url": "https://github.com/Owlbay/Popdo/releases/tag/v0.3.0", "draft": false, "assets": [
      {"name": "Popdo-0.3.0-arm64.zip", "state": "uploaded", "size": 9574976, "browser_download_url": "https://github.com/a.zip"},
      {"name": "update.json", "state": "uploaded", "size": 1, "browser_download_url": "https://github.com/update.json"},
      {"name": "update.json.sig", "state": "uploaded", "size": 1, "browser_download_url": "https://github.com/update.json.sig"}]}]
    """
    let shell = RecordingShell(), defaults: UserDefaults, folder: URL, model: UpdateModel, app: Composition
    var now: Date { get { clock.now } set { clock.now = newValue } }
    private final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }
    private let clock = Clock(), transport: Answers, workspace = NotificationCenter(), days = NotificationCenter()
    private lazy var events = SystemEventMonitor(workspace: workspace, distributed: NotificationCenter(), local: NotificationCenter())
    /// 读过几次发布列表。
    var asked: Int { transport.asked.count { $0 == UpdateRepository.popdo.list } }
    var waited: [Bool] { transport.waited }
    /// 有没有开始下载。
    var isDownloading: Bool { transport.asked.contains { $0 != UpdateRepository.popdo.list } }
    var list: String { get { transport.list } set { transport.list = newValue } }
    var saved: Data? { defaults.data(forKey: "preferences.host.updates") }
    /// 下载更新用的目录。
    var downloads: URL { folder.appending(path: "Caches/Updates") }

    /// - Parameter payload: 偏好里原来存着的，不给就是没存过。
    init(_ folder: URL, payload: String? = nil, broken: Bool = false, list: String = UpdateDesk.new, recovering: Bool = false, canReplace: Bool = true) {
        let own = folder.appending(path: UUID().uuidString), transport = Answers(list), clock = clock
        self.folder = own; self.transport = transport
        try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: own.appending(path: "defaults").path)!
        if let payload { defaults.set(stored(payload), forKey: "preferences.host.updates") }
        if broken { defaults.set(Data("坏的".utf8), forKey: "preferences.host.updates") }
        let key = UpdateKey(UpdateKey.text(for: Curve25519.Signing.PrivateKey().publicKey))
        let updater = Updater(current: AppVersion("0.2.0")!, build: 2, key: key, system: SystemVersion("15.0")!, caches: own.appending(path: "Caches"), transport: transport) { _ in nil }
        model = UpdateModel(updater: updater, preferences: PreferenceVault(defaults: defaults).preferences(UpdateRecord.id, version: UpdateRecord.version), canReplace: canReplace, now: { clock.now }) { _ in .postponed }
        app = Composition(shell: shell, recovering: recovering, defaults: defaults, dataFolder: own.appending(path: "Data"), updates: model)
    }
    func start() { app.maintenance.start(events: events, notifications: days) }
    func wake() { workspace.post(name: NSWorkspace.didWakeNotification, object: nil) }
    func newDay() { days.post(name: .NSCalendarDayChanged, object: nil) }
    /// 该冒出来的请求都冒出来。
    func rest() async { try? await Task.sleep(for: .milliseconds(30)) }
    func menu() -> NSMenu {
        let menu = NSMenu()
        content.menuNeedsUpdate(menu)
        return menu
    }
    private(set) lazy var content = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime, vault: app.vault, updates: model, openAbout: { [shell] in shell.openSettings(at: "about") })
}

/// 不显示窗口，不联网，不打开浏览器和访达。
/// 要设 TEST_RUNNER_POPDO_LANGUAGE=en 再跑一次英文；设 TEST_RUNNER_POPDO_ABOUT_SHOTS=<目录> 时把首次窗口的图存到那里。
@MainActor @Suite(.serialized) final class 更新的接线 {
    private let folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private let on = #"{"isAutomatic":true}"#, version = AppVersion("0.3.0")!
    private var line: String { tr("更新到 \("0.3.0")") }
    private func found(_ desk: UpdateDesk) async { desk.model.check(); #expect(await eventually { desk.model.release != nil }) }

    // MARK: 偏好

    @Test func 存下来再读回来一样_写法固定() throws {
        let desk = UpdateDesk(folder)
        #expect(desk.model.memory == UpdateMemory() && desk.saved == nil)   // 没问过用户就是关着，也不先写一份
        desk.model.isAutomatic = true
        desk.model.didRollBack(from: version)
        let vault = PreferenceVault(defaults: desk.defaults), record = try #require(try vault.preferences("host.updates", version: 1).load(UpdateRecord.self) { _, _ in throw ActionError.stale })
        #expect(record.memory == desk.model.memory && record.rolledBack == ["0.3.0"] && record.isAutomatic == true)
    }
    @Test func 缺的项按默认_多出的项和认不出的版本不管() {
        #expect(UpdateDesk(folder, payload: "{}").model.memory == UpdateMemory())
        let desk = UpdateDesk(folder, payload: #"{"isAutomatic":true,"lastSuccess":100,"rolledBack":["0.3.0","坏的"],"以后加的":{"version":"0.4.0"}}"#)
        #expect(desk.model.memory == UpdateMemory(isAutomatic: true, lastSuccess: Date(timeIntervalSinceReferenceDate: 100), rolledBack: [version]) && desk.app.vault.damaged.isEmpty)
    }
    @Test func 写坏了按默认值_照常启动_原数据留着() async {
        for desk in [UpdateDesk(folder, broken: true), UpdateDesk(folder, payload: #"{"isAutomatic":"是"}"#)] {
            let old = desk.saved
            #expect(desk.model.memory == UpdateMemory())
            desk.start(); await desk.rest()
            #expect(desk.asked == 0 && desk.saved == old && !desk.content.needsAttention && !desk.app.pluginCenter.showsOverview)
            desk.model.isAutomatic = true
            #expect(desk.defaults.data(forKey: "preferences-backup.host.updates") == old && desk.saved != old)
        }
    }

    // MARK: 记住查到的

    private func remembered(_ version: String = "0.3.0", page: String = "https://github.com/Owlbay/Popdo/releases/tag/v0.3.0", files: Bool = true, rest: String = "") -> String {
        let parts = files ? #","files":{"archive":"https://github.com/a.zip","manifest":"https://github.com/update.json","signature":"https://github.com/update.json.sig","size":9574976}"# : ""
        return #"{"found":{"version":"\#(version)","page":"\#(page)"\#(parts)}\#(rest)}"#
    }
    @Test func 查到的存下来_重新打开后不联网菜单里就有_点了直接下载() async throws {
        let first = UpdateDesk(folder)
        await found(first)
        #expect(await eventually { first.model.memory.found == first.model.release })
        let record = try #require(try first.app.vault.preferences(UpdateRecord.id, version: 1).load(UpdateRecord.self) { _, _ in throw ActionError.stale })
        #expect(record.memory == first.model.memory && record.found?.version == "0.3.0" && record.found?.files?.size == 9_574_976)
        let desk = UpdateDesk(folder, payload: remembered()), old = desk.saved   // 写法固定，读得出
        #expect(desk.model.release == first.model.release && desk.menu().titles.contains(line))
        desk.model.settle(hadUpdate: false, notice: nil, hasJustArrived: false, isStray: false)
        desk.start(); await desk.rest()
        #expect(desk.asked == 0 && desk.saved == old && desk.app.pageAtLaunch(atLogin: false, reopened: false) == nil)
        try desk.menu().choose(line)
        #expect(await eventually { desk.isDownloading } && desk.asked == 0)
        desk.model.cancel()
        #expect(desk.model.state == first.model.state)
    }
    @Test func 装上了_附件不齐的不恢复_写坏了只丢这一项() {
        for payload in [remembered("0.2.0"), remembered("0.1.0"), remembered(files: false), remembered(page: "https://evil.com/")] {
            let desk = UpdateDesk(folder, payload: payload)
            #expect(desk.model.state == .idle && desk.model.memory.found != nil && !desk.menu().titles.contains(line), "\(payload)")
        }
        let rest = #""isAutomatic":true,"lastSuccess":100,"rolledBack":["0.3.0"]"#, others = UpdateMemory(isAutomatic: true, lastSuccess: Date(timeIntervalSinceReferenceDate: 100), rolledBack: [version])
        for found in [#""坏的""#, "3", "null", "{}", #"{"version":"0.4.0"}"#, #"{"version":"新的","page":"https://github.com/"}"#, #"{"version":"0.4.0","page":"https://github.com/","files":{"archive":1}}"#] {
            let desk = UpdateDesk(folder, payload: "{\(rest),\"found\":\(found)}")
            #expect(desk.model.memory == others && desk.model.state == .idle && desk.app.vault.damaged.isEmpty, "\(found)")
        }
        let back = UpdateDesk(folder, payload: remembered(rest: #","rolledBack":["0.3.0"]"#))
        #expect(back.model.state == back.model.release.map { .available($0) } && !back.menu().titles.contains(line))
    }
    @Test func 上次没装成的先说_新版本还在菜单里() {
        let desk = UpdateDesk(folder, payload: remembered())
        desk.model.settle(hadUpdate: true, notice: notice(.denied), hasJustArrived: false, isStray: false)
        #expect(desk.model.state == .failed(.replaceDenied) && desk.menu().titles.contains(line) && desk.app.pageAtLaunch(atLogin: false, reopened: false) == "about")
    }

    // MARK: 什么时候查（A4）

    @Test func 启动_唤醒_换日都会查_一天至多一次() async {
        let desk = UpdateDesk(folder, payload: on, list: "[]")
        desk.start(); #expect(await eventually { desk.model.state == .upToDate } && desk.asked == 1)
        desk.wake(); desk.newDay(); await desk.rest(); #expect(desk.asked == 1)
        desk.now += 24 * 3600
        desk.wake(); #expect(await eventually { desk.asked == 2 && desk.model.memory.lastSuccess == desk.now })
        desk.now += 24 * 3600
        desk.newDay(); #expect(await eventually { desk.asked == 3 })
        #expect(await eventually { desk.model.memory.lastSuccess == desk.now })
        desk.model.check(); #expect(await eventually { desk.asked == 4 } && desk.waited == [true, true, true, false])   // 只有自动的等网络
    }
    @Test func 失败后满一小时_等到下一个时机才再试() async {
        let desk = UpdateDesk(folder, payload: on, list: "不是列表")
        desk.start(); #expect(await eventually { desk.asked == 1 }); await desk.rest()
        #expect(desk.model.state == .idle && desk.model.memory.lastSuccess == nil)
        desk.now += 3599; desk.wake(); await desk.rest(); #expect(desk.asked == 1)
        desk.now += 1; await desk.rest(); #expect(desk.asked == 1)   // 没有定时器，自己不会冒出来
        desk.wake(); #expect(await eventually { desk.asked == 2 })
    }
    @Test func 关着或在恢复模式_三个时机都是零请求_手动照样能查能装() async {
        for desk in [UpdateDesk(folder), UpdateDesk(folder, payload: #"{"isAutomatic":false}"#), UpdateDesk(folder, payload: on, recovering: true)] {
            desk.start(); desk.wake(); desk.newDay(); await desk.rest()
            #expect(desk.asked == 0)
            await found(desk)
            #expect(desk.asked == 1)
            desk.model.update()
            #expect(await eventually { desk.isDownloading })
            desk.model.cancel()
        }
    }

    // MARK: 首次窗口（A7）

    private func draft(_ desk: UpdateDesk, isFirst: Bool = true) -> FirstRunModel {
        FirstRunModel(center: desk.app.center, hotkeys: desk.app.hotkeys, isFirst: isFirst, isEnabled: desk.app.runtime.isOn, isAutomatic: { desk.model.isAutomatic })
    }
    @Test func 点开始之前不联网也不写偏好_勾着点开始才查() async {
        let desk = UpdateDesk(folder), model = draft(desk)
        desk.start(); desk.wake(); desk.newDay()
        model.setChecksUpdates(false); model.setChecksUpdates(true); await desk.rest()
        #expect(model.checksUpdates == true && desk.asked == 0 && desk.saved == nil)
        desk.app.finishFirstRun(.started(model.chosen, model.choice))
        #expect(desk.model.isAutomatic && desk.saved != nil)
        #expect(await eventually { desk.asked == 1 })
    }
    @Test func 取消勾选或直接关窗_之后仍是零请求() async {
        for closes in [false, true] {
            let desk = UpdateDesk(folder), model = draft(desk)
            desk.start()
            if closes { desk.app.finishFirstRun(.closed) } else { model.setChecksUpdates(false); desk.app.finishFirstRun(.started(model.chosen, model.choice)) }
            desk.now += 48 * 3600; desk.wake(); desk.newDay(); await desk.rest()
            #expect(!desk.model.isAutomatic && desk.asked == 0, "\(closes)")
        }
    }
    @Test func 以前设置过的再打开_照现在的开关_恢复模式里点开始也不查() async {
        let old = UpdateDesk(folder), chosen = UpdateDesk(folder, payload: on, recovering: true)
        #expect(draft(old, isFirst: false).checksUpdates == false && draft(chosen, isFirst: false).checksUpdates == true)
        let model = draft(old, isFirst: false)
        old.model.isAutomatic = true; #expect(model.checksUpdates == true)   // 窗开着时在关于页改了，跟着走
        chosen.app.finishFirstRun(.started([:], draft(chosen).choice)); await chosen.rest()
        #expect(chosen.model.isAutomatic && chosen.asked == 0)
        #expect(FirstRunModel(center: old.app.center, hotkeys: old.app.hotkeys).choice.checksUpdates == nil)
    }

    private struct Page: View {
        let model: FirstRunModel
        var body: some View { FirstRunView(model: model) {}.background(.page) }
    }
    @Test func 勾选框在开始左边_不加高_点得动() async throws {
        let desk = UpdateDesk(folder), model = draft(desk), page = Offstage(Page(model: model), width: 520)
        let bare = Offstage(Page(model: FirstRunModel(center: desk.app.center, hotkeys: desk.app.hotkeys, isEnabled: desk.app.runtime.isOn)), width: 520)
        #expect(!bare.texts.contains(tr("自动检查更新")) && bare.view.frame.height == page.view.frame.height)
        let box = try #require(page.elements.first { $0.label == tr("自动检查更新") && $0.role == NSAccessibility.Role.checkBox.rawValue }), start = try #require(page.labeled(tr("开始")))
        #expect(box.frame.minX >= 28 && box.frame.maxX < start.frame.minX && abs(box.frame.midY - start.frame.midY) < 2, "\(box.frame) \(start.frame)")
        box.press()
        #expect(await eventually { model.checksUpdates == false } && desk.saved == nil)
        guard let folder = ProcessInfo.processInfo.environment["POPDO_ABOUT_SHOTS"].map({ URL(filePath: $0) }) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            let page = Offstage(Page(model: draft(desk)), width: 520, look), rep = try #require(page.view.bitmapImageRepForCachingDisplay(in: page.view.bounds))
            page.view.cacheDisplay(in: page.view.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appending(path: "first-\(Words.language.rawValue)-\(look == .aqua ? "light" : "dark").png"))
        }
    }

    // MARK: 菜单

    @Test func 有新版本时设置上面多一行_变回最新后消失_图标不变() async throws {
        let desk = UpdateDesk(folder), settings = tr("设置…"), before = desk.menu().titles
        #expect(!before.contains(line))
        await found(desk)
        let after = desk.menu()
        #expect(after.titles.filter { $0 != line } == before && after.titles.firstIndex(of: settings).map { after.titles[$0 - 1] } == line)
        let row = try #require(after.items.first { $0.title == line })
        #expect(row.image != nil && !desk.content.needsAttention)
        desk.list = "[]"; desk.model.check()
        #expect(await eventually { desk.model.state == .upToDate } && desk.menu().titles == before)
        // 退回过的不再提。
        desk.list = UpdateDesk.new; desk.model.didRollBack(from: version); await found(desk)
        #expect(desk.menu().titles == before)
    }
    @Test func 点那一行就更新并打开关于页_不能替换时只打开() async throws {
        let desk = UpdateDesk(folder), blocked = UpdateDesk(folder, canReplace: false)
        for one in [desk, blocked] { await found(one); try one.menu().choose(line); #expect(one.shell.calls == ["settings:about"]) }
        #expect(await eventually { desk.isDownloading })
        guard case .downloading = desk.model.state else { Issue.record("\(desk.model.state)"); return }
        try desk.menu().choose(line)                                           // 正在下载时再点，只是打开关于页
        #expect(desk.shell.calls.count == 2 && desk.menu().titles.contains(line))
        desk.model.cancel(); await blocked.rest()
        guard case .available = blocked.model.state else { Issue.record("\(blocked.model.state)"); return }
        #expect(!blocked.isDownloading)
    }
    @Test func 恢复模式的菜单里也有() async throws {
        let desk = UpdateDesk(folder, recovering: true)
        await found(desk)
        #expect(desk.menu().titles.suffix(4) == [tr("正常启动"), line, tr("设置…"), tr("退出")])
        try desk.menu().choose(line)
        #expect(await eventually { desk.isDownloading })
        desk.model.cancel()
    }

    // MARK: 搜索

    @Test(arguments: [false, true]) func 搜得到检查更新与关于_中英文都行(recovering: Bool) async throws {
        let desk = UpdateDesk(folder, recovering: recovering)
        func rows(_ query: String) -> [SearchResult] { CommandSource(center: desk.app.center, shortcut: { _ in nil }).rows(query) }
        for (query, id) in [("检查更新", "host.updates.check"), ("jcgx", "host.updates.check"), ("升级", "host.updates.check"), ("check for updates", "host.updates.check"), ("update", "host.updates.check"), ("更新", "host.updates.check"),
                            ("关于", "host.about"), ("关于 Popdo", "host.about"), ("guanyu", "host.about"), ("about", "host.about"), ("版本", "host.about"), ("version", "host.about")] {
            #expect(rows(query).contains { $0.id == id }, "\(query)：\(rows(query).map(\.title))")
        }
        try await #require(rows("检查更新").first { $0.id == "host.updates.check" }?.actions.first).perform()
        #expect(await eventually { desk.shell.calls == ["updates"] })
        try await #require(rows("关于").first { $0.id == "host.about" }?.actions.first).perform()
        #expect(await eventually { desk.shell.calls == ["updates", "settings:about"] })
    }

    // MARK: 启动时了结上一次

    /// 下载目录里放一份，返回里面的应用。
    private func leave(_ desk: UpdateDesk) throws -> URL {
        let app = desk.downloads.appending(path: "\(UUID().uuidString)/package/Popdo.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        return app
    }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    private func notice(_ reason: UpdateNotice.Reason, _ package: URL? = nil) -> UpdateNotice { UpdateNotice(reason: reason, version: "0.3.0", kept: "0.2.0-2", package: package) }

    @Test func 没装成的三种原因都报进来_启动后打开关于页() throws {
        for (reason, failure) in [(.rolledBack, .rolledBack(version)), (.denied, .replaceDenied), (.rejected, .rejected(version))] as [(UpdateNotice.Reason, UpdateFailure)] {
            let desk = UpdateDesk(folder), app = try leave(desk)
            #expect(desk.app.pageAtLaunch(atLogin: false, reopened: false) == nil)
            desk.model.settle(hadUpdate: true, notice: notice(reason, reason == .denied ? app : nil), hasJustArrived: false, isStray: false)
            #expect(desk.model.state == .failed(failure))
            #expect(desk.model.stagedApp == (reason == .denied ? app : nil) && desk.model.memory.rolledBack == (reason == .rolledBack ? [version] : []))
            #expect(desk.app.pageAtLaunch(atLogin: false, reopened: false) == "about" && desk.app.pageAtLaunch(atLogin: true, reopened: false) == nil)   // 登录时只出现图标
        }
    }
    @Test func 刚更新完不打开关于页() {
        let desk = UpdateDesk(folder)
        desk.model.settle(hadUpdate: true, notice: nil, hasJustArrived: true, isStray: false)
        #expect(desk.model.state == .idle && desk.app.pageAtLaunch(atLogin: false, reopened: false) == nil)
    }
    @Test func 用不着的下载才清() async throws {
        func remains(_ hadUpdate: Bool, _ reason: UpdateNotice.Reason? = nil, hasJustArrived: Bool = false, isStray: Bool = false) async throws -> Bool {
            let desk = UpdateDesk(folder), app = try leave(desk)
            desk.model.settle(hadUpdate: hadUpdate, notice: reason.map { notice($0, app) }, hasJustArrived: hasJustArrived, isStray: isStray)
            for _ in 0..<100 where exists(app) { try await Task.sleep(for: .milliseconds(2)) }
            return exists(app)
        }
        #expect(try await !remains(false))                                      // 平常启动：上次没下载完的
        #expect(try await !remains(true, .rolledBack))
        #expect(try await !remains(true, .rejected))
        #expect(try await remains(true, .denied))                               // 要给用户看
        #expect(try await remains(false, isStray: true))                        // 正从那里运行
        #expect(try await remains(true, hasJustArrived: true))                  // 旧版还在从那里退出，另有人过两秒删
        #expect(try await remains(true))                                        // 别的一份可能正等着报到，要换回去的旧包在那里
    }
}
