import AppKit
import Carbon.HIToolbox
import CapabilityAccess
import CommandRouting
import Contracts
import Hotkeys
@testable import MacToolkit
import Observation
import PluginRuntime
import SwiftUI
import Testing

/// 内存里的系统注册表。`occupied` 当作别的应用已占用。
@MainActor private final class FakeKeys: HotkeyRegistrar {
    private(set) var handlers: [KeyCombo: @MainActor (Bool) -> Void] = [:]
    var reserved: Set<KeyCombo> = [], occupied: Set<KeyCombo> = []
    var combos: Set<KeyCombo> { Set(handlers.keys) }
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {
        if occupied.contains(combo) || handlers[combo] != nil { throw .occupied }
        handlers[combo] = handler
    }
    func unregister(_ combo: KeyCombo) { handlers[combo] = nil }
    func press(_ combo: KeyCombo) { handlers[combo]?(true); handlers[combo]?(false) }
}

/// 像 OCR：一个要识别能力的组合动作，识别能力由另一个组件提供。
@MainActor private final class Reader: Component {
    nonisolated static let manifest = ComponentManifest(id: "demo.reader", title: "识字", enabledByDefault: true, actions: [
        ActionDescriptor(id: "demo.read", title: "取字", suggestedKey: KeyCombo(15, [.control, .command])),
    ], provides: ["demo.text"])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { Translator.performed.append(call.action); return .empty }
    func shutdown() async throws(ActionError) {}
}
@MainActor private final class Translator: Component {
    static var performed: [ActionID] = [], controls: [SessionControl] = []
    nonisolated static let manifest = ComponentManifest(id: "demo.translator", title: "翻译", enabledByDefault: true, actions: [
        ActionDescriptor(id: "demo.shot", title: "截图翻译", requires: ["demo.text"], suggestedKey: KeyCombo(17, [.control, .command])),
        ActionDescriptor(id: "demo.words", title: "文字翻译"),
        ActionDescriptor(id: "demo.talk", title: "按住说话", triggers: [.press, .hold], controls: [.finish]),
        .fixedKey("demo.close", "关闭译文", in: "demo.panel", KeyCombo(2, [.option, .command])),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        Self.performed.append(call.action)
        guard call.action == "demo.talk" else { return .empty }
        call.report(SessionStatus("正在听"))
        while Self.controls.isEmpty {
            if Task.isCancelled { throw .cancelled }
            await Task.yield()
        }
        return .empty
    }
    func control(_ control: SessionControl, session: InvocationID) { Self.controls.append(control) }
    func shutdown() async throws(ActionError) {}
}

@MainActor @Suite(.serialized, .ownsScreen) final class 快捷键设置 {
    let shell = RecordingShell(), defaults = UserDefaults.fresh, folder = temporaryFolder(), desk = FakeDesk()
    private let keys = FakeKeys()
    private var settings: SettingsWindow?
    let j = KeyCombo(38, [.control, .command]), r = KeyCombo(15, [.control, .command]), t = KeyCombo(17, [.control, .command]), free = KeyCombo(5, [.control, .option, .command])
    init() { Translator.performed = []; Translator.controls = [] }
    deinit { try? FileManager.default.removeItem(at: folder) }

