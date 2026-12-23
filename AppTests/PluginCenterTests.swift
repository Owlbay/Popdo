import AppKit
import CapabilityAccess
import CommandRouting
import Contracts
import Foundation
@testable import MacToolkit
import PluginRuntime
import Testing

/// 测试插件的两个组件共用的行为。只在测试里，不进正式应用。
@MainActor private final class Part {
    static var parts: [ComponentID: Part] = [:]
    static func of(_ id: ComponentID) -> Part { parts[id] ?? { let part = Part(); parts[id] = part; return part }() }
    var created = 0, loaded: Int?, failsToLoad = false, performed = 0, keepsHold = false
    var error: ActionError?
    /// 执行到一半要做的事，默认立即完成。
    var work: () async throws(ActionError) -> Void = {}
    private(set) var events: [String] = []
    /// 升级时收到的旧版本号。
    private(set) var migratedFrom: Int?
    var unsaved: [String] = [], saveError: ActionError?, saved: [String] = []
    private(set) var ids: [String: ContentSource] = [:], hold: Hold?

    func start(_ context: ComponentContext) {
        created += 1; hold = nil
        do { loaded = try context.service(.preferences).load(Int.self) { self.migratedFrom = $0; return try JSONDecoder().decode(Int.self, from: $1) * 10 }; failsToLoad = false } catch { loaded = nil; failsToLoad = true }
    }
    func perform(_ context: ComponentContext) async throws(ActionError) -> Content {
        if let error { throw error }
        defer { events.append("动作结束") }
        try await work()
        performed += 1
        if hold?.isReleased != false { hold = context.owner.ledger.hold(label: "图像 8 × 6", bytes: 192, for: context.owner) }
        return .empty
    }
    var items: [UnsavedItem] {
        unsaved.map { title in
            let source = ids[title] ?? ContentSource(); ids[title] = source
            return UnsavedItem(id: source.current, title: title) { () throws(ActionError) in
                if let error = self.saveError { throw error }
                self.saved.append(title); self.unsaved.removeAll { $0 == title }
            }
        }
    }
    func stop() { events.append("收尾"); if !keepsHold { hold?.release(); unsaved = [] } }
}
@MainActor private final class Shoot: Component {
    nonisolated static let manifest = ComponentManifest(id: "demo.shoot", title: "取图", summary: "测试组件一", enabledByDefault: true, actions: [
        ActionDescriptor(id: "demo.take", title: "拍一张", aliases: ["快照"], symbol: "camera", permissions: []),
        ActionDescriptor(id: "demo.need", title: "需要授权", symbol: "lock", permissions: [.screenCapture]),
    ], optional: [Capability.preferences.id, "demo.board"], permissions: [.screenCapture: "测试用途"], storedData: ["记录", "缩略图"])
    private let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context; Part.of("demo.shoot").start(context) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await Part.of("demo.shoot").perform(context) }
    var unsaved: [UnsavedItem] { Part.of("demo.shoot").items }
    func shutdown() async throws(ActionError) { Part.of("demo.shoot").stop() }
}
@MainActor private final class Board: Component {
    nonisolated static let manifest = ComponentManifest(id: "demo.board", title: "图板", summary: "测试组件二", enabledByDefault: true, actions: [
        ActionDescriptor(id: "demo.pin", title: "钉住", symbol: "pin"),
    ], optional: [Capability.preferences.id], provides: ["demo.board"], storedData: ["图板内容"])
    private let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context; Part.of("demo.board").start(context) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await Part.of("demo.board").perform(context) }
    var unsaved: [UnsavedItem] { Part.of("demo.board").items }
    func shutdown() async throws(ActionError) { Part.of("demo.board").stop() }
}
/// 两个默认都关的组件，像「录制」。
@MainActor private final class Film: Component {
    nonisolated static let manifest = ComponentManifest(id: "demo.film", title: "影片", enabledByDefault: false, actions: [ActionDescriptor(id: "demo.film", title: "录影片")],
                                                         optional: [Capability.preferences.id], settingsVersion: 2)
    init(context: ComponentContext) throws(ActionError) { Part.of("demo.film").start(context) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}
@MainActor private final class Loop: Component {
    nonisolated static let manifest = ComponentManifest(id: "demo.loop", title: "动图", enabledByDefault: false, actions: [ActionDescriptor(id: "demo.loop", title: "录动图")])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

@MainActor @Suite(.serialized, .ownsScreen) final class 插件中心 {
    let folder = temporaryFolder(), defaults = UserDefaults.fresh, desk = FakeDesk(), permissions = NoPermissions(), shell = RecordingShell()
    private let shoot: Part, board: Part
    private var settings: SettingsWindow?
    init() { Part.parts = [:]; shoot = Part.of("demo.shoot"); board = Part.of("demo.board") }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// 真实装配。再调用一次等于重启：偏好与数据目录相同。
    func launch(recovering: Bool = false) -> Composition {
        let registrations = [Registration(plugin: "demo", components: [Shoot.self, Board.self]), Registration(plugin: "film", components: [Film.self, Loop.self])]
        let headers = [PluginManifest(id: "demo", title: "图像", symbol: "camera", order: 1, components: []),
                       PluginManifest(id: "film", title: "录制", symbol: "record.circle", order: 2, components: [])]
        let app = Composition(shell: shell, recovering: recovering, defaults: defaults, dataFolder: folder, permissions: permissions, focus: desk.focus,
                              registrations: registrations, plugins: Composition.plugins(from: headers, registrations))
        app.pluginCenter.start()
        return app
    }
    func run(_ app: Composition, _ action: ActionID) async throws { _ = try await app.center.start(Invocation(action: action, source: .menu)).value.get() }
    func enabled(_ app: Composition) -> Set<ComponentID> { app.runtime.switches.enabled }
    func menuTitles(_ app: Composition) -> [String] {
        let menu = StatusMenu(center: app.center, shortcut: { _ in nil }, runtime: app.runtime, vault: app.vault); defer { menu.remove() }
        menu.menuNeedsUpdate(menu.item.menu!)
        return menu.item.menu!.entries.map(\.title)
    }
    func searchTitles(_ app: Composition) -> [String] {
        var titles: [String] = []
        _ = CommandSource(center: app.center, shortcut: { _ in nil }).search("") { if case .finished(let items) = $0 { titles = items.map(\.title) } }
        return titles
    }
    func present(_ app: Composition) throws -> NSWindow {
        let settings = SettingsWindow(pages: app.settingsPages {}, focus: desk.focus)
        self.settings = settings
        app.attachDialogs { [weak settings] in settings?.window }
        settings.present("plugins")
        return try #require(settings.window)
    }

