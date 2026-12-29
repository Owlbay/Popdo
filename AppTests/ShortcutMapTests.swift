import ActivityLedger
import AppKit
import CommandHold
import Contracts
import ExternalRequests
import Hotkeys
@testable import KeyDirectory
@testable import Look
import MenuKeys
import PluginRuntime
@testable import Popdo
import Providers
@testable import ShortcutsMap
import SystemKeys
import Testing

/// 内存里的注册表，绝不碰系统。
@MainActor private final class Keys: HotkeyRegistrar {
    private var handlers: [KeyCombo: @MainActor (Bool) -> Void] = [:]
    var reserved: Set<KeyCombo> = [], occupied: Set<KeyCombo> = [], refused: Set<KeyCombo> = []
    private(set) var dropped: [KeyCombo] = []
    var combos: Set<KeyCombo> { Set(handlers.keys) }
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {
        if refused.contains(combo) { throw .system(-1) }
        if occupied.contains(combo) || handlers[combo] != nil { throw .occupied }
        handlers[combo] = handler
    }
    func unregister(_ combo: KeyCombo) { dropped.append(combo); handlers[combo] = nil }
    func press(_ combo: KeyCombo) { handlers[combo]?(true) }
    func release(_ combo: KeyCombo) { handlers[combo]?(false) }
}
@MainActor private final class Permissions: PermissionAccess {
    var granted: Set<Permission> = [], asked: Set<Permission> = []
    private(set) var requests: [String] = [], opened: [Permission] = []
    func isGranted(_ permission: Permission) -> Bool { granted.contains(permission) }
    func wasAsked(_ permission: Permission) -> Bool { asked.contains(permission) }
    func request(_ permission: Permission, reason: String) async -> Bool { requests.append(reason); return false }
    func openSettings(_ permission: Permission) { opened.append(permission) }
}
private struct NoSecrets: SecretStore {
    func read(_ id: String) async throws(ExternalError) -> Secret { throw .unauthorized }
    func write(_ secret: Secret, _ id: String) async -> Bool { false }
    func delete(_ id: String) async -> Bool { false }
    func ids() async -> [String]? { [] }
}
/// 读菜单的替身：一项都没有，也不该被调用。
private struct NoMenus: MenuKeySource {
    func read(app pid: pid_t, within budget: Duration) async -> MenuReading { Issue.record("读了菜单"); return .unreadable }
}
/// 自以为显示了的面板，从不上屏。
private final class PretendPanel: MapPanel {
    private var isShown = false
    override var isVisible: Bool { isShown }
    override func appear() { isShown = true }
    override func close() { isShown = false; super.close() }
}

/// 长按 ⌘ 的替身，绝不装真的监听。
@MainActor private final class FakeCommandHold: CommandHoldSource {
    private var bodies: [Int: @MainActor (CommandHold) -> Void] = [:], next = 0
    var count: Int { bodies.count }
    func watch(_ body: @escaping @MainActor (CommandHold) -> Void) -> Subscription {
        next += 1; bodies[next] = body
        return Subscription { [weak self, next] in self?.bodies[next] = nil }
    }
    func send(_ hold: CommandHold) { bodies.values.forEach { $0(hold) } }
}