    func launch(recovering: Bool = false, _ saved: [ActionID: KeyCombo] = [:]) throws -> Composition {
        if !saved.isEmpty { try save(saved.mapValues { HotkeyBinding($0) }) }
        let registrations = [Registration(plugin: "demo", components: [Reader.self, Translator.self])]
        let plugins = Composition.plugins(from: [PluginManifest(id: "demo", title: "文字", symbol: "text.viewfinder", components: [])], registrations)
        let app = Composition(shell: shell, recovering: recovering, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus,
                              registrar: keys, registrations: registrations, plugins: plugins)
        app.shortcuts.start()
        return app
    }
    func save(_ bindings: [ActionID: HotkeyBinding]) throws { try PreferenceVault(defaults: defaults).preferences("host.hotkeys", version: 1).save(bindings) }
    var saved: [ActionID: HotkeyBinding]? { try? PreferenceVault(defaults: defaults).preferences("host.hotkeys", version: 1).load([ActionID: HotkeyBinding].self) { _, _ in [:] } }
    /// 菜单里显示的快捷键。
    func badges(_ app: Composition) -> [String: String] {
        let menu = StatusMenu(center: app.center, shortcut: app.shortcut); defer { menu.remove() }
        menu.menuNeedsUpdate(menu.item.menu!)
        return Dictionary(uniqueKeysWithValues: menu.item.menu!.items.compactMap { item in item.badge?.stringValue.map { (item.title, $0) } })
    }
    func hints(_ app: Composition) -> [String: String] {
        var found: [String: String] = [:]
        _ = CommandSource(center: app.center, shortcut: app.shortcut).search("") { if case .finished(let items) = $0 { for item in items { found[item.title] = item.shortcut } } }
        return found
    }
    func present(_ app: Composition, _ page: String = "shortcuts") async throws -> NSWindow {
        let settings = SettingsWindow(pages: app.settingsPages(open: { [weak self] in self?.settings?.present($0) }) {}, focus: desk.focus)
        self.settings = settings
        settings.present(page)
        NSApp.activate(ignoringOtherApps: true)
        let window = try #require(settings.window)
        #expect(await eventually { window.isKeyWindow && app.shortcuts.isWatching })
        return window
    }
    func flags(_ modifiers: NSEvent.ModifierFlags, in window: NSWindow) {
        NSApp.sendEvent(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)!)
    }

    // MARK: 装配

    @Test func 全新配置不注册任何键_保存过的在启动时生效() throws {
        let fresh = try launch()
        #expect(keys.combos.isEmpty && badges(fresh).isEmpty && fresh.shortcut("host.search") == nil && defaults.data(forKey: "preferences.host.hotkeys") == nil)
        // 截图翻译要等能力与组件都登记完才算可用：启动得早就一个也注册不上。
        let app = try launch(["host.search": j, "demo.shot": t])
        #expect(keys.combos == [j, t] && !app.systemEvents.isListening)
        keys.press(j)
        #expect(app.center.sessions.map(\.action.id) == ["host.search"])
    }

    @Test func 改绑后菜单_搜索_开始使用_组件详情同步更新() async throws {
        let app = try launch(["host.search": j, "demo.read": r])
        #expect(badges(app) == ["搜索命令": "⌃⌘J", "取字": "⌃⌘R"] && hints(app) == ["取字": "⌃⌘R"])
        // 开始使用页与详情页都在 body 里读这两处，变化时由系统通知它们重画。
        let action = try #require(app.center.catalog.action("demo.read"))
        var welcome = 0, detail = 0
        withObservationTracking { _ = app.shortcut("demo.read") } onChange: { MainActor.assumeIsolated { welcome += 1 } }
        withObservationTracking { _ = app.pluginCenter.shortcut(of: action) } onChange: { MainActor.assumeIsolated { detail += 1 } }
        try app.hotkeys.bind("demo.read", to: HotkeyBinding(free))
        #expect(welcome == 1 && detail == 1 && app.shortcut("demo.read") == free && app.pluginCenter.shortcut(of: action)?.text == "⌃⌥⌘G")
        #expect(badges(app) == ["搜索命令": "⌃⌘J", "取字": "⌃⌥⌘G"] && hints(app) == ["取字": "⌃⌥⌘G"] && keys.combos == [j, free])
        app.shortcuts.clear("demo.read")
        #expect(badges(app) == ["搜索命令": "⌃⌘J"] && hints(app).isEmpty && app.pluginCenter.shortcut(of: action)?.text == "未设快捷键")
        #expect(app.center.availability(of: "demo.read", kind: .empty, from: .menu) == nil)            // 清除后菜单照常可用
        #expect(try launch().hotkeys.bindings.keys.sorted() == ["host.search"])                         // 重启后也是清除的
    }