    // MARK: 开关

    @Test func 开关十次再重启_状态保留_每个命令只出现一次_只执行一次() async throws {
        let app = launch(), host = ["搜索", "管理功能…", "设置…", "退出"]
        for _ in 0..<10 {
            await app.pluginCenter.setPlugin("demo", on: false); #expect(menuTitles(app) == host)
            await app.pluginCenter.setPlugin("demo", on: true)
            await app.pluginCenter.setComponent("demo.board", on: false); await app.pluginCenter.setComponent("demo.board", on: true)
        }
        #expect(shoot.created == 0 && board.created == 0)                 // 只开关不创建实例
        await app.pluginCenter.setComponent("demo.shoot", on: false)
        let next = launch()
        #expect(enabled(next) == ["demo.board"] && menuTitles(next) == ["搜索", "搜索", "钉住", "管理功能…", "设置…", "退出"] && searchTitles(next).filter { $0 == "钉住" }.count == 1)
        try await run(next, "demo.pin")
        #expect(board.performed == 1 && board.created == 1 && shoot.created == 0)
    }

    @Test func 只留一个组件_关掉总开关再打开仍只有它() async throws {
        let app = launch(), center = app.pluginCenter
        await center.setComponent("demo.shoot", on: false)
        await center.setPlugin("demo", on: false)
        #expect(center.plugins[0].reopening == ["图板"] && !center.plugins[0].isOn && enabled(app).isEmpty)
        let next = launch()
        await next.pluginCenter.setPlugin("demo", on: true)
        #expect(enabled(next) == ["demo.board"])
        await next.pluginCenter.setComponent("demo.board", on: false)      // 逐个关掉最后一个，下次按首次处理
        #expect(next.pluginCenter.plugins[0].reopening == ["取图", "图板"] && !menuTitles(next).contains("钉住") && !searchTitles(next).contains("钉住"))
        #expect(next.center.availability(of: "demo.pin", kind: .empty, from: .hotkey) == .disabled("demo.board"))
        await next.pluginCenter.setPlugin("demo", on: true)
        #expect(enabled(next) == ["demo.shoot", "demo.board"])
    }

    @Test func 默认都关的插件先勾选_不自行决定() async {
        let app = launch(), center = app.pluginCenter
        await center.setPlugin("film", on: true)
        #expect(center.choosing?.id == "film" && enabled(app).isDisjoint(with: ["demo.film", "demo.loop"]))
        await center.open(["demo.loop"])
        #expect(center.choosing == nil && enabled(app).contains("demo.loop") && !enabled(app).contains("demo.film"))
    }

    @Test func 查看插件中心不创建实例_不请求授权() throws {
        let app = launch(), window = try present(app); defer { window.close() }
        app.pluginCenter.path = ["demo.shoot"]
        window.contentView?.layoutSubtreeIfNeeded()
        for _ in 0..<5 { app.runtime.changes.send() }
        #expect(shoot.created == 0 && board.created == 0 && permissions.asked == 0)
        #expect(app.pluginCenter.row("demo.shoot")?.statusText == "需授权" && app.pluginCenter.row("demo.board")?.statusText == "待命")
    }

    // MARK: 未保存