/// 虚构的动作，一个动作一种状态。
@MainActor private final class Shots: Component {
    nonisolated static let manifest = ComponentManifest(id: "map.shots", title: "截图", enabledByDefault: true, actions: [
        ("a", "区域截图"), ("b", "窗口截图"), ("c", "全屏截图"), ("d", "贴图"), ("e", "取色"), ("f", "量尺寸"), ("g", "长截图"), ("h", "放大镜"), ("i", "倒计时"), ("j", "钉住"), ("k", "没有设置"),
    ].map { ActionDescriptor(id: ActionID(rawValue: "map.\($0.0)"), title: $0.1, aliases: ["别名\($0.0)"], symbol: "camera") } + [
        ActionDescriptor(id: "map.read", title: "截图翻译", requires: ["map.text"]), ActionDescriptor(id: "map.lost", title: "听写", requires: ["map.nobody"]),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}
@MainActor private final class Words: Component {
    nonisolated static let manifest = ComponentManifest(id: "map.words", title: "翻译", enabledByDefault: true, actions: [ActionDescriptor(id: "map.text", title: "文字翻译")], provides: ["map.text"])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 登记与接线。不显示任何窗口，不读这台电脑的系统快捷键和菜单：目录的读取口换成虚构的。
@MainActor @Suite(.serialized) final class 全部快捷键接入 {
    private let folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk(), keys = Keys(), permissions = Permissions()
    private let defaults: UserDefaults
    init() throws { defaults = try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// 不给登记就是正式的登记表。
    private func launch(_ saved: [ActionID: KeyCombo] = [:], demo: Bool = false) throws -> Composition {
        if !saved.isEmpty { try PreferenceVault(defaults: defaults).preferences("host.hotkeys", version: 1).save(saved.mapValues { HotkeyBinding($0) }) }
        var registrations = Composition.registrations, headers = Composition.pluginHeaders
        if demo {
            registrations = [.hostPermissions, .hostShortcuts, .hostSettings, .keyDirectory, .shortcutsMap, Registration(plugin: "demo", components: [Shots.self, Words.self])]
            headers.append(PluginManifest(id: "demo", title: "虚构", order: 100, components: []))
        }
        return Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: permissions, focus: desk.focus, registrar: keys, secrets: NoSecrets(),
                           registrations: registrations, plugins: Composition.plugins(from: headers, registrations))
    }
    /// 正式登记的那一份，只用不读系统的几步。
    private func directory(_ app: Composition) throws -> any KeyDirectoryService {
        try app.capabilities.context(for: app.ledger.host, manifest: ComponentManifest(id: "test", title: "", enabledByDefault: true, actions: [], optional: [Capability.keyDirectory.id])).service(.keyDirectory)
    }
    /// 接线就是正式登记的那一份，只把系统的一份换成虚构的。
    private func directory(_ app: Composition, system: SystemKeyList) -> KeyDirectoryCenter {
        let host = Registration.keyDirectoryHost(app)
        return KeyDirectoryCenter(own: host.own, recheck: host.recheck, system: { system }, menus: NoMenus(), open: { _ in })
    }
    private func shortcut(_ id: Int, _ title: String, _ combo: KeyCombo) -> SystemKeyList.Shortcut { .init(id: id, title: title, section: "调度中心", combo: combo, usesGlobe: false) }
    private func entry(_ id: ActionID, in snapshot: KeySnapshot) -> KeyEntry? { snapshot.entries.first { $0.source == .own(id) } }
    private func key(_ code: UInt16) -> KeyCombo { KeyCombo(code, [.control, .option, .command]) }

    // MARK: 入口

    private func tools(_ app: Composition) throws -> [String] {
        let menu = NSMenu(), content = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime)
        content.menuNeedsUpdate(menu)
        return try #require(menu.items.first { $0.title == "全部工具" }?.submenu).items.map { $0.isSeparatorItem ? "-" : $0.title }
    }
    private func found(_ query: String, _ app: Composition) -> SearchResult? { CommandSource(center: app.center, shortcut: app.shortcut).rows(query).first { $0.title == "全部快捷键" } }

    @Test func 菜单的查找一段与搜索里都有_没有默认的全局键() throws {
        let app = try launch(), action = try #require(app.center.catalog.action("shortcuts.map.show"))
        #expect(try tools(app).prefix { $0 != "-" }.contains("全部快捷键") && ActionCategory.of(action.id, in: app.center.catalog) == .find)
        for query in ["全部快捷键", "查快捷键", "键位", "冲突", "shortcut"] { #expect(found(query, app)?.icon == .symbol("command"), "\(query)") }
        #expect(app.hotkeys.isBindable(action) && app.hotkeys.suggested(for: action.id) == nil && app.hotkeys.bindings.isEmpty && keys.combos.isEmpty)
        #expect(app.runtime.liveInstance(of: "shortcuts.map") == nil && permissions.requests.isEmpty)   // 看清单不建实例，也不问权限
    }

    @Test func 功能关掉后菜单与搜索里没有_目录照常() async throws {
        let app = try launch(["host.search": key(38)]), before = try directory(app).ownSnapshot()
        try await app.runtime.disable(["shortcuts.map"])
        #expect(try !tools(app).contains("全部快捷键") && found("查快捷键", app) == nil)
        #expect(try directory(app).ownSnapshot() == before && before.entries.contains { $0.source == .own("host.search") })
    }

    // MARK: 自己的键

    /// 规格第 5 节第一张表，除了没有设置与正在录入，一行一个动作。
    @Test func 每种状态翻出来的原因与规格一字不差() async throws {
        let mission = KeyCombo(125, .control), spotlight = KeyCombo(49, .command), more = KeyCombo(40, .command), plain = KeyCombo(11), shared = key(1)
        keys.reserved = [spotlight, key(7)]; keys.occupied = [key(5)]; keys.refused = [key(10)]
        let app = try launch(["map.a": mission, "map.b": key(2), "map.c": key(3), "map.d": shared, "map.e": shared, "map.f": key(5), "map.g": more, "map.h": spotlight,
                              "map.i": key(7), "map.j": plain, "host.settings": key(10), "map.text": key(11), "map.read": key(12), "map.lost": key(13), "已经没有的": key(14)], demo: true)
        try await app.runtime.disable(["map.words"])
        // ⌘K 既是搜索的固定按键又在系统的一份里：先查固定按键。
        let directory = directory(app, system: SystemKeyList(shortcuts: [shortcut(1, "应用程序窗口", mission), shortcut(2, "聚焦搜索", spotlight), shortcut(3, "虚构的一项", more)], reserved: [key(2), key(7)]))
        let snapshot = await directory.addingSystem(to: directory.ownSnapshot())
        let table: [(id: ActionID, trouble: KeyEntry.Trouble?, reason: String?)] = [
            ("map.a", .usedBy("system:1"), "「应用程序窗口」在用"),
            ("map.b", .maybeSystem, "系统可能在用"),
            ("map.c", nil, nil),
            ("map.d", nil, nil),
            ("map.e", .usedBy("own:map.d"), "「贴图」在用"),                         // 保存的数据里两个动作同键，后注册的那个
            ("map.f", .occupied, "已被占用"),
            ("map.g", .fixedKey("fixed:host.search.actions"), "「搜索」的固定按键"),
            ("map.h", .usedBy("system:2"), "「聚焦搜索」在用"),
            ("map.i", .reservedBySystem, "系统快捷键在用"),
            ("map.j", .unusable, "组合键不可用"),
            ("host.settings", .refusedBySystem, "系统不接受"),
            ("map.text", .featureOff("map.words"), "翻译未开启"),
            ("map.read", .needs(["map.words"]), "需要翻译"),
            ("map.lost", .needs([]), "缺少它需要的功能"),
        ]
        for row in table {
            let entry = try #require(entry(row.id, in: snapshot), "\(row.id)")
            #expect(entry.trouble == row.trouble && snapshot.reason(for: entry) == row.reason, "\(row.id) \(String(describing: entry.trouble)) \(snapshot.reason(for: entry) ?? "")")
        }
        let own = snapshot.entries.filter { if case .own = $0.source { true } else { false } }
        #expect(own.count == table.count)                                                    // 没有设置的、动作已经不在的都不列
        #expect(own.filter(\.isConflict).map(\.title).sorted() == ["区域截图", "取色", "量尺寸", "长截图", "放大镜", "倒计时", "钉住", "设置…"].sorted())
        let shot = try #require(entry("map.c", in: snapshot))
        #expect(shot.title == "全屏截图" && shot.aliases == ["别名c"] && shot.symbol == "camera" && shot.keys == [Keystroke(key(3))])
        #expect(app.hotkeys.bindings.count == 15 && app.hotkeys.state(of: "map.a") == .active)   // 只看不改
    }

    @Test func 正在录入或临时撤下时照生效的列() throws {
        let app = try launch(["map.a": key(1)], demo: true), directory = try directory(app), before = directory.ownSnapshot()
        #expect(entry("map.a", in: before) != nil && entry("map.a", in: before)?.trouble == nil)
        app.hotkeys.isRecording = true
        #expect(keys.combos.isEmpty && directory.ownSnapshot() == before)
        app.hotkeys.isRecording = false
        let pause = app.hotkeys.pauseAll()
        #expect(keys.combos.isEmpty && directory.ownSnapshot() == before)
        pause.cancel()
    }

    @Test func 暂停某个功能的全局键_照常列出_没有原因_不计冲突() throws {
        keys.occupied = [key(2)]
        let app = try launch(["map.a": key(1), "map.b": key(2), "map.text": key(3)], demo: true), directory = try directory(app)
        app.hotkeys.setPaused(true, for: "map.shots")
        let snapshot = directory.ownSnapshot()
        for id in ["map.a", "map.b"] as [ActionID] {
            let entry = try #require(entry(id, in: snapshot))
            #expect(entry.trouble == .idle && snapshot.reason(for: entry) == nil && !entry.isConflict)
        }
        #expect(entry("map.text", in: snapshot)?.trouble == nil && entry("map.text", in: snapshot) != nil)
    }

    @Test func 第二步重新核对_放开的键恢复_生效的不注销() async throws {
        keys.occupied = [key(2)]
        let app = try launch(["map.a": key(1), "map.b": key(2)], demo: true), directory = directory(app, system: SystemKeyList())
        let first = directory.ownSnapshot()
        #expect(entry("map.b", in: first)?.trouble == .occupied)
        keys.occupied = []; keys.reserved = [key(1)]
        #expect(directory.refreshingOwn(in: first) == first && keys.combos == [key(1)])        // 只看自己的不核对
        let second = await directory.addingSystem(to: first)
        #expect(entry("map.b", in: second)?.trouble == nil && keys.combos == [key(1), key(2)] && keys.dropped.isEmpty)
    }

    @Test func 正式的动作按快捷键页的次序_设置窗口没开过也一样() throws {
        let ids = try launch().center.catalog.actions.filter { $0.scope == .global && $0.entries.contains(.hotkey) }.map(\.id)
        let app = try launch(Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, KeyCombo(UInt16($0), [.control, .option, .shift, .command])) }))
        let listed = try directory(app).ownSnapshot().entries.compactMap { if case .own(let id) = $0.source { id } else { nil } }
        #expect(!app.shortcuts.isWatching && app.shortcuts.categories.isEmpty && listed.count == ids.count)
        app.shortcuts.start(); defer { app.shortcuts.stop() }
        #expect(listed == app.shortcuts.categories.flatMap(\.rows).map(\.id))
    }

