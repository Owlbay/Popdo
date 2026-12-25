import AppKit
import CapabilityAccess
import Contracts
import ExternalRequests
import Hotkeys
import KeyDirectory
@testable import MacToolkit
import PluginRuntime
import Providers
import SwiftUI
import SystemKeys
import Testing

/// 内存里的注册表，绝不碰系统。
@MainActor private final class Keys: HotkeyRegistrar {
    private var handlers: [KeyCombo: @MainActor (Bool) -> Void] = [:]
    var reserved: Set<KeyCombo> = [], occupied: Set<KeyCombo> = [], refused: Set<KeyCombo> = []
    private(set) var attempts = 0
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {
        attempts += 1
        if refused.contains(combo) { throw .system(-1) }
        if occupied.contains(combo) || handlers[combo] != nil { throw .occupied }
        handlers[combo] = handler
    }
    func unregister(_ combo: KeyCombo) { handlers[combo] = nil }
}
/// 正式登记的那几例用，绝不碰钥匙串。
private struct NoSecrets: SecretStore {
    func read(_ id: String) async throws(ExternalError) -> Secret { throw .noSecret }
    func write(_ secret: Secret, _ id: String) async -> Bool { false }
    func delete(_ id: String) async -> Bool { false }
    func ids() async -> [String]? { [] }
}
/// 虚构的系统那一份。`isHeld` 时读不完，用来看读到之前写什么。
@MainActor private final class Machine {
    var list = SystemKeyList(), isHeld = false
    private(set) var reads = 0
    func read() async -> SystemKeyList {
        reads += 1
        while isHeld { try? await Task.sleep(for: .milliseconds(1)) }
        return list
    }
}

@MainActor private final class Shots: Component {
    nonisolated static let manifest = ComponentManifest(id: "say.shots", title: "截图", enabledByDefault: true, actions: [
        ("region", "区域截图"), ("window", "窗口截图"), ("full", "全屏截图"), ("pin", "贴图"), ("color", "取色"), ("long", "长截图"), ("timer", "倒计时"), ("scroll", "滚动截图"),
    ].map { ActionDescriptor(id: ActionID(rawValue: "say.\($0.0)"), title: $0.1, symbol: "camera") } + [ActionDescriptor(id: "say.read", title: "截图翻译", requires: ["say.text"])])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}
@MainActor private final class Words: Component {
    nonisolated static let manifest = ComponentManifest(id: "say.words", title: "翻译", enabledByDefault: false, actions: [ActionDescriptor(id: "say.word", title: "文字翻译")], provides: ["say.text"])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}
/// 顶替「查快捷键」，只记下谁叫的它：真的那个会显示面板。
@MainActor private final class Opened: Component {
    nonisolated static let manifest = ComponentManifest(id: "shortcuts.map", title: "查快捷键", enabledByDefault: true, actions: [ActionDescriptor(id: "shortcuts.map.show", title: "全部快捷键", symbol: "command")])
    static var sources: [EntryID] = []
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { Self.sources.append(call.source); return .empty }
    func shutdown() async throws(ActionError) {}
}