    @Test func 停用时取消_总询问与逐项询问都保持原状() async throws {
        let app = launch(), window = try present(app); defer { window.close() }
        try await run(app, "demo.take"); try await run(app, "demo.pin")
        shoot.unsaved = ["稿一"]; board.unsaved = ["稿二", "稿三"]
        for steps in [[("取消", "有 3 项未保存")], [("逐项处理…", "有 3 项未保存"), ("不保存", "「稿二」"), ("取消", "「稿三」")]] {
            let stop = Task { await app.pluginCenter.setPlugin("demo", on: false) }
            for (button, text) in steps { try await click(button, in: text) }
            await stop.value
            #expect(enabled(app) == ["demo.shoot", "demo.board"] && shoot.unsaved.count == 1 && board.unsaved.count == 2 && board.saved.isEmpty)
        }
        #expect(app.pluginCenter.row("demo.shoot")?.state == .live && shoot.created == 1 && menuTitles(app).contains("拍一张"))
    }

    @Test func 保存失败_说明原因且都还在_重试后停用() async throws {
        let app = launch(), window = try present(app); defer { window.close() }
        try await run(app, "demo.take"); try await run(app, "demo.pin")
        shoot.unsaved = ["稿一"]; board.saveError = .failed(.diskFull, "磁盘空间不足"); board.unsaved = ["稿二"]
        var stop = Task { await app.pluginCenter.setPlugin("demo", on: false) }
        try await click("全部保存", in: "有 2 项未保存")
        try await click("关闭", in: "磁盘空间不足")
        await stop.value
        #expect(enabled(app) == ["demo.shoot", "demo.board"] && board.unsaved == ["稿二"] && app.pluginCenter.row("demo.board")?.isBusy == false)
        board.saveError = nil
        stop = Task { await app.pluginCenter.setPlugin("demo", on: false) }
        // 上次先存图板就失败了，两项都还没存，所以仍是 2 项。
        try await click("全部保存", in: "有 2 项未保存")
        await stop.value
        #expect(enabled(app).isEmpty && shoot.saved == ["稿一"] && board.saved == ["稿二"])
    }

    /// 三个按键各对应一个按钮：回车保存，Esc 取消，⌘⌫ 不保存。连按回车或 Esc 都丢不掉内容。
    @Test func 单项询问的按键与答案() async throws {
        let version = ContentSource().current
        let item = UnsavedItem(id: version, title: "稿") {}
        let catalog = launch().center.catalog
        func ask() -> Task<[ContentVersion: UnsavedDecision]?, Never> {
            Task { await PluginCenterDialogs.askUnsaved([("demo.board", item)], in: catalog) { await Prompt.show($0) } }
        }
        for (code, characters, modifiers, expected) in [(36, "\r", [], [version: .save]), (53, "\u{1B}", [], nil),
                                                        (51, "\u{8}", .command, [version: .discard])] as [(UInt16, String, NSEvent.ModifierFlags, [ContentVersion: UnsavedDecision]?)] {
            let answer = ask()
            #expect(await eventually { sheets("保存「稿」？").first?.isKeyWindow == true })
            let window = try #require(sheets("保存「稿」？").first)
            #expect(sheets("不保存就会丢失。").count == 1)
            press(code, characters, modifiers, in: window)
            #expect(await answer.value == expected, "\(code)")
        }
        // 点按钮同样按按钮认。
        for (button, expected) in [("保存…", [version: .save]), ("取消", nil), ("不保存", [version: .discard])] as [(String, [ContentVersion: UnsavedDecision]?)] {
            let answer = ask()
            try await click(button, in: "保存「稿」？")
            #expect(await answer.value == expected, "\(button)")
        }
    }

    @Test func 清除_重置与失败提示能用Esc() async throws {
        let manifest = try #require(launch().center.catalog.component("demo.shoot"))
        for (alert, text, expected) in [
            (PluginCenterDialogs.erase(manifest, bytes: 0, isOn: true), "会先关闭取图。", NSApplication.ModalResponse.alertSecondButtonReturn),
            (PluginCenterDialogs.reset("取图"), "设置回到默认，它的窗口会关闭。快捷键不变。", .alertSecondButtonReturn),
            (PluginCenterDialogs.failure("没有退出", "自动测试原因"), "自动测试原因。", .alertFirstButtonReturn),
        ] {
            let reply = Task { await Prompt.show(alert) }
            try await answer(text, 53, "\u{1B}")
            #expect(await reply.value == expected, "\(text)")
        }
    }

    @Test func 明确放弃后停用_不保存() async throws {
        let app = launch()
        try await run(app, "demo.pin"); board.unsaved = ["稿"]
        let stop = Task { await app.pluginCenter.setComponent("demo.board", on: false) }
        try await click("不保存", in: "保存「稿」？")
        await stop.value
        #expect(enabled(app) == ["demo.shoot"] && board.saved.isEmpty && board.unsaved.isEmpty)
    }