    @Test func 关掉识字_截图翻译的键释放_文字翻译照常_重新打开遇冲突有提示() async throws {
        let app = try launch(["demo.shot": t, "demo.words": free]), model = app.shortcuts
        try await app.runtime.disable(["demo.reader"])
        #expect(keys.combos == [free] && badges(app) == ["文字翻译": "⌃⌥⌘G"] && app.shortcut("demo.shot") == nil)
        #expect(model.row("demo.shot")?.status == .paused("需要「识字」", enable: "demo.reader") && model.row("demo.shot")?.binding?.combo == t)
        #expect(model.row("demo.read")?.status == .paused("「识字」已关闭", enable: "demo.reader"))      // 与「没有绑定」分得开
        keys.press(free); #expect(await eventually { Translator.performed == ["demo.words"] })

        keys.occupied = [t]                                                                             // 停用期间被别的应用拿走
        try app.runtime.enable(["demo.reader"])
        #expect(model.row("demo.shot")?.status == .conflicted("不可用，可能已被其他应用占用") && keys.combos == [free])
        #expect(app.shortcut("demo.shot") == nil && app.center.availability(of: "demo.shot", kind: .empty, from: .menu) == nil)
        model.retry("demo.shot"); #expect(model.notice?.isFault == true && model.row("demo.shot")?.status != .active)
        keys.occupied = []
        app.center.changes.send(); #expect(keys.combos == [free])                                       // 不自己反复抢
        model.retry("demo.shot"); #expect(keys.combos == [t, free] && model.row("demo.shot")?.status == .active)
    }

    @Test func 改绑失败时如实说明原键现在怎样() async throws {
        let app = try launch(["demo.shot": t]), model = app.shortcuts, taken = KeyCombo(11, [.control, .option, .command])
        func fail(_ combo: KeyCombo) -> String? { model.begin("demo.shot"); model.press(combo); model.release(); return model.notice?.text }
        keys.occupied = [taken]
        #expect(fail(taken) == "⌃⌥⌘B 不可用，可能已被其他应用占用。仍使用原来的 ⌃⌘T。" && keys.combos == [t])
        #expect(fail(KeyCombo(13, .command))?.hasSuffix("仍使用原来的 ⌃⌘T。") == true && model.recording != nil)          // 还在录入，取消后就恢复
        model.cancel()
        try await app.runtime.disable(["demo.reader"])
        #expect(fail(KeyCombo(13, .command))?.hasSuffix("保留原来的 ⌃⌘T。") == true); model.cancel()                       // 功能没开，键本来就不在
        keys.occupied = [taken, t]
        try app.runtime.enable(["demo.reader"])
        #expect(fail(taken) == "⌃⌥⌘B 不可用，可能已被其他应用占用。原来的 ⌃⌘T 也没有生效。" && keys.combos.isEmpty)
        #expect(model.row("demo.shot")?.status == .conflicted("不可用，可能已被其他应用占用"))
        keys.occupied = [taken]                                                                         // 这次原键又能用了
        #expect(fail(taken)?.hasSuffix("仍使用原来的 ⌃⌘T。") == true && keys.combos == [t])
    }

    @Test func 停用整个插件_全部入口与键一起消失_宿主的键还在() async throws {
        let app = try launch(["host.search": j, "demo.read": r, "demo.words": free])
        await app.pluginCenter.setPlugin("demo", on: false)
        #expect(keys.combos == [j] && badges(app) == ["搜索命令": "⌃⌘J"])
        await app.pluginCenter.setPlugin("demo", on: true)
        #expect(keys.combos == [j, r, free])
        for combo in keys.combos { keys.unregister(combo) }
        let safe = try launch(recovering: true)
        #expect(keys.combos == [j] && safe.shortcuts.row("demo.read")?.status == .paused("恢复模式中暂停", enable: nil) && safe.shortcuts.row("demo.read")?.binding != nil)
    }

    @Test func 设置损坏_从空白开始并提示_重置后两处提示都消失() async throws {
        try PreferenceVault(defaults: defaults).preferences("host.hotkeys", version: 9).save("新版格式")
        let original = defaults.data(forKey: "preferences.host.hotkeys")
        let app = try launch(), window = try await present(app, "plugins"); defer { window.close() }
        app.attachDialogs { window }
        #expect(keys.combos.isEmpty && app.pluginCenter.damagedHostItems == ["host.hotkeys"])
        try app.hotkeys.bind("host.search", to: HotkeyBinding(j))
        app.shortcuts.start()
        #expect(app.shortcuts.isDamaged && defaults.data(forKey: "preferences-backup.host.hotkeys") == original)    // 改了新的，旧数据仍在
        let item = try #require(app.pluginCenter.hostItems.first { $0.id == "host.hotkeys" })
        let reset = Task { await app.pluginCenter.resetHostPreference(item) }
        try await click("重置", in: "快捷键设置")
        await reset.value
        #expect(app.pluginCenter.damagedHostItems.isEmpty && !app.vault.hasBackup("host.hotkeys") && saved?["host.search"]?.combo == j && keys.combos == [j])
    }