    /// 界面是哪种语言，两种都要找得到。
    @Test(arguments: ["capture area", "区域截图"]) func 面板里按两种语言都找得到自己的动作(_ query: String) async throws {
        let app = try launch(["capture.shot.region": key(1), "host.search": key(2)]), fake = directory(app, system: SystemKeyList())
        app.capabilities.register(.keyDirectory) { _ in fake }
        let map = try #require(try app.runtime.activate("shortcuts.map").0 as? MapComponent)
        map.makePanel = { PretendPanel(model: $0) }
        map.front = { nil }
        _ = try await app.center.start(Invocation(action: "shortcuts.map.show", source: .menu)).value.get()
        let model = try #require(map.panel?.model)
        #expect(await eventually { model.stage == .sheet })
        model.type(query)
        #expect(model.hits?.compactMap { model.row(id: $0)?.destination } == [.edit("capture.shot.region")])
        try await app.runtime.disable(["shortcuts.map"])
    }

    // MARK: 按一下与按住

    /// 菜单第一层与「正在运行」页各列了什么。
    private func listed(_ app: Composition) -> (menu: [String], running: [String]) {
        let menu = NSMenu()
        MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime).menuNeedsUpdate(menu)
        return (menu.items.map(\.title), ActivitySnapshot.rows(sessions: app.center.sessions, activities: app.center.activities, holdings: app.center.holdings, catalog: app.center.catalog) { "\($0)" }.map(\.title))
    }
    @Test func 以前绑的键仍是按一下_改成按住后按下出现松开收起() async throws {
        let show: ActionID = "shortcuts.map.show", app = try launch([show: key(1)]), fake = directory(app, system: SystemKeyList())
        app.capabilities.register(.keyDirectory) { _ in fake }
        let map = try #require(try app.runtime.activate("shortcuts.map").0 as? MapComponent), before = listed(app)
        map.makePanel = { PretendPanel(model: $0) }
        map.front = { nil }
        app.shortcuts.start(); defer { app.shortcuts.stop() }
        #expect(app.hotkeys.bindings[show]?.hold == false && app.hotkeys.state(of: show) == .active && !app.hotkeys.startsHeld(show) && app.shortcuts.row(show)?.canChooseHold == true)

        keys.press(key(1)); keys.release(key(1))
        #expect(await eventually { map.panel?.model.stage == .sheet && app.center.sessions.isEmpty })
        #expect(map.panel?.model.isHeld == false && map.panel?.isVisible == true && listed(app) == before && found("全部快捷键", app) != nil)   // 开着时菜单、搜索、「正在运行」都没有多出东西
        keys.press(key(1)); keys.release(key(1))
        #expect(await eventually { map.panel == nil && app.center.sessions.isEmpty })

        app.shortcuts.setHold(show, true)
        #expect(app.hotkeys.bindings[show]?.hold == true && keys.combos == [key(1)])
        keys.press(key(1))
        #expect(await eventually { map.panel?.model.stage == .sheet })
        let panel = try #require(map.panel)
        #expect(panel.model.isHeld && panel.isVisible && !panel.canBecomeKey && app.center.sessions.map(\.action.id) == [show])
        keys.release(key(1))
        #expect(map.panel == nil && !panel.isVisible)
        #expect(await eventually { app.center.sessions.isEmpty })
        #expect(listed(app) == before)
        try await app.runtime.disable(["shortcuts.map"])
        #expect(app.ledger.entries().isEmpty)
    }

    // MARK: 固定按键

    /// 行数随各功能登记的变，不写死；写死的是规格里的几行与「没列出的不给」。
    @Test func 固定按键与快捷键页同一份_只有列出的() throws {
        let app = try launch(), snapshot = try directory(app).ownSnapshot(), fixed = snapshot.entries.filter(\.isFixed)
        let lines = fixed.map { "\($0.detail) \($0.title) \($0.keys.map(\.displayText).joined())" }
        #expect(lines == app.shortcuts.fixed.flatMap { group in group.rows.map { "\(group.title) \($0.title) \($0.combos.map(\.displayText).joined())" } })
        #expect(Set(lines).isSuperset(of: ["搜索 选择 ↑↓", "搜索 执行 ⏎", "搜索 更多动作 ⌘K", "搜索 返回 Esc", "贴图 关闭 ⌘W", "贴图 复制 ⌘C", "截图选区 移动 1 像素 ↑↓←→", "编辑 撤销 ⌘Z"]))
        #expect(Set(fixed.map { "\($0.detail) \($0.title)" }).count == fixed.count)             // 同一界面里同名的并成一行
        let actions = app.center.catalog.actions.filter { $0.scope != .global }
        #expect(fixed.flatMap(\.keys).count == actions.count(where: \.isListed) && actions.contains { !$0.isListed })
    }

    @Test func 面板自己的重试键_录不成全局键_点名是哪个界面() throws {
        let app = try launch(), model = app.shortcuts
        model.start(); defer { model.stop() }
        model.begin("host.search"); model.recorder.press(MapComponent.retryKey); model.recorder.release()
        #expect(model.recorder.failure?.reason == "「全部快捷键」的固定按键" && app.hotkeys.bindings.isEmpty)
    }

    // MARK: 设置页与权限

    @Test func 功能页有一块权限_哪种授权都不算需要处理() async throws {
        let app = try launch(), center = app.pluginCenter
        #expect(center.sections(of: "shortcuts").count { if case .page(order: 0) = $0.slot { true } else { false } } == 1)
        let context = try #require(app.settingsContext("shortcuts.map")); defer { context.close() }
        #expect(!context.permissions.isGranted(.accessibility) && !context.permissions.wasAsked(.accessibility))
        center.start(); defer { center.stop() }
        let data = PermissionsDataModel(center: center, commands: app.center, permissions: permissions)
        for asked in [[], [.accessibility]] as [Set<Permission>] {
            permissions.asked = asked
            center.permissionsChanged(); data.readPermissions()
            let page = try #require(center.entries(shortcuts: app.shortcuts) {}.first { $0.id == "shortcuts" })
            #expect(page.title == "查快捷键" && page.symbol == "command" && !page.isDimmed && !page.needsAttention)
            let row = try #require(data.permissionRows.first { $0.id == .accessibility })
            #expect(row.access == (asked.isEmpty ? .whenUsed : .denied) && row.purpose.contains("列出当前应用的快捷键") && !data.needsAttention)
        }
        // 问过没给时，那一行的「去允许」只打开系统设置。
        context.reveal.reveal(.permission(.accessibility))
        #expect(permissions.opened == [.accessibility] && permissions.requests.isEmpty)
    }

    // MARK: 长按 ⌘

    /// 装配好，监听换成假的，再照启动完成时那样恢复一次。整个 `app.launch()` 还会接系统服务，这里只要这一样。
    private func resume(_ hold: FakeCommandHold) throws -> Composition {
        let app = try launch()
        app.capabilities.register(.commandHold) { _ in hold }
        app.resumer.start()
        return app
    }
    private func running(_ app: Composition) -> [ActivityRow] {
        let model = RunningModel(center: app.center, runtime: app.runtime, ledger: app.ledger, features: app.pluginCenter)
        model.read()
        return model.rows.filter { $0.owner == "shortcuts.map" }
    }
    @Test func 长按的开关默认关_启动后没有实例也没有监听() async throws {
        let hold = FakeCommandHold(), app = try resume(hold)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(app.runtime.catalog.component("shortcuts.map")?.resume == "shortcuts.map.sync" && app.runtime.isOn("shortcuts.map"))
        #expect(app.runtime.liveInstance(of: "shortcuts.map") == nil && hold.count == 0 && running(app).isEmpty && permissions.requests.isEmpty)
        // 只给对齐用的那个动作，菜单与搜索里都没有，也绑不了键。
        #expect(try tools(app).count { $0 == "全部快捷键" } == 1 && !tools(app).contains("查快捷键"))
        #expect(app.shortcuts.row("shortcuts.map.sync") == nil && CommandSource(center: app.center, shortcut: app.shortcut).rows("查快捷键").map(\.title) == ["全部快捷键"])
    }
    @Test func 在功能页打开后有实例_正在运行里有一行_关掉就撤掉_重新开启功能接着听() async throws {
        let hold = FakeCommandHold(), app = try resume(hold), fake = directory(app, system: SystemKeyList())
        app.capabilities.register(.keyDirectory) { _ in fake }
        permissions.granted = [.accessibility]
        #expect(app.pluginCenter.sections(of: "shortcuts").count { if case .afterActions = $0.slot { true } else { false } } == 1)
        let context = try #require(app.settingsContext("shortcuts.map")); defer { context.close() }
        let model = HoldModel(context)
        #expect(!model.isOn)
        model.set(true)
        #expect(await eventually { hold.count == 1 && app.center.sessions.isEmpty })
        let map = try #require(app.runtime.liveInstance(of: "shortcuts.map") as? MapComponent), rows = running(app)
        #expect(rows.map(\.title) == ["查快捷键"] && rows.first?.detail == "长按 ⌘ 显示" && rows.first?.group == .standing && rows.first?.buttons.map(\.button) == [.closeComponent("shortcuts.map")])
        map.makePanel = { PretendPanel(model: $0) }
        map.front = { nil }
        hold.send(.began)
        #expect(map.panel?.model.isHeld == true && app.center.sessions.isEmpty)
        hold.send(.ended)
        #expect(map.panel == nil)
        model.set(false)
        #expect(await eventually { hold.count == 0 && app.center.sessions.isEmpty })
        #expect(running(app).isEmpty && permissions.requests.isEmpty)

        model.set(true)
        #expect(await eventually { hold.count == 1 })
        try await app.runtime.disable(["shortcuts.map"])
        #expect(hold.count == 0 && app.runtime.liveInstance(of: "shortcuts.map") == nil && app.ledger.entries().isEmpty)
        try app.runtime.enable(["shortcuts.map"])                                              // 开关还开着，开启功能就接着听
        #expect(await eventually { hold.count == 1 })
        try await app.runtime.disable(["shortcuts.map"])
    }

    // MARK: 从面板去别处

    @Test func 选中的行按下去_落在设置里对应的那一处() async throws {
        keys.occupied = [key(1)]
        let app = try launch(["map.a": key(1), "map.text": key(3)], demo: true), fake = directory(app, system: SystemKeyList())
        app.capabilities.register(.keyDirectory) { _ in fake }
        try await app.runtime.disable(["map.words"])
        let map = try #require(try app.runtime.activate("shortcuts.map").0 as? MapComponent)
        map.makePanel = { PretendPanel(model: $0) }
        map.front = { FrontApp(pid: 4242, name: "画板", icon: nil) }
        func open() async throws -> MapModel {
            _ = try await app.center.start(Invocation(action: "shortcuts.map.show", source: .menu)).value.get()
            let model = try #require(map.panel?.model)
            #expect(await eventually { model.stage == .sheet })
            return model
        }
        func go(_ title: String, _ model: MapModel) throws { model.select(try #require(rows(model).first { $0.name == title }, "\(title)").id); model.go() }
        func rows(_ model: MapModel) -> [MapRow] { ((model.list?.front ?? []) + (model.list?.rest ?? [])).flatMap(\.rows) }

        try go("区域截图", await open())
        #expect(shell.calls == ["settings:hotkeys"] && app.shortcuts.selection == "map.a" && app.shortcuts.recording == nil && map.panel == nil)
        try go("文字翻译", await open())
        #expect(shell.calls.last == "settings:demo" && app.pluginCenter.landing?.component == "map.words")
        // 没有权限：左边是说明，点了「去允许」才走宿主的说明与请求，不读菜单。
        let model = try await open()
        #expect(model.list?.notice == .needsPermission(app: "画板") && permissions.requests.isEmpty)
        model.allow()
        #expect(await eventually { self.permissions.requests == ["列出当前应用的快捷键"] } && permissions.opened.isEmpty)
        try await app.runtime.disable(["shortcuts.map"])
        #expect(app.ledger.entries().isEmpty)
    }
}