    @Test func 退出_取消则留下_放弃才走_没放干净不拦() async throws {
        let app = launch()
        try await run(app, "demo.pin"); board.unsaved = ["稿"]
        var quit = Task { await app.prepareToQuit() }
        try await click("取消", in: "保存「稿」？")
        #expect(await quit.value == .cancelled && board.unsaved == ["稿"])
        try await run(app, "demo.pin")                                    // 取消后照常可用
        board.saveError = .failed(.file, "写不进去")
        quit = Task { await app.prepareToQuit() }
        try await click("保存…", in: "保存「稿」？")
        #expect(await quit.value == .failed(.file, "写不进去") && board.unsaved == ["稿"])
        board.keepsHold = true
        quit = Task { await app.prepareToQuit() }
        try await click("不保存", in: "保存「稿」？")
        #expect(await quit.value == nil && enabled(launch()) == ["demo.shoot", "demo.board"])   // 退出不改开关
    }

    // MARK: 损坏与恢复

    @Test func 单项配置损坏不影响别的_只重置这一项() async throws {
        let vault = PreferenceVault(defaults: defaults), broken = Data("坏的".utf8)
        try vault.preferences("demo.board", version: 1).save(7)
        defaults.set(broken, forKey: "preferences.demo.shoot")
        let app = launch(), center = app.pluginCenter
        try await run(app, "demo.take"); try await run(app, "demo.pin")
        #expect(shoot.failsToLoad && shoot.performed == 1 && board.loaded == 7)
        #expect(center.row("demo.shoot")?.issues.contains(.preferences(backedUp: false)) == true && center.row("demo.board")?.issues == [])
        #expect(defaults.data(forKey: "preferences.demo.shoot") == broken)   // 原数据没有被覆盖

        var reset = Task { await center.resetPreferences("demo.shoot") }
        try await click("取消", in: "重置「取图」的设置"); await reset.value
        #expect(defaults.data(forKey: "preferences.demo.shoot") == broken && shoot.created == 1)
        reset = Task { await center.resetPreferences("demo.shoot") }
        try await click("重置", in: "重置「取图」的设置"); await reset.value
        #expect(defaults.data(forKey: "preferences.demo.shoot") == nil && enabled(app) == ["demo.shoot", "demo.board"])
        #expect(center.row("demo.shoot")?.issues.contains(.preferences(backedUp: false)) == false && defaults.data(forKey: "preferences.demo.board") != nil)
        try await run(app, "demo.take")
        #expect(shoot.created == 2 && !shoot.failsToLoad && board.created == 1)   // 旧实例已停，不会把旧值写回来
    }

    @Test func 开关记录损坏_按默认启动并提示_重置后保留当前状态() async throws {
        defaults.set(Data("坏的".utf8), forKey: "preferences.host.switches")
        let app = launch(), center = app.pluginCenter
        #expect(enabled(app) == ["demo.shoot", "demo.board"] && center.damagedHostItems == ["host.switches"])
        await center.setComponent("demo.shoot", on: false)
        #expect(defaults.data(forKey: "preferences-backup.host.switches") == Data("坏的".utf8) && center.damagedHostItems == ["host.switches"])
        let reset = Task { await center.resetHostPreference(center.hostItems[0]) }
        try await click("重置", in: "插件开关设置"); await reset.value
        #expect(center.damagedHostItems.isEmpty && defaults.data(forKey: "preferences-backup.host.switches") == nil)
        #expect(enabled(launch()) == ["demo.board"])
    }

    @Test func 恢复启动只剩宿主动作_可停用故障组件_之后按最新配置启动() async throws {
        let safe = launch(recovering: true), window = try present(safe); defer { window.close() }
        #expect(menuTitles(safe) == ["恢复模式", "正常启动", "设置…", "退出"] && safe.pluginCenter.isRecovering)
        #expect(safe.pluginCenter.row("demo.board")?.statusText == "恢复模式中暂停")
        await safe.pluginCenter.setComponent("demo.shoot", on: false)
        #expect(shoot.created == 0 && board.created == 0 && permissions.asked == 0)
        #expect(await safe.prepareToQuit() == nil)
        let normal = launch()
        #expect(menuTitles(normal).contains("钉住") && !menuTitles(normal).contains("拍一张"))
    }

    // MARK: 释放与清数据

    @Test func 释放失败可定位可重试_期间不能再开第二份() async throws {
        let app = launch(), center = app.pluginCenter
        center.path = ["demo.board"]
        try await run(app, "demo.pin"); board.keepsHold = true
        #expect(center.holdings.map(\.label) == ["图像 8 × 6"] && center.holdings[0].bytes == 192)
        await center.setComponent("demo.board", on: false)
        let row = try #require(center.row("demo.board"))
        #expect(row.statusText == "释放失败" && !row.canSwitch && row.issues == [.releaseFailed("仍占用：图像 8 × 6")] && center.holdings.count == 1)
        center.filter = .attention
        #expect(center.visiblePlugins.flatMap(\.components).map(\.id).contains("demo.board"))
        let open = Task { await center.setComponent("demo.board", on: true) }
        try await click("关闭", in: "上次还没有停干净"); await open.value
        #expect(board.created == 1 && enabled(app) == ["demo.shoot"])
        await center.retryRelease("demo.board"); #expect(center.row("demo.board")?.statusText == "释放失败")
        board.keepsHold = false
        await center.retryRelease("demo.board")
        #expect(center.row("demo.board")?.state == .off && center.holdings.isEmpty)
        await center.setComponent("demo.board", on: true); try await run(app, "demo.pin")
        #expect(board.created == 2)
    }