    /// 真的向系统注册，用几乎没人会用的组合。按下由测试发出系统同款事件，没有经过真实键盘。
    @Test func 接上真实的系统注册_按下即打开搜索_清除后组合放开() async throws {
        let other = CarbonHotkeys(), hyper: KeyCombo.Modifiers = [.control, .option, .shift, .command]
        // 用户或别的工作区可能占着其中几个，挑没被占的。
        let combo = try #require([105, 80, 90, 107, 113].map { KeyCombo($0, hyper) }.first { (try? other.register($0) { _ in }) != nil })
        other.unregister(combo)
        try save(["host.search": HotkeyBinding(combo)])
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus)
        #expect(app.hotkeys.state(of: "host.search") == .active)
        #expect(throws: HotkeyRejection.occupied) { try other.register(combo) { _ in } }
        for kind in [kEventHotKeyPressed, kEventHotKeyReleased] {
            var event: EventRef?, id = EventHotKeyID(signature: 0x4D54_4B54, id: 1)       // 'MTKT'，这份注册的第一个编号
            CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), 0, 0, &event)
            SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
            #expect(SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr)
            ReleaseEvent(event)
        }
        #expect(await eventually { shell.calls == ["search"] })
        app.hotkeys.clear("host.search")
        try other.register(combo) { _ in }; other.unregister(combo)
    }

    // MARK: 录入。真实窗口加真实按键事件。

    @Test func 录入时按键只归录入_不触发业务也不触发菜单() async throws {
        NSApp.mainMenu = MainMenu.make()
        let app = try launch(["host.search": j, "demo.words": free]), model = app.shortcuts, window = try await present(app); defer { window.close() }
        model.begin("demo.read")
        #expect(keys.combos.isEmpty && model.recording == "demo.read")
        // ⌘W 在这个窗口里本来会关窗，⌃⌘J 本来会打开搜索。
        press(13, "w", .command, in: window)
        #expect(window.isVisible && model.recording == "demo.read" && model.notice?.text.contains("固定按键") == true)
        press(38, "j", [.control, .command], in: window)
        #expect(model.recording == "demo.read" && model.notice?.text.contains("「搜索命令」") == true && app.center.sessions.isEmpty && shell.calls.isEmpty)
        press(0, "a", in: window); press(0, "A", .shift, in: window)
        #expect(model.recording != nil && model.notice?.text.contains("不能用作全局快捷键") == true && app.hotkeys.bindings["demo.read"] == nil)
        press(15, "r", [.control, .command], in: window)
        #expect(model.recording == nil && keys.combos == [j, free, r] && Translator.performed.isEmpty && app.center.sessions.isEmpty)
        #expect(saved?["demo.read"]?.combo == r && model.notice?.isFault == false)
    }

    @Test func 松手才改绑_按着时连发不算() async throws {
        let app = try launch(), model = app.shortcuts, window = try await present(app); defer { window.close() }
        func down(isRepeat: Bool) {
            NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .command], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                             characters: "r", charactersIgnoringModifiers: "r", isARepeat: isRepeat, keyCode: 15)!)
        }
        model.begin("demo.read")
        flags([.control, .command], in: window); down(isRepeat: false); down(isRepeat: true)
        #expect(model.pending == r && keys.combos.isEmpty && app.hotkeys.bindings.isEmpty)
        // 按着 ⌘ 松开主键，系统不送 keyUp；接着松开修饰键就算完成。
        flags(.control, in: window)
        #expect(model.pending == nil && model.recording == nil && keys.combos == [r])
    }

    @Test func Esc取消_删除键清除_Tab与切走窗口都结束录入() async throws {
        let app = try launch(["demo.read": r, "host.search": j]), model = app.shortcuts, window = try await present(app); defer { window.close() }
        model.begin("demo.read"); press(53, "\u{1B}", in: window)
        #expect(model.recording == nil && keys.combos == [r, j] && window.isVisible)
        model.begin("demo.read"); press(48, "\t", in: window); #expect(model.recording == nil && keys.combos == [r, j])
        model.begin("demo.read"); model.query = "搜索"; #expect(model.recording == nil && keys.combos == [r, j]); model.query = ""
        model.begin("demo.read"); model.selection = "host.search"; #expect(model.recording == nil && keys.combos == [r, j])
        model.begin("demo.read"); model.begin("host.search"); #expect(model.recording == "host.search" && keys.combos.isEmpty)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        #expect(model.recording == nil && keys.combos == [r, j])
        model.begin("demo.read"); press(51, "\u{8}", in: window)
        #expect(model.recording == nil && keys.combos == [j] && app.hotkeys.bindings["demo.read"] == nil)
        model.begin("host.search"); model.stop(); #expect(model.recording == nil && keys.combos == [j]); model.start()
        model.begin("host.search"); settings?.present("plugins")                                    // 录入时换到别的设置页
        #expect(await eventually { model.recording == nil && !model.isWatching } && keys.combos == [j])
        settings?.present("shortcuts"); #expect(await eventually { model.isWatching })
        model.begin("host.search"); window.close()                                                  // 关窗时还在录入
        #expect(await eventually { model.recording == nil && !model.isWatching } && keys.combos == [j])
    }

    @Test func 只用键盘_选中_回车录入_删除清除_CmdF查找() async throws {
        let app = try launch(["demo.read": r]), model = app.shortcuts
        model.locate("demo.reader")
        let window = try await present(app); defer { window.close() }
        #expect(await eventually { window.firstResponder is NSTableView })                           // 定位后焦点在列表
        #expect(model.selection == "demo.read")
        press(36, "\r", in: window); #expect(await eventually { model.recording == "demo.read" })
        press(5, "g", [.control, .option, .command], in: window)
        #expect(model.recording == nil && keys.combos == [free])
        press(51, "\u{7F}", in: window); #expect(await eventually { app.hotkeys.bindings.isEmpty } && keys.combos.isEmpty)
        press(3, "f", .command, in: window)
        #expect(await eventually { (window.firstResponder as? NSTextView)?.delegate is NSSearchField })
    }

    @Test func 查找框里输入法组词时_方向键回车Esc都不离开() async throws {
        let app = try launch(), window = try await present(app); defer { window.close() }
        press(3, "f", .command, in: window)
        #expect(await eventually { (window.firstResponder as? NSTextView)?.delegate is NSSearchField })
        let editor = try #require(window.firstResponder as? NSTextView)
        for (code, characters) in [(125, "\u{F701}"), (36, "\r"), (53, "\u{1B}")] as [(UInt16, String)] {
            editor.setMarkedText("fan", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(editor.hasMarkedText())
            let selector = code == 125 ? #selector(NSResponder.moveDown(_:)) : code == 36 ? #selector(NSResponder.insertNewline(_:)) : #selector(NSResponder.cancelOperation(_:))
            let field = try #require(editor.delegate as? NSSearchField)
            #expect(field.delegate?.control?(field, textView: editor, doCommandBy: selector) == false, "\(characters.debugDescription)")
        }
        editor.insertText("翻译", replacementRange: editor.markedRange())
        #expect(app.shortcuts.query == "翻译" && app.shortcuts.visibleGroups.map(\.title) == ["文字"])
        press(125, "\u{F701}", in: window); #expect(await eventually { window.firstResponder is NSTableView })
    }

    @Test func 录入会先结束按住的会话_不提交() async throws {
        try save(["demo.talk": HotkeyBinding(free, hold: true)])
        let app = try launch(), window = try await present(app); defer { window.close() }
        keys.handlers[free]?(true)
        #expect(await eventually { app.center.sessions.first?.status != nil } && app.systemEvents.isListening)     // 按着时才听锁屏
        app.shortcuts.begin("demo.talk")
        #expect(!app.systemEvents.isListening && app.shortcuts.recording == "demo.talk")
        press(15, "r", [.control, .command], in: window)                                              // 紧接着按：中间一等待，系统可能恰好把焦点切走而取消录入
        #expect(await eventually { app.center.sessions.isEmpty } && Translator.controls.isEmpty)
        #expect(app.hotkeys.bindings["demo.talk"] == HotkeyBinding(r, hold: true) && Translator.performed == ["demo.talk"])   // 触发方式不变，也没有再执行
        app.shortcuts.setHold("demo.talk", false)
        #expect(app.shortcuts.row("demo.talk")?.binding?.hold == false && keys.combos == [r])
    }

    // MARK: 批量与查找

    @Test func 一键采用先列出再生效_不动已设的和用不了的() async throws {
        let app = try launch(["demo.read": free]), model = app.shortcuts
        #expect(model.suggestions.map(\.id) == ["host.search", "demo.shot"])
        model.previewSuggestions()
        #expect(model.batch?.items.map(\.new) == [j, t] && keys.combos == [free] && model.batch?.hasWork == true)      // 只是列出
        model.batch = nil; #expect(keys.combos == [free])
        model.previewSuggestions(); model.confirmBatch()
        #expect(model.batch == nil && keys.combos == [free, j, t] && model.suggestions.isEmpty && badges(app)["截图翻译"] == "⌃⌘T")
        try await app.runtime.disable(["demo.reader"]); model.clear("demo.shot")
        #expect(model.suggestions.isEmpty)                                                              // 用不了的先不推荐
    }

    @Test func 用不了的建议键不再催着采用_改在那一行说明() async throws {
        keys.reserved = [t]; keys.occupied = [j]
        let app = try launch(), model = app.shortcuts
        #expect(model.suggestions.map(\.id) == ["host.search", "demo.read"])                            // 系统占着的一开始就不算
        #expect(model.row("demo.shot")?.blocked == "建议的 ⌃⌘T 是系统正在使用的快捷键。请另外录入一个。" && model.row("demo.read")?.blocked == nil)
        model.previewSuggestions()
        #expect(model.batch?.items.map(\.id) == ["host.search", "demo.read"] && model.batch?.items.allSatisfy { $0.failure == nil } == true)
        model.confirmBatch()
        #expect(model.batch?.items.filter { $0.failure != nil }.map(\.id) == ["host.search"] && keys.combos == [r])
        #expect(model.suggestions.isEmpty && model.row("host.search")?.blocked == "建议的 ⌃⌘J 不可用，可能已被其他应用占用。请另外录入一个。")
        model.batch = nil; app.center.changes.send(); #expect(model.suggestions.isEmpty)
        // 别的应用放开后：直接恢复能用；再清除就重新推荐。离开页面再回来也重新推荐。
        keys.occupied = []
        model.restore("host.search"); #expect(keys.combos == [r, j] && model.row("host.search")?.blocked == nil)
        model.clear("host.search"); #expect(model.suggestions.map(\.id) == ["host.search"])
        keys.occupied = [j]
        model.restore("host.search"); #expect(model.suggestions.isEmpty && model.notice?.isFault == true)
        model.stop(); model.start(); #expect(model.suggestions.map(\.id) == ["host.search"])
        // 建议键已给了别的动作，让出来后又可以推荐。
        try app.hotkeys.bind("demo.words", to: HotkeyBinding(KeyCombo(3, [.control, .command]))); model.clear("demo.read")
        try app.hotkeys.bind("demo.words", to: HotkeyBinding(r))
        #expect(model.row("demo.read")?.blocked?.contains("「文字翻译」") == true && !model.suggestions.contains { $0.id == "demo.read" })
        model.clear("demo.words"); #expect(model.suggestions.contains { $0.id == "demo.read" })
    }

    @Test func 按插件恢复默认_一项冲突只留那一项() throws {
        let app = try launch(["host.search": j, "demo.read": free, "demo.shot": KeyCombo(1, [.control, .option]), "demo.words": KeyCombo(2, [.control, .option])])
        let model = app.shortcuts, group = try #require(model.groups.first { $0.id == "demo" })
        keys.occupied = [t]
        model.previewDefaults(of: group)
        #expect(Set(try #require(model.batch).items.map(\.id)) == ["demo.read", "demo.shot", "demo.words"] && model.batch?.items.allSatisfy { $0.failure == nil } == true)
        model.confirmBatch()
        let batch = try #require(model.batch)
        #expect(batch.isDone && batch.items.filter { $0.failure != nil }.map(\.id) == ["demo.shot"])
        #expect(app.hotkeys.bindings.mapValues(\.combo) == ["host.search": j, "demo.read": r, "demo.shot": KeyCombo(1, [.control, .option])])
        #expect(keys.combos == [j, r, KeyCombo(1, [.control, .option])] && badges(app) == ["搜索命令": "⌃⌘J", "取字": "⌃⌘R", "截图翻译": "⌃⌥S"])
        #expect(try launch().hotkeys.bindings == app.hotkeys.bindings)
        // 预览就能看出来的冲突，写在那一项上。
        try app.hotkeys.bind("host.search", to: HotkeyBinding(free)); try app.hotkeys.bind("demo.words", to: HotkeyBinding(j))
        model.previewDefaults(of: try #require(model.groups.first { $0.id == "host" }))
        #expect(model.batch?.items.first?.failure?.contains("「文字翻译」") == true && model.batch?.hasWork == false)
    }

    @Test func 按名称_插件_组合键查找() throws {
        let app = try launch(["host.search": j, "demo.read": free]), model = app.shortcuts
        func found(_ query: String) -> [ActionID] { model.query = query; return model.visibleGroups.flatMap(\.rows).map(\.id) + model.visibleFixed.flatMap(\.rows).map(\.id) }
        #expect(found("取字") == ["demo.read"] && found("识字") == ["demo.read"] && found("文字").count >= 4)
        for query in ["⌃⌘J", "ctrl+cmd+j", "control command J", "cmd-ctrl-j"] { #expect(found(query) == ["host.search"], "\(query)") }
        #expect(found("⌃⌥") == ["demo.read"] && found("⌘K") == ["host.search.actions"] && found("⌃⌘K").isEmpty)
        #expect(!found("j").contains("host.search") && found("j").contains("demo.shot"))                // 单个字母按名称找：jie tu fan yi
    }

    @Test func 按键查找认得名称与英文别名() throws {
        let app = try launch(["demo.read": KeyCombo(36, .command), "demo.words": KeyCombo(123, [.control, .option])]), model = app.shortcuts
        func found(_ query: String) -> Set<ActionID> { model.query = query; return Set(model.visibleGroups.flatMap(\.rows).map(\.id) + model.visibleFixed.flatMap(\.rows).map(\.id)) }
        for query in ["回车", "回车键", "enter", "Return", "↩"] { #expect(found(query).isSuperset(of: ["demo.read", "host.search.run"]) && !found(query).contains("demo.words"), "\(query)") }
        for query in ["cmd+回车", "⌘ enter", "command return", "⌘↩"] { #expect(found(query) == ["demo.read"], "\(query)") }
        for query in ["esc", "Escape", "⎋"] { #expect(found(query).contains("host.search.back"), "\(query)") }
        for query in ["上箭头", "up", "↑"] { #expect(found(query).contains("host.search.up") && !found(query).contains("host.search.down"), "\(query)") }
        #expect(found("方向键").isSuperset(of: ["host.search.up", "host.search.down", "demo.words"]) && found("ctrl opt left") == ["demo.words"])
        for (code, names) in [(48, ["tab"]), (49, ["空格", "space"]), (51, ["删除", "退格", "delete", "backspace"]), (116, ["page up", "上翻页"]), (83, ["小键盘 1"]), (96, ["f5"])] as [(UInt16, [String])] {
            for name in names { #expect(KeyCombo(code, .control).matches("ctrl+" + name) && KeyCombo(code).matches(name), "\(name)") }
        }
        #expect(found("cmd+esc").isEmpty && !KeyCombo(38).matches("j"))
    }

    @Test func 固定键只读列出_不能绑成全局键_失效记录可清除() throws {
        let app = try launch(["demo.old": r, "host.search": j]), model = app.shortcuts
        #expect(model.fixed.map(\.title) == ["搜索面板", "MacToolkit 窗口", "翻译"] && model.fixed[0].rows.map(\.combo.displayText) == ["↑", "↓", "↩", "⌘K", "⎋"])
        #expect(model.row("demo.close") == nil && model.row("host.search.run") == nil)
        #expect(throws: BindFailure.fixedKey("demo.close")) { try app.hotkeys.bind("demo.read", to: HotkeyBinding(KeyCombo(2, [.option, .command]))) }
        #expect(throws: BindFailure.fixedKey("host.window.paste")) { try app.hotkeys.bind("demo.read", to: HotkeyBinding(KeyCombo(9, .command))) }
        #expect(model.orphans == [OrphanShortcut(id: "demo.old", combo: r)] && keys.combos == [j])
        model.clear("demo.old"); #expect(model.orphans.isEmpty && app.hotkeys.bindings.keys.sorted() == ["host.search"])
    }

    @Test func 主菜单里的标准按键都登记为固定键() throws {
        let fixed = Set(try launch().shortcuts.fixed.first { $0.id == .appWindow }?.rows.map(\.combo.displayText) ?? [])
        for item in MainMenu.make().items.flatMap({ $0.submenu?.items ?? [] }) {
            let isShifted = item.keyEquivalent != item.keyEquivalent.lowercased()
            #expect(fixed.contains((isShifted ? "⇧⌘" : "⌘") + item.keyEquivalent.uppercased()), "\(item.title)")
        }
    }

    @Test func 插件详情与快捷键设置互相直达() async throws {
        let app = try launch(), window = try await present(app, "shortcuts"); defer { window.close() }
        app.shortcuts.openPlugins("demo.reader")
        #expect(settings?.model.page?.id == "plugins" && app.pluginCenter.path == ["demo.reader"])
        app.shortcuts.query = "别的"
        app.pluginCenter.openShortcuts("demo.translator")
        #expect(settings?.model.page?.id == "shortcuts" && app.shortcuts.selection == "demo.shot" && app.shortcuts.query.isEmpty)
        #expect(await eventually { app.shortcuts.isWatching && !app.pluginCenter.isWatching })
    }

    // MARK: 搜索面板的按键与输入法

    @Test(arguments: [(126, "\u{F700}", []), (125, "\u{F701}", []), (36, "\r", []), (53, "\u{1B}", []), (40, "k", .command)] as [(UInt16, String, NSEvent.ModifierFlags)])
    func 组词时按键不触发搜索动作(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags) throws {
        let app = try launch(), panel = SearchPanel(center: app.center, sources: [CommandSource(center: app.center, shortcut: app.shortcut)]); defer { panel.dismiss() }
        panel.present(); press(125, "\u{F701}", in: panel)
        let editor = try #require(panel.field.currentEditor() as? NSTextView), before = panel.model.selection
        #expect(before != panel.model.rows.first?.id)
        editor.setMarkedText("s", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let selection = panel.model.selection
        press(code, characters, modifiers, in: panel)
        #expect(panel.isVisible && !panel.model.isActionsOpen && shell.calls.isEmpty && app.center.sessions.isEmpty)
        // 回车把组着的词落成文字，会按新词重查，选中行随之回到第一条；其余键不动选中行。
        if code != 36 { #expect(panel.model.selection == selection) }
    }

    @Test func 面板内按键逐项生效() async throws {
        let app = try launch(), panel = SearchPanel(center: app.center, sources: [CommandSource(center: app.center, shortcut: app.shortcut)]); defer { panel.dismiss() }
        panel.present()
        let first = panel.model.selection
        press(125, "\u{F701}", in: panel); #expect(panel.model.selection != first)
        press(126, "\u{F700}", in: panel); #expect(panel.model.selection == first)
        press(40, "k", .command, in: panel); #expect(panel.model.isActionsOpen)
        press(53, "\u{1B}", in: panel); #expect(!panel.model.isActionsOpen && panel.isVisible)
        press(53, "\u{1B}", in: panel); #expect(!panel.isVisible)
        panel.present(); press(36, "\r", in: panel)
        #expect(!panel.isVisible)
        #expect(await eventually { Translator.performed == ["demo.read"] })
    }
}
