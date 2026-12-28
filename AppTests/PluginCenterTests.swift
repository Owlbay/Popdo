import AppKit
import CapabilityAccess
import CommandRouting
import Contracts
import Foundation
import PluginRuntime
@testable import Popdo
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

@MainActor @Suite(.serialized, .ownsScreen) final class 功能管理 {
    let folder = temporaryFolder(), defaults = UserDefaults.fresh, desk = FakeDesk(), permissions = NoPermissions(), shell = RecordingShell()
    private let shoot: Part, board: Part
    private var settings: PopdoSettingsWindow?
    init() { Part.parts = [:]; shoot = Part.of("demo.shoot"); board = Part.of("demo.board") }
    isolated deinit { try? FileManager.default.removeItem(at: folder) }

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
        CommandSource(center: app.center, shortcut: { _ in nil }).rows("").map(\.title)
    }
    func present(_ app: Composition, _ page: String = "demo") throws -> NSWindow {
        let settings = app.makeSettings(autosaveName: "")
        self.settings = settings
        settings.present(page)
        // 窗口拿不到键盘时 SwiftUI 不建无障碍树；像旁白那样声明一声就会建，读文字因此不用抢前台。
        NSApp.accessibilitySetValue(true, forAttribute: .enhanced)
        return try #require(settings.window)
    }
    func close(_ window: NSWindow) { window.close(); NSApp.accessibilitySetValue(false, forAttribute: .enhanced) }
    /// 总开关关着时，再打开会开启谁。
    func reopening(_ app: Composition) -> Set<ComponentID> { app.center.catalog.plugin("demo").map(app.runtime.switches.selection) ?? [] }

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
        #expect(reopening(app) == ["demo.board"] && !center.plugins[0].isOn && enabled(app).isEmpty)
        let next = launch()
        await next.pluginCenter.setPlugin("demo", on: true)
        #expect(enabled(next) == ["demo.board"])
        await next.pluginCenter.setComponent("demo.board", on: false)      // 逐个关掉最后一个，下次按首次处理
        #expect(reopening(next) == ["demo.shoot", "demo.board"] && !menuTitles(next).contains("钉住") && !searchTitles(next).contains("钉住"))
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

    @Test func 查看各页不创建实例_不请求授权() async throws {
        let app = launch(), window = try present(app); defer { close(window) }
        for page in ["demo", "film", "features", "permissions", "hotkeys"] {
            settings?.present(page)
            #expect(await eventually { window.title == self.settings?.model.current?.title }, "\(page)")
            window.contentView?.layoutSubtreeIfNeeded()
            for _ in 0..<5 { app.runtime.changes.send() }
        }
        #expect(shoot.created == 0 && board.created == 0 && permissions.asked == 0)
        #expect(app.pluginCenter.row("demo.shoot")?.issues == [.permission(.screenCapture)] && app.pluginCenter.row("demo.shoot")?.state == .idle && app.pluginCenter.row("demo.board")?.issues == [])
    }

    // MARK: 落点

    @Test func 启动时_要处理的事落到总页_第一次用打开首次设置_平时不开窗() throws {
        func landing(_ app: Composition) -> String? {
            let settings = app.makeSettings(autosaveName: "")
            defer { settings.window?.close(); app.firstRun.window?.close() }
            app.openAtLaunch(settings)
            #expect(settings.window == nil || app.firstRun.window == nil)
            return app.firstRun.window == nil ? settings.model.current.flatMap { settings.window == nil ? nil : $0.id } : "first"
        }
        #expect(landing(launch(recovering: true)) == "features" && !defaults.bool(forKey: "host.welcomed"))   // 恢复启动不算欢迎过
        #expect(landing(launch()) == "first" && landing(launch()) == nil)
        let repeated = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: permissions, focus: desk.focus,
                                   plugins: Composition.plugins + [PluginManifest(id: "capture", title: "另一个截图", symbol: "star", components: [])])
        #expect(landing(repeated) == "features")
        defaults.set(Data("坏的".utf8), forKey: "preferences.host.hotkeys"); #expect(landing(launch()) == nil)
        defaults.set(Data("坏的".utf8), forKey: "preferences.host.switches"); #expect(landing(launch()) == "features")
    }

    @Test func 平时不列总页_从管理功能打开时临时出现_关窗后消失() async throws {
        let app = launch(), window = try present(app); defer { close(window) }
        let model = try #require(settings).model, usual = ["hotkeys", "permissions", "about", "demo", "film"]
        #expect(model.entries.map(\.id) == usual)
        settings?.present("features")
        #expect(model.entries.map(\.id) == ["features"] + usual && model.selection == .page("features"))
        model.select(.page("demo")); #expect(model.entries.map(\.id) == ["features"] + usual)
        window.close()
        settings?.present(); #expect(model.entries.map(\.id) == usual && model.current?.id == "demo")
    }

    // MARK: 未保存

    @Test func 关闭时取消_逐项处理与单项询问都保持原状() async throws {
        let app = launch(), window = try present(app); defer { close(window) }
        try await run(app, "demo.take"); try await run(app, "demo.pin")
        shoot.unsaved = ["稿一"]; board.unsaved = ["稿二", "稿三"]
        func check(_ count: Int) {
            #expect(enabled(app) == ["demo.shoot", "demo.board"] && shoot.unsaved.count == 1 && board.unsaved.count == count && board.saved.isEmpty)
        }
        for steps in [["取消"], ["放弃「稿二」", "取消"], ["全部放弃", "取消"]] {
            let stop = Task { await app.pluginCenter.setPlugin("demo", on: false) }
            try #require(await eventually { UnsavedProbe.window != nil })
            #expect(UnsavedProbe.window?.title == "关闭图像前，处理 3 项未保存内容" && UnsavedProbe.window?.sheetParent === window)
            for button in steps { try await UnsavedProbe.press(button) }
            await stop.value
            check(2)
        }
        board.unsaved = ["稿二"]                                           // 只有一项时单独问
        let stop = Task { await app.pluginCenter.setComponent("demo.board", on: false) }
        try await click("取消", in: "保存「稿二」？")
        await stop.value
        check(1)
        #expect(app.pluginCenter.row("demo.shoot")?.state == .live && shoot.created == 1 && menuTitles(app).contains("拍一张"))
    }

    @Test func 保存失败_说明原因且都还在_重试后关闭() async throws {
        let app = launch(), window = try present(app); defer { close(window) }
        try await run(app, "demo.take"); try await run(app, "demo.pin")
        shoot.unsaved = ["稿一"]; board.saveError = .failed(.diskFull, "磁盘空间不足"); board.unsaved = ["稿二"]
        let stop = Task { await app.pluginCenter.setPlugin("demo", on: false) }
        try await UnsavedProbe.press("全部保存…")
        #expect(await eventually { UnsavedProbe.labels().contains("磁盘已满，没有保存") && UnsavedProbe.labels().contains("已保存") })
        #expect(enabled(app) == ["demo.shoot", "demo.board"] && shoot.saved == ["稿一"] && board.unsaved == ["稿二"] && UnsavedProbe.isEnabled("关闭图像") == false)
        board.saveError = nil
        try await UnsavedProbe.press("换个位置…「稿二」")
        try await UnsavedProbe.press("关闭图像")
        await stop.value
        #expect(enabled(app).isEmpty && shoot.saved == ["稿一"] && board.saved == ["稿二"] && app.pluginCenter.row("demo.board")?.isBusy == false)
    }

    @Test func 清数据_重置设置时有几项没保存_也写明关的是哪个() async throws {
        let app = launch(), center = app.pluginCenter, window = try present(app); defer { close(window) }
        try await run(app, "demo.pin"); board.unsaved = ["稿二", "稿三"]
        for (confirm, title) in [("清除", "清除「图板」的数据？"), ("重置", "重置「图板」的设置？")] {
            let task = Task { if confirm == "清除" { await center.eraseData("demo.board") } else { await center.resetPreferences("demo.board") } }
            try await click(confirm, in: title)
            try #require(await eventually { UnsavedProbe.window != nil })
            #expect(UnsavedProbe.window?.title == "关闭图板前，处理 2 项未保存内容")
            try await UnsavedProbe.press("取消"); await task.value
            #expect(board.unsaved.count == 2 && center.row("demo.board")?.state == .live)
        }
    }

    /// 三个按键各对应一个按钮：回车保存，Esc 取消，⌘⌫ 不保存。连按回车或 Esc 都丢不掉内容。
    @Test func 单项询问的按键与答案() async throws {
        let version = ContentSource().current
        let item = UnsavedItem(id: version, title: "稿") {}
        let catalog = launch().center.catalog
        func ask() -> Task<[ContentVersion: UnsavedDecision]?, Never> {
            Task { await PluginCenterDialogs.askUnsaved([("demo.board", item)], in: catalog, ask: { await Prompt.show($0, focus: FocusKeeper()) }) { _, _ in Issue.record("只有一项，不该逐项处理"); return nil } }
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
            (PluginCenterDialogs.reset(manifest.id, "取图"), "设置回到默认，它的窗口会关闭。快捷键不变。", .alertSecondButtonReturn),
            (PluginCenterDialogs.failure("没有退出", "自动测试原因"), "自动测试原因", .alertFirstButtonReturn),
        ] {
            let reply = Task { await Prompt.show(alert, focus: FocusKeeper()) }
            try await answer(text, 53, "\u{1B}")
            #expect(await reply.value == expected, "\(text)")
        }
    }

    @Test func 明确放弃后关闭_不保存() async throws {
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

    @Test func 退出时有几项_先问一句_不保存就全部丢弃() async throws {
        let app = launch(), settings = try present(app); defer { close(settings) }
        try await run(app, "demo.take"); try await run(app, "demo.pin")
        shoot.unsaved = ["稿一"]; board.unsaved = ["稿二", "稿三"]
        var quit = Task { await app.prepareToQuit() }
        #expect(await eventually { !sheets("2 项图板").isEmpty })
        let window = try #require(sheets("退出前保存？").first), buttons = ["不保存", "取消", "逐项保存…"].compactMap { findButton($0, in: window) }
        #expect(sheets("1 项取图").first === window && sheets("没有保存。").first === window)
        // 回车键由系统配给默认按钮，窗口拿不到键盘时读不到按键，只能认按钮。
        #expect(buttons.prefix(2).map(\.keyEquivalent) == ["\u{8}", "\u{1B}"] && window.defaultButtonCell === buttons.last?.cell && buttons.map(\.hasDestructiveAction) == [true, false, false])
        try await click("取消", in: "退出前保存？")
        #expect(await quit.value == .cancelled)

        quit = Task { await app.prepareToQuit() }
        try await click("逐项保存…", in: "退出前保存？")
        try #require(await eventually { UnsavedProbe.window != nil })
        #expect(UnsavedProbe.window?.title == "退出前，处理 3 项未保存内容")
        try await UnsavedProbe.press("保存…「稿一」")
        try await UnsavedProbe.press("取消")
        #expect(await quit.value == .cancelled && shoot.saved == ["稿一"] && board.unsaved.count == 2 && board.saved.isEmpty)

        quit = Task { await app.prepareToQuit() }
        try await click("不保存", in: "退出前保存？")
        #expect(await quit.value == nil && board.saved.isEmpty && board.unsaved.isEmpty)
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
        try await click("重置", in: "功能开关设置"); await reset.value
        #expect(center.damagedHostItems.isEmpty && defaults.data(forKey: "preferences-backup.host.switches") == nil)
        #expect(enabled(launch()) == ["demo.board"])
    }

    @Test func 恢复启动只剩宿主动作_可关掉故障组件_之后按最新配置启动() async throws {
        let safe = launch(recovering: true), window = try present(safe, "features"); defer { close(window) }
        #expect(menuTitles(safe) == ["恢复模式", "正常启动", "设置…", "退出"] && safe.pluginCenter.isRecovering)
        #expect(await eventually { self.find("恢复模式，功能都没有运行", in: window) != nil } && safe.pluginCenter.row("demo.board")?.state == .idle)
        await safe.pluginCenter.setComponent("demo.shoot", on: false)
        #expect(shoot.created == 0 && board.created == 0 && permissions.asked == 0)
        #expect(await safe.prepareToQuit() == nil)
        let normal = launch()
        #expect(menuTitles(normal).contains("钉住") && !menuTitles(normal).contains("拍一张"))
    }

    // MARK: 释放与清数据

    @Test func 释放失败可定位可重试_期间不能再开第二份() async throws {
        let app = launch(), center = app.pluginCenter
        try await run(app, "demo.pin"); board.keepsHold = true
        #expect(app.ledger.entries(of: "demo.board").map(\.label) == ["图像 8 × 6"])
        await center.setComponent("demo.board", on: false)
        let row = try #require(center.row("demo.board"))
        #expect(row.state == .releaseFailed("仍占用：图像 8 × 6") && !row.canSwitch && row.issues == [.releaseFailed("仍占用：图像 8 × 6")] && center.needsAttention(row))
        let open = Task { await center.setComponent("demo.board", on: true) }
        try await click("关闭", in: "「图板」还没有停干净，先点「重试」。"); await open.value
        #expect(board.created == 1 && enabled(app) == ["demo.shoot"])
        await center.retryRelease("demo.board"); #expect(center.row("demo.board")?.state == .releaseFailed("仍占用：图像 8 × 6"))
        board.keepsHold = false
        await center.retryRelease("demo.board")
        #expect(center.row("demo.board")?.state == .off && app.ledger.entries(of: "demo.board").isEmpty)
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
        #expect(await app.data.bytes(of: "demo.shoot") == 10)
        #expect(center.row("demo.shoot")?.state == .live)

        shoot.keepsHold = true
        erase = Task { await center.eraseData("demo.shoot") }
        try await click("清除", in: "清除「取图」")
        try await click("关闭", in: "没有清除「取图」的数据"); await erase.value
        #expect(await app.data.bytes(of: "demo.shoot") == 10)

        shoot.keepsHold = false; await center.retryRelease("demo.shoot")
        erase = Task { await center.eraseData("demo.shoot") }
        try await click("清除", in: "清除「取图」"); await erase.value
        #expect(await app.data.bytes(of: "demo.shoot") == 0)
        #expect(await app.data.bytes(of: "demo.board") == 10)
        #expect(try Data(contentsOf: exported).count == 3 && app.vault.hasSaved("demo.shoot"))   // 设置要单独重置
    }

    @Test func 未保存时清数据选取消_数据与内容都在() async throws {
        let app = launch(), center = app.pluginCenter
        try Data(count: 10).write(to: app.data.directory(for: "demo.board").appending(path: "x"))
        try await run(app, "demo.pin"); board.unsaved = ["稿"]
        let erase = Task { await center.eraseData("demo.board") }
        try await click("清除", in: "清除「图板」")
        try await click("取消", in: "保存「稿」？"); await erase.value
        #expect(await app.data.bytes(of: "demo.board") == 10)
        #expect(board.unsaved == ["稿"] && center.row("demo.board")?.state == .live)
    }

    @Test func 重置设置时没停干净_设置不动() async throws {
        let app = launch(), center = app.pluginCenter
        try app.vault.preferences("demo.board", version: 1).save(7)
        try await run(app, "demo.pin"); board.keepsHold = true
        let reset = Task { await center.resetPreferences("demo.board") }
        try await click("重置", in: "重置「图板」的设置")
        try await click("关闭", in: "没有重置「图板」的设置"); await reset.value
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

    @Test func 关闭时取消在途动作_等它结束才收尾() async throws {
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
        #expect(await eventually { hasBegun } && app.pluginCenter.row("demo.board")?.task == "钉住")
        await app.pluginCenter.setComponent("demo.board", on: false)
        #expect(isCancelled && board.events == ["动作结束", "收尾"], "\(isCancelled) \(board.events)")
        #expect(app.pluginCenter.row("demo.board")?.state == .off)
        if isCancelled { #expect(await task.value.failure == .cancelled) }
    }

    @Test func 组件升级时按清单里的版本迁移设置() async throws {
        try PreferenceVault(defaults: defaults).preferences("demo.film", version: 1).save(3)
        let app = launch(), film = Part.of("demo.film")
        await app.pluginCenter.open(["demo.film"]); try await run(app, "demo.film")
        #expect(film.migratedFrom == 1 && film.loaded == 30)
    }

    @Test func 去系统设置授权后回到应用_不再提示需授权() async {
        let center = launch().pluginCenter
        #expect(center.row("demo.shoot")?.issues == [.permission(.screenCapture)])
        permissions.granted = [.screenCapture]
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #expect(await eventually { center.row("demo.shoot")?.issues == [] })
    }

    @Test func 正在关闭时再点开关不起作用_也不多弹窗() async throws {
        let app = launch(), center = app.pluginCenter
        try await run(app, "demo.pin"); board.unsaved = ["稿"]
        let stop = Task { await center.setComponent("demo.board", on: false) }
        #expect(await eventually { !sheets("保存「稿」？").isEmpty })
        var returned = 0
        Task { await center.setComponent("demo.board", on: false); returned += 1 }
        Task { await center.setPlugin("demo", on: false); returned += 1 }
        #expect(await eventually { returned == 2 } && center.row("demo.board")?.isBusy == true && sheets("没有关闭").isEmpty)
        try await click("取消", in: "保存「稿」？"); await stop.value
        #expect(enabled(app) == ["demo.shoot", "demo.board"] && center.row("demo.board")?.isBusy == false)
    }

    // MARK: 状态与查找

    @Test func 最近错误记在所属组件上_关闭后清除() async throws {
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
        #expect(center.row("demo.board").map(center.needsAttention) == true && center.row("demo.board")?.issues == [.failure("demo.pin", "自动测试写不进去")])
        board.error = nil
        center.record("demo.need", .failed(.capture, "另一个功能的失败"))
        try await run(app, "demo.pin"); try await run(app, "demo.take")
        #expect(center.row("demo.board")?.issues == [] && center.row("demo.board").map(center.needsAttention) == false)
        // 同一组件里别的动作成功，不算它好了。
        #expect(center.row("demo.shoot")?.issues.contains(.failure("demo.need", "另一个功能的失败")) == true)
    }

    @Test func 筛选与查找() async throws {
        let app = launch(), window = try present(app); defer { close(window) }
        let model = try #require(settings).model
        func shown() -> [String] { model.rows.map(\.title) }
        #expect(shown() == ["快捷键", "权限与数据", "关于", "图像", "录制"])
        model.filter = .enabled; #expect(shown() == ["图像"])
        model.filter = .running; #expect(shown().isEmpty)
        var during: [String] = []
        board.work = { during = shown() }
        try await run(app, "demo.pin"); #expect(during == ["图像"] && shown().isEmpty)   // 有任务才算运行中，只是载入了不算
        model.filter = .attention; #expect(shown().isEmpty)               // 没问过的权限不算
        app.pluginCenter.record("demo.pin", .failed(.file, "自动测试")); #expect(shown() == ["图像"])
        model.clear()
        for (query, expected) in [("快照", ["图像", "取图", "拍一张"]), ("tuban", ["图像", "图板"]), ("录制", ["录制"]), ("录动图", ["录制", "录动图"]), ("没有", [])] as [(String, [String])] {
            model.query = query; #expect(shown() == expected, "\(query)")
        }
    }

    @Test func 选中的行看不见了就不再选中() async throws {
        let app = launch(), window = try present(app); defer { close(window) }
        let model = try #require(settings).model
        model.query = "拍一张"; model.select(.hit(page: "demo", mark: AnyHashable(ActionID("demo.take"))))
        #expect(model.selection == .hit(page: "demo", mark: AnyHashable(ActionID("demo.take"))))
        model.query = "图板"; #expect(model.selection == .page("demo"))      // 命中的动作不在了，退回它的页
        model.query = ""; model.select(.page("film"))
        model.filter = .enabled; #expect(model.selection == nil && model.current?.id == "film")   // 右边仍是它，侧栏不标别的行
        model.select(.page("demo")); #expect(model.selection == .page("demo"))
        await app.pluginCenter.setPlugin("demo", on: false); #expect(model.selection == nil)   // 关掉后从「已开启」里消失
        model.filter = .all; #expect(model.selection == .page("demo"))
    }

    @Test func 搭配与可用原因来自同一处判断() async throws {
        let app = launch(), center = app.pluginCenter, manifest = Shoot.manifest
        app.shortcuts.start(); defer { app.shortcuts.stop() }
        #expect(center.partners(of: manifest).map { "\($0.title) \($0.isRequired) \($0.isOn)" } == ["图板 false true"])
        await center.setComponent("demo.board", on: false)
        #expect(center.partners(of: manifest).first?.isOn == false && app.center.availability(of: "demo.take", kind: nil, from: .menu) == nil)
        #expect(app.center.availability(of: "demo.pin", kind: nil, from: .menu) == .disabled("demo.board"))
        #expect(app.shortcuts.row("demo.pin")?.status == .paused("图板未开启", enable: "demo.board") && app.shortcuts.row("demo.take")?.status == .unbound)
    }

    @Test func 换页时一直跟随变化_关掉窗口后不再读() async throws {
        let app = launch(), center = app.pluginCenter, window = try present(app); defer { close(window) }
        settings?.present("permissions")
        try await run(app, "demo.pin"); #expect(center.isWatching && center.row("demo.board")?.state == .live)
        window.close()
        #expect(!center.isWatching)
        try await app.runtime.disable(["demo.board"]); app.runtime.changes.send()
        #expect(center.row("demo.board")?.state == .live)                 // 关着时不更新
        settings?.present(); #expect(center.isWatching && center.row("demo.board")?.state == .off)
    }

    // MARK: 键盘与名称

    /// SwiftUI 的节点只是 NSObject，表格的行又只认旧接口，两种都按选择器取。
    func read(_ element: NSObject, _ name: String, _ old: NSAccessibility.Attribute) -> Any? {
        if element.responds(to: Selector(name)) { return element.perform(Selector(name))?.takeUnretainedValue() }
        let legacy = NSSelectorFromString("accessibilityAttributeValue:")
        return element.responds(to: legacy) ? element.perform(legacy, with: old.rawValue)?.takeUnretainedValue() : nil
    }
    /// 查找框的名字读到的是占位文字，说明文字读到的是值。SwiftUI 菜单按钮的名字在标题里，是带格式的字符串。
    func names(_ element: NSObject) -> [String] {
        [read(element, "accessibilityLabel", .description), read(element, "accessibilityTitle", .title), read(element, "accessibilityPlaceholderValue", .placeholderValue),
         read(element, "accessibilityValue", .value)].compactMap { ($0 as? NSAttributedString)?.string ?? $0 as? String }.filter { !$0.isEmpty }
    }
    func nodes(in element: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 40 else { return [] }
        return [element] + (read(element, "accessibilityChildren", .children) as? [NSObject] ?? []).flatMap { nodes(in: $0, depth: depth + 1) }
    }
    func find(_ name: String, in window: NSWindow) -> NSObject? { nodes(in: window).first { names($0).contains(name) } }

    /// A19：全部关掉以后，只用键盘打开设置、找到功能并恢复它。
    @Test func 只用键盘能换页_查找_开关_返回侧栏() async throws {
        let app = launch()
        await app.pluginCenter.setPlugin("demo", on: false)
        let window = try present(app, "hotkeys"), model = try #require(settings).model; defer { close(window) }
        try #require(await eventually { window.isKeyWindow && (window.firstResponder as? NSTableView).map { $0.selectedRow >= 0 } == true })
        func hit(_ code: UInt16, _ characters: String, until condition: () -> Bool) async {
            press(code, characters, in: window); #expect(await eventually(condition), "键 \(code)：\(String(describing: model.selection)) \(enabled(app)) \(String(describing: window.firstResponder))")
        }
        await hit(125, "\u{F701}") { model.selection == .page("permissions") }
        await hit(125, "\u{F701}") { model.selection == .page("about") }
        await hit(125, "\u{F701}") { model.selection == .page("demo") && window.title == "图像" }   // 跳过分隔线
        try await Task.sleep(for: .milliseconds(100))                       // 上一页刚换掉，它的 ⌘F 要等这一轮更新完才撤
        press(3, "f", .command, in: window)
        try #require(await eventually { window.firstResponder is NSTextView })
        window.firstResponder?.tryToPerform(#selector(NSText.insertText(_:)), with: "tuban")
        #expect(await eventually { model.rows.map(\.title) == ["图像", "图板"] })
        await hit(125, "\u{F701}") { window.firstResponder is NSTableView }
        await hit(125, "\u{F701}") { model.mark == AnyHashable(ComponentID("demo.board")) }
        // Tab 进内容区：先是页头的开关，再是各行。
        func tab(until condition: () -> Bool) async -> Bool {
            for _ in 0..<8 { press(48, "\t", in: window); try? await Task.sleep(for: .milliseconds(60)); if condition() { return true } }
            return false
        }
        #expect(await tab { window.firstResponder is HeaderSwitch.Switch })
        await hit(49, " ") { self.enabled(app) == ["demo.shoot", "demo.board"] }
        await hit(49, " ") { self.enabled(app).isEmpty }
        press(48, "\t", in: window); try await Task.sleep(for: .milliseconds(100))
        press(125, "\u{F701}", in: window); try await Task.sleep(for: .milliseconds(60))
        await hit(49, " ") { self.enabled(app) == ["demo.shoot"] }        // 第一行：只开这一个
        #expect(await tab { window.firstResponder is NSTableView })
    }

    /// 应用忙不过来时，两下空格会赶在页面刷新之前先后送到，也要一开一关。
    @Test func 连按两下空格_页头_组件行与总页都算两下() async throws {
        let app = launch(), window = try present(app); defer { close(window) }
        try #require(await eventually { window.isKeyWindow && window.firstResponder is NSTableView })
        let all: Set<ComponentID> = ["demo.shoot", "demo.board"]
        var seen = [enabled(app)]
        let watching = app.runtime.changes.observe { if self.enabled(app) != seen.last { seen.append(self.enabled(app)) } }; defer { watching.cancel() }
        func twice(_ place: String, _ expected: Set<ComponentID>) async {
            seen = [enabled(app)]
            press(49, " ", in: window); press(49, " ", in: window)
            #expect(await eventually { seen == [all, expected, all] }, "\(place)：\(seen)")
        }
        func tab(until condition: () -> Bool) async -> Bool {
            for _ in 0..<8 { press(48, "\t", in: window); try? await Task.sleep(for: .milliseconds(60)); if condition() { return true } }
            return false
        }
        #expect(await tab { window.firstResponder is HeaderSwitch.Switch })
        await twice("页头", [])
        press(48, "\t", in: window); try await Task.sleep(for: .milliseconds(100))
        press(125, "\u{F701}", in: window); try await Task.sleep(for: .milliseconds(60))
        await twice("组件行", ["demo.board"])
        settings?.present("features")
        #expect(await tab { !(window.firstResponder is NSTableView) && !(window.firstResponder is NSButton) && !(window.firstResponder is NSTextView) })
        press(125, "\u{F701}", in: window); try await Task.sleep(for: .milliseconds(60))
        await twice("总页", [])
    }

    @Test func 开关_图标按钮与提示都有中文名称() async throws {
        let app = launch()
        for id in ["demo.shoot", "demo.board"] as [ComponentID] { try Data(count: 10).write(to: app.data.directory(for: id).appending(path: "x")) }   // 没有数据就没有占用空间这一组
        let window = try present(app); defer { close(window) }
        for (page, expected) in [("demo", ["开启图像", "开启取图", "开启图板", "更多", "「拍一张」的快捷键", "查找", "筛选", "设置分类"]),
                                 ("features", ["开启图像", "开启录制"]), ("hotkeys", ["动作或按键", "快捷键", "更多"]), ("permissions", ["清除「取图」…", "清除「图板」…"])] {
            settings?.present(page)
            var found: Set<String> = []
            #expect(await eventually { found = Set(self.nodes(in: window).flatMap(self.names)); return found.isSuperset(of: expected) }, "\(page)：\(found.sorted())")
        }
    }
}
extension NSAccessibility.Attribute { fileprivate static let enhanced = Self(rawValue: "AXEnhancedUserInterface") }