    @Test func 清数据_取消不动_没停干净不删_确认后只删自己的() async throws {
        let app = launch(), center = app.pluginCenter, exported = folder.appending(path: "另存.png")
        try Data(count: 3).write(to: exported)
        for id in ["demo.shoot", "demo.board"] as [ComponentID] { try Data(count: 10).write(to: app.data.directory(for: id).appending(path: "x")) }
        try app.vault.preferences("demo.shoot", version: 1).save(5)
        try await run(app, "demo.take")

        var erase = Task { await center.eraseData("demo.shoot") }
        #expect(await eventually { !sheets("记录").isEmpty && !sheets("缩略图").isEmpty })   // 先列明范围
        try await click("取消", in: "清除「取图」"); await erase.value
        #expect(await center.bytes(of: "demo.shoot") == 10)
        #expect(center.row("demo.shoot")?.state == .live)

        shoot.keepsHold = true
        erase = Task { await center.eraseData("demo.shoot") }
        try await click("清除", in: "清除「取图」")
        try await click("关闭", in: "没有清除「取图」的数据"); await erase.value
        #expect(await center.bytes(of: "demo.shoot") == 10)

        shoot.keepsHold = false; await center.retryRelease("demo.shoot")
        erase = Task { await center.eraseData("demo.shoot") }
        try await click("清除", in: "清除「取图」"); await erase.value
        #expect(await center.bytes(of: "demo.shoot") == 0)
        #expect(await center.bytes(of: "demo.board") == 10)
        #expect(try Data(contentsOf: exported).count == 3 && app.vault.hasSaved("demo.shoot"))   // 偏好要单独重置
    }

    @Test func 未保存时清数据选取消_数据与内容都在() async throws {
        let app = launch(), center = app.pluginCenter
        try Data(count: 10).write(to: app.data.directory(for: "demo.board").appending(path: "x"))
        try await run(app, "demo.pin"); board.unsaved = ["稿"]
        let erase = Task { await center.eraseData("demo.board") }
        try await click("清除", in: "清除「图板」")
        try await click("取消", in: "保存「稿」？"); await erase.value
        #expect(await center.bytes(of: "demo.board") == 10)
        #expect(board.unsaved == ["稿"] && center.row("demo.board")?.state == .live)
    }

    @Test func 重置偏好时没停干净_偏好不动() async throws {
        let app = launch(), center = app.pluginCenter
        try app.vault.preferences("demo.board", version: 1).save(7)
        try await run(app, "demo.pin"); board.keepsHold = true
        let reset = Task { await center.resetPreferences("demo.board") }
        try await click("重置", in: "重置「图板」的设置")
        try await click("关闭", in: "没有重置「图板」的偏好"); await reset.value
        #expect(app.vault.hasSaved("demo.board"))
    }

    @Test func 重置设置_询问期间用起来了也只问一次() async throws {
        let app = launch(), center = app.pluginCenter
        try app.vault.preferences("demo.board", version: 1).save(7)
        var isDone = false
        var reset = Task { await center.resetPreferences("demo.board"); isDone = true }
        #expect(await eventually { !sheets("重置「图板」的设置").isEmpty })
        try await run(app, "demo.pin")
        // 正文已经说了窗口会关闭，确认一次就停下、重置，不再弹一扇一样的。
        let first = try #require(sheets("重置「图板」的设置").first)
        try #require(findButton("重置", in: first)).performClick(nil)
        try #require(await eventually { isDone } && sheets("重置「图板」的设置").isEmpty)   // 不过就停在这里，后面会一直等那扇窗
        #expect(!app.vault.hasSaved("demo.board") && enabled(app).contains("demo.board") && board.hold?.isReleased == true)

        await center.setComponent("demo.board", on: false)
        try app.vault.preferences("demo.board", version: 1).save(7)
        reset = Task { await center.resetPreferences("demo.board") }
        try await click("重置", in: "重置「图板」的设置"); await reset.value
        #expect(!app.vault.hasSaved("demo.board") && board.created == 1)
    }

    /// 走真实装配的失败出口，接错外壳的方法会在这里露出来。
    @Test func 功能没开时点去开启_打开功能管理() async throws {
        let app = launch()
        await app.pluginCenter.setComponent("demo.board", on: false)
        #expect(throws: ActionError.disabled("demo.board")) { _ = try app.center.start(Invocation(action: "demo.pin", source: .menu)) }
        try await click("去开启", in: "「图板」未开启")
        #expect(await eventually { shell.calls == ["plugins"] })
    }

