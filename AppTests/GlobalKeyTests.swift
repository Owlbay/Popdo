import AppKit
import CommandRouting
import Contracts
import Hotkeys
@testable import MacToolkit
import PluginRuntime
import StillCapture
import SwiftUI
import Testing

/// 内存里的注册表，绝不碰系统。
@MainActor private final class MemoryKeys: HotkeyRegistrar {
    private var handlers: [KeyCombo: @MainActor (Bool) -> Void] = [:]
    private(set) var attempts = 0
    var reserved: Set<KeyCombo> = [], occupied: Set<KeyCombo> = []
    var combos: Set<KeyCombo> { Set(handlers.keys) }
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {
        attempts += 1
        if occupied.contains(combo) || handlers[combo] != nil { throw .occupied }
        handlers[combo] = handler
    }
    func unregister(_ combo: KeyCombo) { handlers[combo] = nil }
}

/// 像窗口布局：好几个有建议键的动作，自己的界面有名字。
@MainActor private final class Tiles: Component {
    nonisolated static let names = ["左半屏", "右半屏", "上半屏", "下半屏", "居中", "最大化", "左上角", "右上角"]
    nonisolated static let codes: [UInt16] = [123, 124, 126, 125, 8, 36, 18, 19]
    nonisolated static let manifest = ComponentManifest(id: "keys.tiles", title: "窗口布局", enabledByDefault: true, actions: zip(names, codes).enumerated().map { index, item in
        ActionDescriptor(id: ActionID(rawValue: "tiles.\(index)"), title: item.0, symbol: "rectangle.lefthalf.inset.filled", usesTarget: true, suggestedKey: KeyCombo(item.1, [.control, .option]))
    } + [ActionDescriptor(id: "tiles.zoom", title: "放大"), .fixedKey("tiles.close", "关闭", in: "tiles.panel", KeyCombo(2, [.option, .command])), .fixedKey("tiles.pin", "移动", in: .pin, KeyCombo(3, [.option, .command]))],
        optional: [Capability.shortcuts.id], scopeTitles: ["tiles.panel": "布局面板", .pin: "钉住的面板"])
    static var service: (any Shortcuts)?
    init(context: ComponentContext) throws(ActionError) { Self.service = try context.service(.shortcuts) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}
/// 像听写：默认按住。
@MainActor private final class Voice: Component {
    nonisolated static let manifest = ComponentManifest(id: "keys.voice", title: "听写", enabledByDefault: true, actions: [
        ActionDescriptor(id: "voice.start", title: "听写", symbol: "mic", triggers: [.press, .hold], controls: [.finish], prefersHold: true),
        .fixedKey("voice.stop", "停止", in: "voice.panel", KeyCombo(4, [.option, .command])), .fixedKey("voice.pin", "移动", in: .canvas, KeyCombo(5, [.option, .command])),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}
/// 默认按住，又有建议键。
@MainActor private final class Memo: Component {
    nonisolated static let key = KeyCombo(46, [.control, .option, .command])
    nonisolated static let manifest = ComponentManifest(id: "keys.memo", title: "速记", enabledByDefault: true, actions: [
        ActionDescriptor(id: "memo.start", title: "速记", symbol: "mic", triggers: [.press, .hold], controls: [.finish], suggestedKey: key, prefersHold: true),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 不显示任何窗口：状态、模型，以及不上屏幕的页面。
@MainActor @Suite(.serialized) final class 全局键的暂停与定位 {
    private let folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk(), keys = MemoryKeys()
    private let defaults: UserDefaults
    private let left = KeyCombo(123, [.control, .option]), right = KeyCombo(124, [.control, .option]), full = KeyCombo(36, [.control, .option])
    private let j = KeyCombo(38, [.control, .command]), free = KeyCombo(5, [.control, .option, .command])
    init() throws { defaults = try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)); Tiles.service = nil }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch(_ saved: [ActionID: KeyCombo] = [:]) throws -> Composition {
        if !saved.isEmpty { try PreferenceVault(defaults: defaults).preferences("host.hotkeys", version: 1).save(saved.mapValues { HotkeyBinding($0) }) }
        let registrations = [Registration.hostShortcuts, Registration(plugin: "demo", components: [Tiles.self, Voice.self, Memo.self])]
        let plugins = Composition.plugins(from: [PluginManifest(id: "demo", title: "窗口", components: [])], registrations)
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus,
                              registrar: keys, registrations: registrations, plugins: plugins)
        app.useSystemKeys()
        app.shortcuts.start()
        return app
    }
    private func tiles(_ app: Composition) async throws -> any Shortcuts {
        _ = try await app.center.start(Invocation(action: "tiles.zoom", source: .menu)).value.get()
        return try #require(Tiles.service)
    }

    // MARK: 能力 .shortcuts

    @Test func 组件读到的键与菜单相同_整体暂停后都不显示_重启后仍暂停() async throws {
        let app = try launch(["tiles.0": left, "tiles.1": right, "host.search": j]), service = try await tiles(app)
        #expect(service.combo(for: "tiles.0") == left && service.combo(for: "host.search") == j && service.combo(for: "tiles.zoom") == nil && !service.isOwnPaused)
        var notified = 0
        let token = service.changes.observe { notified += 1 }; defer { token.cancel() }
        service.isOwnPaused = true
        #expect(keys.combos == [j] && service.isOwnPaused && notified > 0 && service.combo(for: "tiles.0") == nil && app.shortcut("tiles.0") == nil && service.combo(for: "host.search") == j)
        #expect(app.shortcuts.row("tiles.0")?.status == .paused("已暂停", enable: nil) && app.shortcuts.row("tiles.0")?.binding?.combo == left)
        var hints: [String: String] = [:]
        CommandSource(center: app.center, shortcut: app.shortcut).rows("").forEach { hints[$0.title] = $0.shortcut }
        #expect(hints.isEmpty)                                                                           // 搜索结果里也没有这个键

        for combo in keys.combos { keys.unregister(combo) }
        let again = try launch(); keys.occupied = [right]
        #expect(keys.combos == [j] && again.hotkeys.isPaused("keys.tiles") && again.hotkeys.bindings["tiles.0"]?.combo == left)
        again.hotkeys.setPaused(false, for: "keys.tiles")
        #expect(keys.combos == [j, left] && again.shortcuts.row("tiles.1")?.status == .conflicted("已被占用") && again.shortcuts.row("tiles.0")?.status == .active)
    }

    @Test func 组件没结束占用就被停用_全局键自动恢复_旧门面不再起作用() async throws {
        let app = try launch(["tiles.0": left, "host.search": j]), service = try await tiles(app)
        let first = service.pauseGlobalKeys(), second = service.pauseGlobalKeys()
        #expect(keys.combos.isEmpty && service.combo(for: "tiles.0") == left)
        first.cancel(); #expect(keys.combos.isEmpty)
        try await app.runtime.disable(["keys.tiles"])
        #expect(keys.combos == [j])
        second.cancel(); service.isOwnPaused = true
        let late = service.pauseGlobalKeys()
        #expect(keys.combos == [j] && !app.hotkeys.isPaused("keys.tiles") && late.isActive)
    }

    @Test func 设置区凭宿主租约_暂停的是被设置的组件() throws {
        let app = try launch(["tiles.0": left, "host.search": j]), (owner, end) = app.ledger.hostLease()
        let service = SystemShortcuts(hotkeys: app.hotkeys, component: "keys.tiles", owner: owner)
        service.isOwnPaused = true
        #expect(app.hotkeys.isPaused("keys.tiles") && !app.hotkeys.isPaused(.host) && keys.combos == [j])
        let pause = service.pauseGlobalKeys(); #expect(keys.combos.isEmpty)
        end()
        #expect(keys.combos == [j])
        service.isOwnPaused = false; #expect(app.hotkeys.isPaused("keys.tiles"))
        pause.cancel()
    }

    @Test func 目标窗口接到真实的窗口列表_不会是本应用的() throws {
        let app = try launch()
        // 前后各取一次，中间没变才比：测试时别的窗口可能正在开关。
        for _ in 0..<20 {
            guard let before = ScreenTargets.frontWindow() else { break }
            let target = app.hotkeys.target()
            guard ScreenTargets.frontWindow() == before else { continue }
            guard case .window(let window) = before else { break }
            #expect(target == before && window.processID != getpid())
            return
        }
        try Test.cancel("没有别的应用的窗口开着，或窗口一直在变，没有比成")
    }

    // MARK: 快捷键页

    @Test func 新录的键默认按住_录过之后跟着原来的选择() throws {
        let app = try launch(), model = app.shortcuts
        func record(_ id: ActionID, _ combo: KeyCombo) { model.begin(id); model.recorder.press(combo); model.recorder.release() }
        record("voice.start", free); #expect(app.hotkeys.bindings["voice.start"] == HotkeyBinding(free, hold: true))
        model.setHold("voice.start", false)
        record("voice.start", left); #expect(app.hotkeys.bindings["voice.start"] == HotkeyBinding(left))
        record("tiles.zoom", free); #expect(app.hotkeys.bindings["tiles.zoom"] == HotkeyBinding(free))
    }

    @Test func 界面名先读组件写的_再查表_最后用组件名() throws {
        let app = try launch(), model = app.shortcuts
        #expect(model.fixed.map(\.title) == ["搜索", "钉住的面板", "编辑", "布局面板", "听写"])
        #expect(model.text(for: .fixedKey("tiles.close")) == "「布局面板」的固定按键")
    }

    @Test func 录到常用组合提醒一句_照样生效_换行或再录就收起() throws {
        let app = try launch(), model = app.shortcuts, new = KeyCombo(45, .command)
        func record(_ combo: KeyCombo) { model.begin("tiles.5"); model.recorder.press(combo); model.recorder.release() }
        record(new)
        #expect(model.recorder.reminded == "tiles.5" && new.commonUse == "新建" && keys.combos == [new] && model.recording == nil && model.recorder.failure == nil)
        #expect(model.notice == .init(id: "tiles.5", text: "已设为 Command N，常用来新建", isFault: false))
        model.selection = "tiles.0"; #expect(model.recorder.reminded == nil && keys.combos == [new])
        record(new); #expect(model.recorder.reminded != nil)
        record(free); #expect(model.recorder.reminded == nil && model.notice?.text == "已设为 Control Option Command G")
        #expect(KeyCombo(45, [.control, .command]).commonUse == nil && KeyCombo(45).commonUse == nil)
        keys.occupied = [new]; record(new); #expect(model.recorder.reminded == nil && model.recorder.failure != nil)   // 没录成就只说没录成
        model.recorder.cancel()
    }

    @Test func 正式清单里的固定按键录不进来_点名是哪个界面在用() throws {
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus, registrar: keys)
        let model = app.shortcuts
        model.start(); defer { model.stop() }
        func fail(_ combo: KeyCombo) -> String? { model.begin("host.search"); model.recorder.press(combo); model.recorder.release(); return model.recorder.failure?.reason }
        // ⌘⏎ 几处都用：搜索里的没列在固定按键页，点名列出来的里面排最前的那个界面。
        let place = try #require(model.fixed.first { $0.rows.contains { $0.combos.contains(KeyCombo(36, .command)) } }?.title)
        #expect(place != "搜索" && fail(KeyCombo(36, .command)) == "「\(place)」的固定按键")
        #expect(fail(KeyCombo(1, .command))?.hasSuffix("的固定按键") == true && fail(KeyCombo(31, .command))?.hasSuffix("的固定按键") == true)
        #expect(model.recorder.reminded == nil && keys.combos.isEmpty && app.hotkeys.bindings.isEmpty)
        #expect([36, 1, 31].allSatisfy { KeyCombo($0, .command).commonUse == nil })                      // 录不进来的不必有提醒
    }

    /// F11 的面板认得的键：自己的，加上来源给动作配的。
    @Test func 搜索面板的固定键登记齐了_页上只列常用的_别名查得到() throws {
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus, registrar: keys), model = app.shortcuts
        model.start(); defer { model.stop() }
        let own = app.center.catalog.actions.filter { $0.scope == .searchPanel }
        #expect(own.compactMap(\.suggestedKey?.displayText) == ["↑", "↓", "⏎", "⌘K", "Esc", "⌘Y", "空格", "⌘⏎", "⌥⌘C", "⌘O", "⌥⌘T", "⌘I", "⌘C", "⌘⌫", "⌘Z", "⇧⌘Q",
                                                                  "Tab", "⌘↓", "⇧Tab", "⌘↑", "⌘↑", "⌫", "⌃Tab", "⌘F", "⌥↑", "⌥↓"] + (1...9).map { "⌘\($0)" })
        #expect(own.filter(\.isListed).map(\.title) == ["选择", "选择", "执行", "更多动作", "返回", "进入", "回上一级", "换类别", "筛选"])
        for combo in [KeyCombo(16, .command), KeyCombo(8, [.option, .command])] {                       // ⌘⏎ 别的界面列出了，点名那一个，见上一例
            model.begin("host.search"); model.recorder.press(combo); model.recorder.release()
            #expect(model.recorder.failure?.reason == "「搜索」的固定按键", "\(combo.displayText)")
        }
        #expect(keys.combos.isEmpty && app.hotkeys.bindings.isEmpty)
        func found(_ query: String) -> [ActionID] { model.query = query; return model.visibleFixed.flatMap(\.rows).map(\.id) }
        #expect(found("更多操作") == ["host.search.actions"] && found("下一个").contains("host.search.up") && found("后退") == ["host.search.back"])
        #expect(app.center.catalog.action("host.window.close")?.aliases == ["关窗"])
    }

    @Test func 暂停时改键_说恢复后生效() async throws {
        let app = try launch(), model = app.shortcuts
        func record(_ id: ActionID, _ combo: KeyCombo) -> String? { model.begin(id); model.recorder.press(combo); model.recorder.release(); return model.notice?.text }
        app.hotkeys.setPaused(true, for: "keys.tiles")
        #expect(record("tiles.0", free) == "已设为 Control Option Command G，已暂停，恢复后生效" && keys.combos.isEmpty)
        try await app.runtime.disable(["keys.voice"])
        #expect(record("voice.start", j) == "已设为 Control Command J，听写未开启，打开后生效" && keys.combos.isEmpty)
    }

    @Test func 定位到某一行_清掉查找与子页_选中但不录入() throws {
        let app = try launch(["tiles.0": left]), model = app.shortcuts
        model.query = "听写"; model.isShowingFixed = true
        model.reveal("tiles.0")
        #expect(model.query.isEmpty && !model.isShowingFixed && model.selection == "tiles.0" && model.target == "tiles.0" && model.revealed == "tiles.0" && model.recording == nil)
        model.reveal("tiles.none"); #expect(model.selection == nil)
        model.reveal("tiles.close"); #expect(model.selection == nil)                                      // 固定键不能改，没有这一行
    }

    @Test func 预设先列出用不了的与结果_只应用可用的() throws {
        keys.reserved = [left]
        let app = try launch(["tiles.0": free, "host.search": full]), model = app.shortcuts
        model.previewPreset(of: "keys.tiles")
        let batch = try #require(model.batch)
        #expect(batch.title == "应用预设快捷键" && batch.items.count == 8 && batch.count == 6 && batch.changes.count == 6)
        let failed = batch.items.filter { $0.failure != nil }
        #expect(failed.map(\.title) == ["左半屏", "最大化"] && failed.map(\.failure) == ["组合键不可用", "「搜索」在用"] && failed.map(\.old) == [free, nil])
        #expect(keys.combos == [free, full])                                                             // 只是列出
        keys.occupied = [right]
        model.confirmBatch()
        #expect(model.batch?.isDone == true && model.batch?.title == "3 个没有设成" && model.batch?.items.filter { $0.failure != nil }.map(\.title) == ["左半屏", "右半屏", "最大化"])
        #expect(app.hotkeys.bindings.count == 7 && app.hotkeys.bindings["tiles.0"]?.combo == free && app.hotkeys.bindings["tiles.5"] == nil && app.hotkeys.bindings["tiles.1"] == nil)
        model.batch = nil; keys.occupied = []
        model.previewPreset(of: "keys.tiles"); model.confirmBatch()
        #expect(model.batch == nil && app.hotkeys.bindings["tiles.1"]?.combo == right)                    // 用不了的确认前已经说过，不再留着面板
        model.previewPreset(of: "keys.voice"); #expect(model.batch == nil)                                // 没有建议键
        // 已经设成建议键却没注册上的，也算用不了。
        keys.occupied = [right]; app.hotkeys.setPaused(true, for: "keys.tiles"); app.hotkeys.setPaused(false, for: "keys.tiles")
        model.previewPreset(of: "keys.tiles")
        #expect(model.batch?.items.first { $0.id == "tiles.1" }?.failure == "已被占用")
    }

    @Test func 设置窗口关着时预设也按现在的绑定列() throws {
        let app = try launch(["tiles.0": left]), model = app.shortcuts
        model.stop()
        try app.hotkeys.bind("tiles.0", to: HotkeyBinding(free))
        model.previewPreset(of: "keys.tiles")
        #expect(model.batch?.items.first { $0.id == "tiles.0" }?.old == free)
        model.batch = nil
        app.hotkeys.clear("tiles.0")
        model.previewPreset(of: "keys.tiles")
        let item = try #require(model.batch?.items.first { $0.id == "tiles.0" })
        #expect(item.old == nil && item.failure == nil)
    }

    @Test func 预设只换组合_按一下还是按住照用户选过的() throws {
        let app = try launch(), model = app.shortcuts
        func apply() { model.previewPreset(of: "keys.memo"); model.confirmBatch() }
        apply(); #expect(app.hotkeys.bindings["memo.start"] == HotkeyBinding(Memo.key, hold: true))      // 第一次设，按动作的默认
        model.setHold("memo.start", false)
        apply(); #expect(app.hotkeys.bindings["memo.start"] == HotkeyBinding(Memo.key))
        try app.hotkeys.bind("memo.start", to: HotkeyBinding(free))
        apply(); #expect(app.hotkeys.bindings["memo.start"] == HotkeyBinding(Memo.key))
        // 选过「按一下」、键又没注册上的，仍算用不了。
        keys.occupied = [Memo.key]; app.hotkeys.setPaused(true, for: "keys.memo"); app.hotkeys.setPaused(false, for: "keys.memo")
        model.previewPreset(of: "keys.memo")
        #expect(model.batch?.items.map(\.failure) == ["已被占用"] && model.batch?.hasWork == false)
    }

    // MARK: 不上屏幕的页面

    private func scroller(in view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(scroller).first }

    @Test func 页面出现时核对一次_进出固定按键不再核对() async throws {
        keys.occupied = [left]
        let app = try launch(["tiles.0": left]), model = app.shortcuts
        let before = keys.attempts
        let window = UnseenWindow(NSHostingView(rootView: ShortcutsPage(model: model)), size: CGSize(width: 636, height: 300))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(await eventually { keys.attempts > before })
        for isFixed in [true, false] {
            model.isShowingFixed = isFixed
            try await Task.sleep(for: .milliseconds(50)); window.contentView?.layoutSubtreeIfNeeded()
            #expect(model.isShowingFixed == isFixed)
        }
        #expect(keys.attempts == before + 1 && model.row("tiles.0")?.status == .conflicted("已被占用"))
        window.contentView = nil
    }

    @Test func 定位后滚到看得见_页面第一次出现也滚到_已选中又滚开了也滚回来() async throws {
        let app = try launch(), model = app.shortcuts
        model.reveal("tiles.zoom")
        let window = UnseenWindow(NSHostingView(rootView: ShortcutsPage(model: model)), size: CGSize(width: 636, height: 260))
        window.hasKeyboard = true
        window.contentView?.layoutSubtreeIfNeeded()
        let content = try #require(window.contentView), list = try #require(scroller(in: content)), clip = list.contentView
        #expect(await eventually { model.revealed == nil && clip.bounds.minY > 100 })
        #expect(await eventually { !(window.firstResponder is NSWindow) })                               // 键盘在列表上，不在查找框
        #expect(!(window.firstResponder is NSText) && model.recording == nil)
        clip.scroll(to: .zero); list.reflectScrolledClipView(clip)
        #expect(clip.bounds.minY == 0)
        model.reveal("tiles.zoom")
        #expect(await eventually { model.revealed == nil && clip.bounds.minY > 100 })
        window.contentView = nil
    }
}