/// 规格第 5 节第一张表在快捷键页上的样子。不显示窗口，也不读这台电脑的系统快捷键。
@MainActor @Suite(.serialized) final class 快捷键页的说法 {
    private let folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk(), keys = Keys(), machine = Machine()
    private let defaults: UserDefaults
    init() throws { defaults = try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)); Opened.sources = [] }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch(_ saved: [ActionID: KeyCombo] = [:], recovering: Bool = false) throws -> Composition {
        if !saved.isEmpty { try PreferenceVault(defaults: defaults).preferences("host.hotkeys", version: 1).save(saved.mapValues { HotkeyBinding($0) }) }
        let registrations = [Registration(plugin: "demo", components: [Shots.self, Words.self]), Registration(plugin: "shortcuts", components: [Opened.self])]
        let plugins = Composition.plugins(from: [PluginManifest(id: "demo", title: "虚构", components: []), PluginManifest(id: "shortcuts", title: "查快捷键", components: [])], registrations)
        let app = Composition(shell: shell, recovering: recovering, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus, registrar: keys,
                              registrations: registrations, plugins: plugins)
        app.useSystemKeys { [machine] in await machine.read() }
        app.shortcuts.start()
        return app
    }
    private func key(_ code: UInt16) -> KeyCombo { KeyCombo(code, [.control, .option, .command]) }
    private func system(_ id: Int, _ title: String, _ combo: KeyCombo, globe: Bool = false) -> SystemKeyList.Shortcut { .init(id: id, title: title, section: "调度中心", combo: combo, usesGlobe: globe) }
    private func check(_ model: ShortcutModel) async {
        let before = machine.reads
        model.check()
        #expect(await eventually { self.machine.reads == before + 1 })
        await settle()
    }
    /// 读完之后的几步都在主线程上，让它们走完。
    private func settle() async { for _ in 0..<20 { await Task.yield() }; try? await Task.sleep(for: .milliseconds(20)) }

    @Test func 每种情形写的话_一个都不退步() async throws {
        let mission = KeyCombo(125, .control), fixed = KeyCombo(40, .command), hidden = KeyCombo(13, .command)
        keys.reserved = [mission, key(6)]; keys.occupied = [key(1)]; keys.refused = [key(7)]
        let app = try launch(["say.region": key(2), "say.window": key(2), "say.full": key(1), "say.pin": fixed, "say.color": mission, "say.long": key(6), "say.timer": key(7),
                              "say.scroll": hidden, "say.word": key(8), "say.read": key(9)]), model = app.shortcuts
        machine.list = SystemKeyList(shortcuts: [system(1, "应用程序窗口", mission), system(2, "虚构的一项", fixed)], reserved: [key(6)])
        machine.isHeld = true
        model.check()
        #expect(await eventually { self.machine.reads == 1 })
        func expect(_ color: String) {
            let table: [(ActionID, ShortcutRow.Status)] = [
                ("say.region", .active),
                ("say.full", .conflicted("已被占用")),                                                    // 查不出是谁
                ("say.window", .conflicted("「区域截图」在用")),                                           // 自己的另一个动作
                ("say.pin", .conflicted("「搜索」的固定按键")),                                             // 系统也有一项是这个键：先查固定按键
                ("say.scroll", .conflicted("「设置与编辑窗口」的固定按键")),                                   // 没列出的固定按键也点名界面
                ("say.color", .conflicted(color)),
                ("say.long", .conflicted("系统快捷键在用")),                                              // 系统那一项没有名称
                ("say.timer", .conflicted("系统不接受")),
                ("say.word", .paused("翻译未开启", enable: "say.words")),
                ("say.read", .paused("需要翻译", enable: "say.words")),
            ]
            for (id, status) in table { #expect(model.row(id)?.status == status, "\(id) \(String(describing: model.row(id)?.status))") }
        }
        expect("系统快捷键在用")                                                                           // 读到之前先用现在的词
        machine.isHeld = false
        #expect(await eventually { model.row("say.color")?.status == .conflicted("「应用程序窗口」在用") })
        expect("「应用程序窗口」在用")
        #expect(app.hotkeys.bindings.count == 10 && machine.reads == 1)
    }

    /// 几个界面都有的键点名哪一个，要用正式的清单才看得出来：窗口里的几个没列出，要认列出的贴图和编辑。
    @Test func 撞上几个界面都有的固定按键_与面板点名同一个界面() async throws {
        let expected: [(ActionID, KeyCombo, String)] = [
            ("host.search", KeyCombo(8, .command), "「贴图」的固定按键"), ("host.settings", KeyCombo(13, .command), "「贴图」的固定按键"),
            ("host.plugins", KeyCombo(6, .command), "「编辑」的固定按键"), ("capture.shot.region", KeyCombo(6, [.shift, .command]), "「编辑」的固定按键"),
        ]
        try PreferenceVault(defaults: defaults).preferences("host.hotkeys", version: 1).save(Dictionary(uniqueKeysWithValues: expected.map { ($0.0, HotkeyBinding($0.1)) }))
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus, registrar: keys, secrets: NoSecrets()), model = app.shortcuts
        let directory = app.useSystemKeys { [machine] in await machine.read() }
        model.start(); defer { model.stop() }
        func compare(_ snapshot: KeySnapshot) throws {
            for (id, _, text) in expected {
                let entry = try #require(snapshot.entries.first { $0.source == .own(id) }, "\(id)")
                #expect(model.row(id)?.status == .conflicted(text) && snapshot.reason(for: entry) == text, "\(id) \(String(describing: model.row(id)?.status))")
            }
        }
        try compare(directory.ownSnapshot())
        await check(model)
        try compare(await directory.addingSystem(to: directory.ownSnapshot()))
    }

    /// 列出与没列出的都比，不挑键：以后哪个功能多登记一个，这里自己就会查到。
    @Test func 正式清单里每一个固定按键_面板_快捷键页与录入时点名同一个界面() async throws {
        func launch() -> Composition { Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus, registrar: keys, secrets: NoSecrets()) }
        let first = launch(), catalog = first.center.catalog, fixed = catalog.actions.filter { $0.scope != .global && $0.suggestedKey != nil }
        let ids = catalog.actions.filter { $0.scope == .global && $0.entries.contains(.hotkey) && $0.triggers.contains(.press) && first.center.availability(of: $0.id, kind: nil, from: .hotkey) == nil }.map(\.id)
        let combos = Array(Set(fixed.compactMap(\.suggestedKey))).sorted { $0.displayText < $1.displayText }
        #expect(Set(combos).isSuperset(of: [0, 3, 7, 9, 12, 15].map { KeyCombo($0, .command) }))                // ⌘A ⌘F ⌘X ⌘V ⌘Q ⌘R，都没列出
        // 一半在系统的一份里有名称，另一半是没有名称的保留键：都要先查固定按键。
        machine.list = SystemKeyList(shortcuts: combos.enumerated().filter { $0.offset.isMultiple(of: 2) }.map { system($0.offset, "虚构的\($0.offset)", $0.element) },
                                     reserved: Set(combos.enumerated().filter { !$0.offset.isMultiple(of: 2) }.map(\.element)))
        keys.reserved = Set(combos)
        var checked = 0
        for start in stride(from: 0, to: combos.count, by: ids.count) {                                     // 能改绑的动作不够多，分几批保存
            let saved = Dictionary(uniqueKeysWithValues: zip(ids, combos[start..<min(start + ids.count, combos.count)]))
            try PreferenceVault(defaults: defaults).preferences("host.hotkeys", version: 1).save(saved.mapValues { HotkeyBinding($0) })
            let app = launch(), model = app.shortcuts, directory = app.useSystemKeys { [machine] in await machine.read() }
            model.start(); defer { model.stop() }
            func compare(_ snapshot: KeySnapshot, _ step: String) throws {
                for (id, combo) in saved {
                    let users = fixed.filter { $0.suggestedKey == combo }, listed = users.filter(\.isListed)
                    // 列出的里面有就只能是它们之一，名字以「固定按键」页的为准。
                    let places = listed.isEmpty ? users.map { let owner = catalog.owner(of: $0.id).flatMap(catalog.component); return owner?.scopeTitles[$0.scope] ?? ShortcutModel.title(of: $0.scope) ?? owner?.title }
                        : listed.map { action in model.fixed.first { $0.id == action.scope }?.title }
                    let entry = try #require(snapshot.entries.first { $0.source == .own(id) }), reason = try #require(snapshot.reason(for: entry))
                    #expect(places.contains { $0.map { !$0.isEmpty && reason == "「\($0)」的固定按键" } ?? false }, "\(step) \(combo.displayText) \(reason)")
                    #expect(model.row(id)?.status == .conflicted(reason), "\(step) \(combo.displayText) \(reason)")
                }
            }
            try compare(directory.ownSnapshot(), "读到之前")
            await check(model)
            try compare(await directory.addingSystem(to: directory.ownSnapshot()), "读到之后")
            for (id, combo) in saved where combo.isAllowedGlobally {                                        // 不带修饰键的录不进来，写的是另一句
                model.begin(id); model.recorder.press(combo); model.recorder.release()
                #expect(model.recorder.failure.map { model.row(id)?.status == .conflicted($0.reason) } == true, "录入 \(combo.displayText) \(model.recorder.failure?.reason ?? "")")
                model.recorder.cancel()
                checked += 1
            }
        }
        #expect(checked == combos.count(where: \.isAllowedGlobally) && checked > 20)
    }

    @Test func 注册着但系统先收到的_改绑失败时不说还能用() async throws {
        keys.occupied = [key(5)]
        let app = try launch(["say.region": key(1), "say.window": key(2)]), model = app.shortcuts
        machine.list = SystemKeyList(shortcuts: [system(1, "虚构的一项", key(1))])
        await check(model)
        func fail(_ id: ActionID) -> String? { model.begin(id); model.recorder.press(key(5)); model.recorder.release(); defer { model.recorder.cancel() }; return model.notice?.text }
        #expect(fail("say.region")?.hasSuffix("原来的 \(key(1).spokenText) 也没有生效") == true && model.row("say.region")?.status == .conflicted("「虚构的一项」在用"))
        #expect(app.hotkeys.state(of: "say.region") == .active)
        #expect(fail("say.window")?.hasSuffix("仍使用原来的 \(key(2).spokenText)") == true)              // 系统没占的照旧
    }

    @Test func 注册着但系统先收到的也写出来_系统可能在用不写() async throws {
        let app = try launch(["say.region": key(1), "say.window": key(2), "say.full": key(3)]), model = app.shortcuts
        machine.list = SystemKeyList(shortcuts: [system(1, "虚构的一项", key(1)), system(2, "带地球仪键的", key(3), globe: true)], reserved: [key(2)])
        #expect(["say.region", "say.window", "say.full"].allSatisfy { model.row($0)?.status == .active })
        await check(model)
        #expect(model.row("say.region")?.status == .conflicted("「虚构的一项」在用") && app.hotkeys.state(of: "say.region") == .active)
        #expect(model.row("say.window")?.status == .active && model.row("say.full")?.status == .active)
        // 之后绑定再变，用读到的那一份重判，不再读系统。
        model.clear("say.region")
        #expect(model.row("say.region")?.status == .unbound && !model.hasConflict)
        try app.hotkeys.bind("say.pin", to: HotkeyBinding(key(1)))
        #expect(model.row("say.pin")?.status == .conflicted("「虚构的一项」在用") && machine.reads == 1)
    }

    @Test func 在系统设置里关掉那一项后重试_不再说它在用() async throws {
        keys.reserved = [key(1)]; machine.list = SystemKeyList(shortcuts: [system(1, "虚构的一项", key(1))])
        let app = try launch(["say.region": key(1)]), model = app.shortcuts
        await check(model)
        #expect(model.row("say.region")?.status == .conflicted("「虚构的一项」在用"))
        keys.reserved = []; machine.list = SystemKeyList()
        model.retry("say.region")
        #expect(await eventually { model.row("say.region")?.status == .active } && app.hotkeys.state(of: "say.region") == .active)
        await settle(); #expect(machine.reads == 2)
    }

    @Test func 功能的键整体暂停时仍写已暂停() async throws {
        keys.occupied = [key(1)]
        let app = try launch(["say.region": key(1)]), model = app.shortcuts
        app.hotkeys.setPaused(true, for: "say.shots")
        await check(model)
        #expect(model.row("say.region")?.status == .paused("已暂停", enable: nil) && !model.hasConflict)
    }

    @Test func 每次出现只核对一次_页面不在时不核对_关窗后读到的不要() async throws {
        keys.occupied = [key(1)]
        let app = try launch(["say.region": key(1)]), model = app.shortcuts, start = keys.attempts
        app.center.changes.send(); app.hotkeys.changes.send(); model.query = "截图"; model.query = ""
        await settle()
        #expect(machine.reads == 0 && keys.attempts == start)
        for time in 1...2 { await check(model); #expect(keys.attempts == start + time && machine.reads == time) }
        keys.occupied = []; await check(model)
        #expect(model.row("say.region")?.status == .active)                                              // 对方放开了就恢复

        machine.list = SystemKeyList(shortcuts: [system(1, "虚构的一项", key(1))]); machine.isHeld = true
        model.check(); #expect(await eventually { self.machine.reads == 4 })
        model.stop(); machine.isHeld = false
        await settle(); #expect(model.row("say.region")?.status == .active)
        model.start(); defer { model.stop() }
        #expect(model.row("say.region")?.status == .active)                                              // 上一次开窗读到的不留
    }

    // MARK: 「更多」菜单

    @Test func 更多菜单里有全部快捷键_触发的就是那个动作_功能关掉后没有() async throws {
        let app = try launch(), model = app.shortcuts
        #expect(model.canOpenMap)
        model.begin("say.region")
        model.openMap()
        #expect(await eventually { Opened.sources == [.menu] } && model.recording == nil)                 // 与在菜单栏里点它相同
        try await app.runtime.disable(["shortcuts.map"])
        #expect(!model.canOpenMap)
        try app.runtime.enable(["shortcuts.map"])
        #expect(model.canOpenMap)
        model.stop()
        let safe = try launch(recovering: true); #expect(!safe.shortcuts.canOpenMap)
    }

    /// 编号对不上的话，那一项会悄悄消失。
    @Test func 正式的登记里有这个动作() throws {
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus, registrar: keys, secrets: NoSecrets())
        app.shortcuts.start(); defer { app.shortcuts.stop() }
        #expect(app.shortcuts.canOpenMap && app.shortcuts.directory != nil && app.center.catalog.action("shortcuts.map.show")?.title == "全部快捷键")
        #expect(app.runtime.liveInstance(of: "shortcuts.map") == nil)
    }

    // MARK: 侧栏

    @Test func 有冲突时侧栏要处理_消失后不要_功能没开启不算() async throws {
        keys.occupied = [key(1)]
        let app = try launch(["say.region": key(1), "say.word": key(2), "say.read": key(3), "say.window": key(4)]), model = app.shortcuts, settings = app.makeSettings(autosaveName: "").model
        func isMarked() throws -> Bool { try #require(settings.entries.first { $0.id == "hotkeys" }).needsAttention }
        #expect(try isMarked())
        // 侧栏在 body 里读这一处，变化时由系统通知它重画。
        var redraws = 0
        withObservationTracking { _ = settings.entries.map(\.needsAttention) } onChange: { MainActor.assumeIsolated { redraws += 1 } }
        keys.occupied = []; model.retry("say.region")
        #expect(try !isMarked() && redraws == 1 && model.row("say.word")?.status == .paused("翻译未开启", enable: "say.words") && model.row("say.read")?.status == .paused("需要翻译", enable: "say.words"))
        // 系统可能在用不算，有名称的那一项在用才算。
        machine.list = SystemKeyList(reserved: [key(4)]); await check(model); #expect(try !isMarked())
        machine.list = SystemKeyList(shortcuts: [system(1, "虚构的一项", key(4))]); await check(model); #expect(try isMarked())
        model.clear("say.window"); #expect(try !isMarked())
    }

    /// 图标只在运行时有变化时重算，看的是恢复模式、读不出来的设置与没停干净的组件。真的图标在「快捷键设置」里看，它要占菜单栏。
    @Test func 冲突不惊动菜单栏图标() async throws {
        keys.occupied = [key(1)]
        let app = try launch(["say.region": key(1), "say.window": key(4)]), model = app.shortcuts
        var changes = 0
        let token = app.runtime.changes.observe { changes += 1 }; defer { token.cancel() }
        machine.list = SystemKeyList(shortcuts: [system(1, "虚构的一项", key(4))])
        await check(model); #expect(model.hasConflict)
        keys.occupied = []; model.retry("say.region"); model.clear("say.window"); #expect(!model.hasConflict)
        #expect(changes == 0 && app.vault.damaged.isEmpty && !app.vault.hasBackup("host.hotkeys") && !app.pluginCenter.showsOverview)
    }

    // MARK: 查找

    @Test func 地球仪键的写法查不到自己的键() throws {
        let app = try launch(["say.region": key(3)]), model = app.shortcuts
        func found(_ query: String) -> [ActionID] { model.query = query; return model.visibleGroups.flatMap(\.rows).map(\.id) }
        #expect(found("ctrl opt cmd f") == ["say.region"] && found("⌃⌘F") == ["say.region"])
        for query in ["fn f", "globe f", "地球仪 f", "🌐F"] { #expect(found(query).isEmpty && model.visibleFixed.isEmpty, "\(query)") }
    }
}