    // MARK: 装配

    @Test func 停用时取消在途动作_等它结束才收尾() async throws {
        let app = launch()
        var hasBegun = false, isCancelled = false
        board.work = { () throws(ActionError) in
            hasBegun = true
            try? await Task.sleep(for: .seconds(20))
            isCancelled = Task.isCancelled
            // 取消后还要收拾一会儿；另起任务，不受取消影响。
            await Task { try? await Task.sleep(for: .milliseconds(100)) }.value
            throw .cancelled
        }
        let task = try app.center.start(Invocation(action: "demo.pin", source: .menu))
        #expect(await eventually { hasBegun } && app.pluginCenter.row("demo.board")?.statusText == "正在执行「钉住」")
        await app.pluginCenter.setComponent("demo.board", on: false)
        #expect(isCancelled && board.events == ["动作结束", "收尾"], "\(isCancelled) \(board.events)")
        #expect(app.pluginCenter.row("demo.board")?.state == .off)
        if isCancelled { #expect(await task.value.failure == .cancelled) }
    }

    @Test func 组件升级时按清单里的版本迁移偏好() async throws {
        try PreferenceVault(defaults: defaults).preferences("demo.film", version: 1).save(3)
        let app = launch(), film = Part.of("demo.film")
        await app.pluginCenter.open(["demo.film"]); try await run(app, "demo.film")
        #expect(film.migratedFrom == 1 && film.loaded == 30)
    }

    @Test func 去系统设置授权后回到应用_不再提示需授权() async {
        let center = launch().pluginCenter
        #expect(center.row("demo.shoot")?.issues == [.permission(.screenCapture)] && !center.isGranted(.screenCapture))
        permissions.granted = [.screenCapture]
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #expect(await eventually { center.row("demo.shoot")?.issues == [] } && center.isGranted(.screenCapture))
    }

    @Test func 正在停用时再点开关不起作用_也不多弹窗() async throws {
        let app = launch(), center = app.pluginCenter
        try await run(app, "demo.pin"); board.unsaved = ["稿"]
        let stop = Task { await center.setComponent("demo.board", on: false) }
        #expect(await eventually { !sheets("保存「稿」？").isEmpty })
        var returned = 0
        Task { await center.setComponent("demo.board", on: false); returned += 1 }
        Task { await center.setPlugin("demo", on: false); returned += 1 }
        #expect(await eventually { returned == 2 } && center.row("demo.board")?.isBusy == true && sheets("没有停用").isEmpty)
        try await click("取消", in: "保存「稿」？"); await stop.value
        #expect(enabled(app) == ["demo.shoot", "demo.board"] && center.row("demo.board")?.isBusy == false)
    }

    // MARK: 状态与查找

    @Test func 最近错误记在所属组件上_停用后清除() async throws {
        let app = launch(), center = app.pluginCenter
        shoot.error = .failed(.capture, "自动测试没有取到")
        await #expect(throws: ActionError.self) { try await run(app, "demo.take") }
        try await click("关闭", in: "自动测试没有取到")
        #expect(center.row("demo.shoot")?.issues.contains(.failure("demo.take", "自动测试没有取到")) == true && center.lastFailure(of: "demo.shoot")?.action == "拍一张")
        center.clearFailure(of: "demo.shoot"); #expect(center.lastFailure(of: "demo.shoot") == nil)
        center.record("demo.take", .stale); center.record("host.quit", .stale); center.record("demo.pin", .disabled("demo.board"))
        #expect(center.lastFailure(of: "demo.shoot")?.error == .stale && center.lastFailure(of: "demo.board") == nil)
        #expect(center.row("demo.shoot")?.issues == [.permission(.screenCapture)])   // 目标变化之类不算故障
        await center.setComponent("demo.shoot", on: false); #expect(center.lastFailure(of: "demo.shoot") == nil)
    }

    @Test func 失败后重试成功_警告消失() async throws {
        let app = launch(), center = app.pluginCenter
        board.error = .failed(.file, "自动测试写不进去")
        await #expect(throws: ActionError.self) { try await run(app, "demo.pin") }
        try await click("关闭", in: "自动测试写不进去")
        center.filter = .attention
        #expect(center.row("demo.board")?.issues == [.failure("demo.pin", "自动测试写不进去")])
        board.error = nil
        center.record("demo.need", .failed(.capture, "另一个功能的失败"))
        try await run(app, "demo.pin"); try await run(app, "demo.take")
        #expect(center.row("demo.board")?.issues == [] && !center.visiblePlugins.flatMap(\.components).map(\.id).contains("demo.board"))
        // 同一组件里别的动作成功，不算它好了。
        #expect(center.row("demo.shoot")?.issues.contains(.failure("demo.need", "另一个功能的失败")) == true)
    }

    @Test func 筛选与查找() async throws {
        let app = launch(), center = app.pluginCenter
        func shown() -> [ComponentID] { center.visiblePlugins.flatMap(\.components).map(\.id) }
        #expect(shown() == ["demo.shoot", "demo.board", "demo.film", "demo.loop"])
        center.filter = .enabled; #expect(shown() == ["demo.shoot", "demo.board"])
        center.filter = .running; #expect(shown().isEmpty)
        try await run(app, "demo.pin"); #expect(shown() == ["demo.board"] && center.visiblePlugins[0].isSingle == false)
        center.filter = .attention; #expect(shown() == ["demo.shoot"])
        center.filter = .all
        for (query, expected) in [("快照", ["demo.shoot"]), ("tuban", ["demo.board"]), ("录制", ["demo.film", "demo.loop"]), ("录动图", ["demo.loop"]), ("没有", [])] as [(String, [ComponentID])] {
            center.query = query; #expect(shown() == expected, "\(query)")
        }
    }

    @Test func 选中的行看不见了就不再选中() async throws {
        let app = launch(), center = app.pluginCenter
        center.selection = .component("demo.shoot")
        center.query = "拍一张"; #expect(center.selection == .component("demo.shoot"))
        center.query = "图板"; #expect(center.selection == nil)
        center.query = ""; center.selection = .plugin("film")
        center.filter = .enabled; #expect(center.selection == nil)
        center.selection = .component("demo.board")
        await center.setComponent("demo.board", on: false); #expect(center.selection == nil)   // 停用后从「已启用」里消失
        center.selection = .plugin("demo")
        center.filter = .all; #expect(center.selection == .plugin("demo"))
    }

    @Test func 搭配与可用原因来自同一处判断() async throws {
        let app = launch(), center = app.pluginCenter, manifest = Shoot.manifest
        #expect(center.partners(of: manifest).map { "\($0.title) \($0.isRequired) \($0.isOn)" } == ["图板 false true"])
        await center.setComponent("demo.board", on: false)
        #expect(center.partners(of: manifest).first?.isOn == false && center.reason(for: manifest.actions[0]) == nil)
        #expect(center.reason(for: Board.manifest.actions[0]) == .disabled("demo.board"))
    }

    @Test func 关掉详情或窗口后不再读占用() async throws {
        let app = launch(), center = app.pluginCenter, window = try present(app); defer { window.close() }
        try await run(app, "demo.pin")
        #expect(center.holdings.isEmpty)                                  // 没开详情就不读
        center.path = ["demo.board"]; #expect(center.holdings.count == 1)
        center.path = []; #expect(center.holdings.isEmpty)
        center.path = ["demo.board"]
        window.close()
        #expect(await eventually { !center.isWatching } && center.holdings.isEmpty)
        app.runtime.changes.send(); #expect(center.holdings.isEmpty)
        settings?.present(); #expect(await eventually { center.isWatching && center.holdings.count == 1 })
    }

    // MARK: 键盘与名称

    /// SwiftUI 的节点只是 NSObject，表格的行又只认旧接口，两种都按选择器取。
    func read(_ element: NSObject, _ name: String, _ old: NSAccessibility.Attribute) -> Any? {
        if element.responds(to: Selector(name)) { return element.perform(Selector(name))?.takeUnretainedValue() }
        let legacy = NSSelectorFromString("accessibilityAttributeValue:")
        return element.responds(to: legacy) ? element.perform(legacy, with: old.rawValue)?.takeUnretainedValue() : nil
    }
    func names(_ element: NSObject) -> [String] {
        [read(element, "accessibilityLabel", .description), read(element, "accessibilityTitle", .title)].compactMap { $0 as? String }.filter { !$0.isEmpty }
    }
    func nodes(in element: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 40 else { return [] }
        return [element] + (read(element, "accessibilityChildren", .children) as? [NSObject] ?? []).flatMap { nodes(in: $0, depth: depth + 1) }
    }
    func find(_ name: String, in window: NSWindow) -> NSObject? { nodes(in: window).first { names($0).contains(name) } }

    @Test func 只用键盘能选中_开关_看详情_返回() async throws {
        let app = launch(), center = app.pluginCenter, window = try present(app); defer { window.close() }
        try #require(await eventually { window.isKeyWindow })
        /// 按一次就等到生效，不靠固定时长。
        func hit(_ code: UInt16, _ characters: String, until condition: () -> Bool) async {
            press(code, characters, in: window); #expect(await eventually(condition), "键 \(code)：\(String(describing: center.selection)) \(center.path) \(enabled(app))")
        }
        // 窗口拿到键盘时 AppKit 就把焦点放进搜索框，SwiftUI 约 25 毫秒后才知道。抢在这之前按 ⌘F，
        // 它的焦点状态有时会一直对不上，直到按 Tab 为止（已实测）。人按不了这么快，这里也没有可等的信号。
        try await Task.sleep(for: .milliseconds(300))
        press(3, "f", .command, in: window)
        try #require(await eventually { window.firstResponder is NSTextView })
        press(125, "\u{F701}", in: window)
        try #require(await eventually { !(window.firstResponder is NSTextView) })
        await hit(125, "\u{F701}") { center.selection == .plugin("demo") }
        await hit(49, " ") { self.enabled(app).isEmpty }
        await hit(49, " ") { self.enabled(app).count == 2 }
        await hit(125, "\u{F701}") { center.selection == .component("demo.shoot") }
        await hit(49, " ") { self.enabled(app) == ["demo.board"] }
        await hit(36, "\r") { center.path == ["demo.shoot"] && window.title == "取图" }   // 等详情真的显示出来
        await hit(53, "\u{1B}") { center.path.isEmpty && window.title == "插件中心" && window.firstResponder is NSTableView }   // 焦点回到列表
        await hit(125, "\u{F701}") { center.selection == .component("demo.board") }

        // 搜索把选中的那行藏起来以后，空格、回车都不能再动它。
        await hit(126, "\u{F700}") { center.selection == .component("demo.shoot") }
        press(3, "f", .command, in: window)
        try #require(await eventually { window.firstResponder is NSTextView })
        center.query = "图板"
        press(36, "\r", in: window)
        try #require(await eventually { !(window.firstResponder is NSTextView) })
        press(49, " ", in: window); press(36, "\r", in: window)
        await hit(125, "\u{F701}") { center.selection == .plugin("demo") }   // 前两个键都处理完了
        #expect(self.enabled(app) == ["demo.board"] && center.path.isEmpty)
        await hit(125, "\u{F701}") { center.selection == .component("demo.board") }
        await hit(49, " ") { self.enabled(app).isEmpty }
    }

    @Test func 详情开着时组件写入数据_动作结束就能清除() async throws {
        let app = launch(), window = try present(app); defer { window.close() }
        let folder = try app.data.directory(for: "demo.board")
        app.pluginCenter.path = ["demo.board"]
        func canErase() -> Bool? { find("清除数据…", in: window)?.value(forKey: "accessibilityEnabled") as? Bool }
        #expect(await eventually { canErase() == false })
        board.work = { try? Data(count: 1000).write(to: folder.appending(path: "x")) }
        try await run(app, "demo.pin")                                    // 第一次会创建实例，状态也跟着变
        #expect(await eventually { canErase() == true })
        try FileManager.default.removeItem(at: folder.appending(path: "x"))
        board.work = {}
        try await run(app, "demo.pin"); #expect(await eventually { canErase() == false })
        board.work = { try? Data(count: 1000).write(to: folder.appending(path: "x")) }
        try await run(app, "demo.pin"); #expect(await eventually { canErase() == true })
    }

    /// 不开窗口：何时重算由模型决定，与界面的触发时机无关。
    @Test func 占用由模型重算_动作结束与打开详情时读_进度与关掉后不读() async throws {
        let app = launch(), center = app.pluginCenter
        let file = try app.data.directory(for: "demo.board").appending(path: "x")
        func write(_ count: Int) throws { try Data(count: count).write(to: file) }
        /// 本该不读的时候，给可能误启动的计算留出时间。
        func settle() async throws { try await Task.sleep(for: .milliseconds(100)) }

        try write(10)
        #expect(center.dataBytes == nil)                                  // 详情没开不读
        center.path = ["demo.board"]
        #expect(center.dataBytes == nil)
        #expect(await eventually { center.dataBytes == 10 })

        for count in [20, 30, 40] {                                       // 接连结束，中间不给界面任何机会
            board.work = { try? Data(count: count).write(to: file) }
            try await run(app, "demo.pin")
        }
        #expect(await eventually { center.dataBytes == 40 })

        try write(50); app.center.changes.send(); try await settle()      // 只是进度之类的刷新
        #expect(center.dataBytes == 40)

        await center.setComponent("demo.board", on: false)                // 开关状态变了
        #expect(await eventually { center.dataBytes == 50 })

        center.path = ["demo.shoot"]                                      // 换一个组件，不能沿用上一个的数
        #expect(center.dataBytes == nil)
        #expect(await eventually { center.dataBytes == 0 })

        center.path = ["demo.board"]; center.path = []                    // 读到一半就关掉
        try await settle()
        #expect(center.dataBytes == nil)

        center.path = ["demo.board"]
        #expect(await eventually { center.dataBytes == 50 })
        center.stop()
        #expect(center.dataBytes == nil)
        try write(60); center.start()
        #expect(await eventually { center.dataBytes == 60 })
    }

    @Test func 开关_图标按钮与提示都有中文名称() async throws {
        let app = launch(), window = try present(app); defer { window.close() }
        var found: Set<String> = []
        #expect(await eventually { found = Set(nodes(in: window).flatMap(names)); return found.contains("启用整个「图像」插件") })
        #expect(found.isSuperset(of: ["启用整个「图像」插件", "启用「取图」", "「取图」的详情", "插件与组件", "筛选", "查找插件或命令"]), "\(found.sorted())")
    }
}
