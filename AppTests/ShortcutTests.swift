import AppKit
import AppWords
import Carbon.HIToolbox
import CapabilityAccess
import CommandRouting
import Contracts
import Hotkeys
@testable import KeyDirectory
@testable import Popdo
import Observation
import PluginRuntime
import SwiftUI
import Synchronization
import SystemKeys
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
    nonisolated static let manifest = ComponentManifest(id: "demo.reader", title: "OCR", enabledByDefault: true, actions: [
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

/// 记下打开的菜单并马上收起：它开着时测试停在那里不走。
@MainActor private final class MenuCloser: NSObject {
    private(set) var titles: [String] = []
    @objc func began(_ note: Notification) {
        let menu = note.object as? NSMenu
        titles = menu?.items.map(\.title) ?? []
        menu?.perform(#selector(NSMenu.cancelTracking), with: nil, afterDelay: 0, inModes: [.eventTracking])
    }
}

/// 录入在什么时候开始和结束。窗口不上屏幕，事件直接交给收按键的视图。
@MainActor @Suite final class 录入与键盘焦点 {
    private let keys = FakeKeys(), hotkeys: HotkeyCenter, model: ShortcutModel, sidebar = SidebarModel(entries: { [] })
    private let r = KeyCombo(15, [.control, .command])
    init() {
        let center = CommandRouter.stub(Reader.self)
        hotkeys = HotkeyCenter(center: center, registrar: keys, bindings: ["demo.read": HotkeyBinding(r)])
        model = ShortcutModel(hotkeys: hotkeys, center: center, isRecovering: false) { false }
        hotkeys.start(); model.start()
    }
    private func views<V: NSView>(_ type: V.Type, in view: NSView) -> [V] { (view as? V).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) } }
    private func key(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = [], _ type: NSEvent.EventType = .keyDown, in window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }
    private func click(_ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    /// 右键点进去同样会让查找框得到焦点。
    @Test(arguments: ["查找快捷键", "查找"], [NSEvent.EventType.leftMouseDown, .rightMouseDown]) func 没录成后点进查找框_打字和删除都归查找框(name: String, button: NSEvent.EventType) async throws {
        let window = UnseenWindow(NSHostingView(rootView: HStack(spacing: 0) { SidebarView(model: sidebar); ShortcutsPage(model: model) }), size: CGSize(width: 820, height: 560))
        window.hasKeyboard = true
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        let capture = try #require(views(KeyCaptureView.self, in: content).first)
        let field = try #require(views(NSTextField.self, in: content).first { $0.accessibilityLabel() == name })
        #expect(keys.combos == [r])

        model.begin("demo.read")
        #expect(capture.consumes(key(13, "w", .command, in: window)) && capture.consumes(key(13, "w", .command, .keyUp, in: window)))
        #expect(model.recorder.failure?.combo == KeyCombo(13, .command) && model.recording == "demo.read" && keys.combos.isEmpty)
        #expect(!capture.consumes(click(button, CGPoint(x: 500, y: 20), in: window)) && model.recording == "demo.read")       // 点别处不影响
        let hit = click(button, field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil), in: window)
        // 右键走一遍真正的监听，事件照常到窗口；左键那样送可能牵动前台，直接交给视图。
        if button == .rightMouseDown { NSApp.sendEvent(hit); #expect(window.received.contains(button)) } else { #expect(!capture.consumes(hit)) }
        #expect(model.recording == nil && keys.combos == [r] && model.recorder.failure != nil)                         // 红框留着，全局键已放回

        #expect(window.makeFirstResponder(field))
        #expect(!capture.consumes(key(0, "a", in: window)) && !capture.consumes(key(51, "\u{7F}", in: window)))
        try #require(window.firstResponder as? NSTextView).insertText("取", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect((name == "查找" ? sidebar.query : model.query) == "取" && hotkeys.bindings == ["demo.read": HotkeyBinding(r)] && keys.combos == [r])
        // 焦点本来就在查找框里时，照样能录。
        model.begin("demo.read")
        #expect(capture.consumes(key(17, "t", [.control, .command], in: window)) && capture.consumes(key(17, "t", [.control, .command], .keyUp, in: window)))
        #expect(hotkeys.bindings["demo.read"]?.combo == KeyCombo(17, [.control, .command]) && model.recording == nil)
    }

    /// 以后并进「查找」的功能，次序编得再靠前也排在「搜索」后面。
    @Test func 查找一组里搜索总在最前_其余按次序() {
        func plugin(_ id: PluginID, _ actions: ActionDescriptor...) -> PluginManifest {
            PluginManifest(id: id, title: id.rawValue, components: [ComponentManifest(id: ComponentID(rawValue: "\(id.rawValue).x"), title: "", enabledByDefault: true, actions: actions)])
        }
        let catalog = Catalog(host: HostComponent.manifest, plugins: [
            plugin("clipboard", ActionDescriptor(id: "clipboard.x.open", title: "剪贴板历史", placement: .init(.more, 20))),
            plugin("search", ActionDescriptor(id: "search.x.files", title: "文件", placement: .init(.more, 2)), ActionDescriptor(id: "search.x.apps", title: "应用", placement: .init(.more, 1))),
            plugin("shortcuts", ActionDescriptor(id: "shortcuts.x.all", title: "全部快捷键", placement: .init(.primary, 0))),
        ])
        let capabilities = CapabilityRegistry(), host = StubRuntime([], capabilities: capabilities, ledger: Ledger())
        let center = CommandRouter(catalog: catalog, capabilities: capabilities, host: host, permissions: NoPermissions(), isTargetCurrent: { _ in false })
        let model = ShortcutModel(hotkeys: HotkeyCenter(center: center, registrar: FakeKeys(), bindings: [:]), center: center, isRecovering: false) { false }
        model.start()
        #expect(model.categories.map(\.title) == ["查找", "其他"])
        #expect(model.categories.map { $0.rows.map(\.title) } == [["搜索", "全部快捷键", "应用", "文件", "剪贴板历史"], ["设置…", "管理功能…"]])
    }

    @Test func 窗口没有键盘时开始录入_先让它拿到键盘() {
        var activated = 0
        let recorder = model.recorder, first = KeyCaptureView(recorder: recorder) { activated += 1 }, second = KeyCaptureView(recorder: recorder) { activated += 1 }
        let window = UnseenWindow(NSView())
        window.contentView?.addSubview(first)
        model.begin("demo.read")
        #expect(activated == 1 && window.fronted == 1 && model.recording == "demo.read")
        window.hasKeyboard = true
        model.begin("demo.read"); #expect(activated == 1 && window.fronted == 1)
        // 换页时新页的视图先进来，旧页的后离开。
        window.hasKeyboard = false
        window.contentView?.addSubview(second); first.removeFromSuperview()
        model.begin("demo.read"); #expect(activated == 2 && window.fronted == 2)
        second.removeFromSuperview()
        #expect(model.recording == nil && keys.combos == [r])
    }
}

@MainActor @Suite(.serialized, .ownsScreen) final class 快捷键设置 {
    let shell = RecordingShell(), defaults = UserDefaults.fresh, folder = temporaryFolder(), desk = FakeDesk()
    private let keys = FakeKeys()
    private var settings: PopdoSettingsWindow?
    let j = KeyCombo(38, [.control, .command]), r = KeyCombo(15, [.control, .command]), t = KeyCombo(17, [.control, .command]), free = KeyCombo(5, [.control, .option, .command])
    init() { Translator.performed = []; Translator.controls = [] }
    isolated deinit { try? FileManager.default.removeItem(at: folder) }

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
        return Dictionary(menu.item.menu!.entries.compactMap { item in item.badge?.stringValue.map { (item.title, $0) } }, uniquingKeysWith: { first, _ in first })
    }
    func hints(_ app: Composition) -> [String: String] {
        var found: [String: String] = [:]
        CommandSource(center: app.center, shortcut: app.shortcut).rows("").forEach { found[$0.title] = $0.shortcut }
        return found
    }
    func present(_ app: Composition, _ page: String = "hotkeys") async throws -> NSWindow {
        let settings = app.makeSettings(autosaveName: "")
        self.settings = settings
        settings.present(page)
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

    @Test func 改绑后菜单_搜索_功能页与快捷键页同步更新() async throws {
        let app = try launch(["host.search": j, "demo.read": r])
        #expect(badges(app) == ["搜索": "⌃⌘J", "取字": "⌃⌘R"] && hints(app) == ["取字": "⌃⌘R"])
        // 功能页与快捷键页都在 body 里读这一行，变化时由系统通知它们重画；菜单里的键也读得到变化。
        var hint = 0, row = 0
        withObservationTracking { _ = app.shortcut("demo.read") } onChange: { MainActor.assumeIsolated { hint += 1 } }
        withObservationTracking { _ = app.shortcuts.row("demo.read") } onChange: { MainActor.assumeIsolated { row += 1 } }
        try app.hotkeys.bind("demo.read", to: HotkeyBinding(free))
        #expect(hint == 1 && row == 1 && app.shortcut("demo.read") == free && app.shortcuts.row("demo.read")?.binding?.combo == free)
        #expect(badges(app) == ["搜索": "⌃⌘J", "取字": "⌃⌥⌘G"] && hints(app) == ["取字": "⌃⌥⌘G"] && keys.combos == [j, free])
        app.shortcuts.clear("demo.read")
        #expect(badges(app) == ["搜索": "⌃⌘J"] && hints(app).isEmpty && app.shortcuts.row("demo.read")?.binding == nil)
        #expect(app.center.availability(of: "demo.read", kind: .empty, from: .menu) == nil)            // 清除后菜单照常可用
        #expect(try launch().hotkeys.bindings.keys.sorted() == ["host.search"])                         // 重启后也是清除的
    }

    @Test func 关掉识字_截图翻译的键释放_文字翻译照常_重新打开遇冲突有提示() async throws {
        let app = try launch(["demo.shot": t, "demo.words": free]), model = app.shortcuts
        try await app.runtime.disable(["demo.reader"])
        #expect(keys.combos == [free] && badges(app) == ["文字翻译": "⌃⌥⌘G"] && app.shortcut("demo.shot") == nil)
        #expect(model.row("demo.shot")?.status == .paused("需要 OCR", enable: "demo.reader") && model.row("demo.shot")?.binding?.combo == t)
        #expect(model.row("demo.read")?.status == .paused("OCR 未开启", enable: "demo.reader"))      // 与「没有绑定」分得开
        keys.press(free); #expect(await eventually { Translator.performed == ["demo.words"] })

        keys.occupied = [t]                                                                             // 停用期间被别的应用拿走
        try app.runtime.enable(["demo.reader"])
        #expect(model.row("demo.shot")?.status == .conflicted("已被占用") && keys.combos == [free])
        #expect(app.shortcut("demo.shot") == nil && app.center.availability(of: "demo.shot", kind: .empty, from: .menu) == nil)
        model.retry("demo.shot"); #expect(model.notice?.isFault == true && model.row("demo.shot")?.status != .active)
        keys.occupied = []
        app.center.changes.send(); #expect(keys.combos == [free])                                       // 不自己反复抢
        model.retry("demo.shot"); #expect(keys.combos == [t, free] && model.row("demo.shot")?.status == .active)
    }

    @Test func 改绑失败时如实说明原键现在怎样() async throws {
        let app = try launch(["demo.shot": t]), model = app.shortcuts, taken = KeyCombo(11, [.control, .option, .command])
        /// 界面上的短原因；旁白的整句在 `notice` 里。
        func fail(_ combo: KeyCombo) -> String? { model.begin("demo.shot"); model.recorder.press(combo); model.recorder.release(); return model.recorder.failure?.reason }
        keys.occupied = [taken]
        #expect(fail(taken) == "组合键不可用" && model.recorder.failure?.combo == taken && model.row("demo.shot")?.binding?.combo == t)
        #expect(model.notice?.text == "Control Option Command B 没有设成，组合键不可用。仍使用原来的 Control Command T" && model.notice?.isFault == true)
        #expect(model.recording != nil && keys.combos.isEmpty)                                          // 还在录入，取消后就恢复
        model.recorder.cancel(); #expect(keys.combos == [t] && model.recorder.failure == nil)
        #expect(fail(KeyCombo(13, .command)) == "「设置与编辑窗口」的固定按键" && model.notice?.text.hasSuffix("仍使用原来的 Control Command T") == true)
        model.recorder.cancel()
        try await app.runtime.disable(["demo.reader"])
        #expect(fail(KeyCombo(13, .command)) != nil && model.notice?.text.hasSuffix("保留原来的 Control Command T") == true)   // 功能没开，键本来就不在
        model.recorder.cancel()
        keys.occupied = [taken, t]
        try app.runtime.enable(["demo.reader"])
        #expect(fail(taken) == "组合键不可用" && model.notice?.text.hasSuffix("原来的 Control Command T 也没有生效") == true)
        model.recorder.cancel(); #expect(keys.combos.isEmpty && model.row("demo.shot")?.status == .conflicted("已被占用"))
        keys.occupied = [taken]                                                                         // 这次原键又能用了
        #expect(fail(taken) != nil && model.notice?.text.hasSuffix("仍使用原来的 Control Command T") == true)
        model.recorder.cancel(); #expect(keys.combos == [t])
    }

    @Test func 失效的键说清是谁占着() throws {
        keys.reserved = [t]; keys.occupied = [j]
        let app = try launch(["host.search": j, "demo.shot": t, "demo.read": KeyCombo(13, .command)]), model = app.shortcuts
        app.useSystemKeys(); model.stop(); model.start()                                                 // 原因出自快捷键目录，这里的登记表里没有它
        #expect(model.row("host.search")?.status == .conflicted("已被占用") && model.row("demo.shot")?.status == .conflicted("系统快捷键在用"))
        #expect(model.row("demo.read")?.status == .conflicted("「设置与编辑窗口」的固定按键"))               // 后来新增的固定按键，不能说成系统
        model.retry("host.search"); #expect(model.recorder.failure == nil && model.notice?.isFault == true)  // 键帽照常，不描红
        keys.occupied = []; model.retry("host.search"); #expect(model.row("host.search")?.status == .active)
    }

    @Test func 停用整个插件_全部入口与键一起消失_宿主的键还在() async throws {
        let app = try launch(["host.search": j, "demo.read": r, "demo.words": free])
        await app.pluginCenter.setPlugin("demo", on: false)
        #expect(keys.combos == [j] && badges(app) == ["搜索": "⌃⌘J"])
        await app.pluginCenter.setPlugin("demo", on: true)
        #expect(keys.combos == [j, r, free])
        for combo in keys.combos { keys.unregister(combo) }
        let safe = try launch(recovering: true)
        #expect(keys.combos == [j] && safe.shortcuts.row("demo.read")?.status == .paused(nil, enable: nil) && safe.shortcuts.row("demo.read")?.binding != nil)
    }

    @Test func 设置损坏_从空白开始并提示_重置后两处提示都消失() async throws {
        try PreferenceVault(defaults: defaults).preferences("host.hotkeys", version: 9).save("新版格式")
        let original = defaults.data(forKey: "preferences.host.hotkeys")
        let app = try launch(), window = try await present(app); defer { window.close() }
        #expect(keys.combos.isEmpty && app.pluginCenter.damagedHostItems == ["host.hotkeys"])
        try app.hotkeys.bind("host.search", to: HotkeyBinding(j))
        #expect(app.shortcuts.isDamaged && defaults.data(forKey: "preferences-backup.host.hotkeys") == original)    // 改了新的，旧数据仍在
        app.shortcuts.resetDamaged()                                                                    // 警告条上的「去处理」
        try await click("重置", in: "快捷键设置")
        #expect(await eventually { !app.shortcuts.isDamaged })
        #expect(app.pluginCenter.damagedHostItems.isEmpty && !app.vault.hasBackup("host.hotkeys") && saved?["host.search"]?.combo == j && keys.combos == [j])
    }

    /// 真的向系统注册，用几乎没人会用的组合。按下由测试发出系统同款事件，没有经过真实键盘。
    @Test func 接上真实的系统注册_按下即打开搜索_清除后组合放开() async throws {
        let other = CarbonHotkeys(), hyper: KeyCombo.Modifiers = [.control, .option, .shift, .command]
        // 用户或别的工作区可能占着其中几个，挑没被占的。
        let combo = try #require([105, 80, 90, 107, 113].map { KeyCombo($0, hyper) }.first { (try? other.register($0) { _ in }) != nil })
        other.unregister(combo)
        try save(["host.search": HotkeyBinding(combo)])
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus, registrar: CarbonHotkeys())
        #expect(app.hotkeys.state(of: "host.search") == .active)
        #expect(throws: HotkeyRejection.occupied) { try other.register(combo) { _ in } }
        for kind in [kEventHotKeyPressed, kEventHotKeyReleased] {
            var event: EventRef?, id = EventHotKeyID(signature: 0x5050_444F, id: 1)       // 'PPDO'，这份注册的第一个编号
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
        #expect(window.isVisible && model.recording == "demo.read" && model.recorder.failure?.reason == "「设置与编辑窗口」的固定按键")
        press(38, "j", [.control, .command], in: window)
        #expect(model.recording == "demo.read" && model.recorder.failure?.reason == "「搜索」在用" && app.center.sessions.isEmpty && shell.calls.isEmpty)
        press(0, "a", in: window); press(0, "A", .shift, in: window)
        #expect(model.recording != nil && model.recorder.failure?.reason == "要带 ⌃、⌥ 或 ⌘" && app.hotkeys.bindings["demo.read"] == nil)
        press(15, "r", [.control, .command], in: window)
        #expect(model.recording == nil && keys.combos == [j, free, r] && Translator.performed.isEmpty && app.center.sessions.isEmpty)
        #expect(saved?["demo.read"]?.combo == r && model.notice?.isFault == false && model.recorder.failure == nil)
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
        model.begin("host.search"); settings?.present("demo")                                       // 录入时换到别的设置页
        #expect(await eventually { model.recording == nil } && model.isWatching && keys.combos == [j])
        settings?.present("hotkeys")
        model.begin("host.search"); window.close()                                                  // 关窗时还在录入
        #expect(await eventually { model.recording == nil && !model.isWatching } && keys.combos == [j])
    }

    @Test func 只用键盘_选中_回车录入_删除清除_CmdF查找() async throws {
        let app = try launch(["demo.read": r]), model = app.shortcuts
        let window = try await present(app); defer { window.close() }
        // 焦点一开始在侧栏；⌘F 到页内查找框，再按下箭头就进列表，停在第一行。到头停住。
        try #require(await eventually { window.firstResponder is NSTableView })
        press(3, "f", .command, in: window)
        try #require(await eventually { (window.firstResponder as? NSTextView)?.delegate is NSSearchField })
        press(125, "\u{F701}", in: window)
        try #require(await eventually { model.selection == "host.search" && !(window.firstResponder is NSText) })
        #expect(await eventually { press(125, "\u{F701}", in: window); return model.selection == "host.plugins" })
        #expect(await eventually { press(126, "\u{F700}", in: window); return model.selection == "host.search" })
        press(125, "\u{F701}", in: window); #expect(await eventually { model.selection == "demo.read" })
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
        press(125, "\u{F701}", in: window)
        #expect(await eventually { !(window.firstResponder is NSText) && app.shortcuts.selection == "demo.shot" })   // 焦点到列表，停在第一条结果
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

    /// 建议键只在首次打开的窗里推荐，设置里不再催。
    @Test func 首次设置里先列出再生效_已设的键不变() throws {
        let app = try launch(["demo.read": free])
        app.firstRun.present()
        let model = try #require(app.firstRun.model)
        #expect(model.rows.map(\.id) == ["host.search", "demo.read", "demo.shot"] && model.rows.map { model.drafts[$0.id]?.combo } == [j, free, t])
        #expect(keys.combos == [free])                                                                  // 只是列出
        app.firstRun.start()
        #expect(app.firstRun.window == nil && keys.combos == [free, j, t] && badges(app)["截图翻译"] == "⌃⌘T")
    }

    @Test func 用不了的建议键_在那一行说明() throws {
        keys.reserved = [t]; keys.occupied = [j]
        let app = try launch(), model = app.shortcuts
        #expect(model.row("demo.shot")?.blocked == "建议键 ⌃⌘T：组合键不可用" && model.row("demo.read")?.blocked == nil)
        #expect(model.row("host.search")?.blocked == nil)                                               // 别的应用占着的，注册时才知道
        model.restore("host.search")
        #expect(model.notice?.isFault == true && keys.combos.isEmpty && model.row("host.search")?.blocked == "建议键 ⌃⌘J：组合键不可用")
        app.center.changes.send(); #expect(model.row("host.search")?.blocked != nil)
        // 别的应用放开后：直接恢复能用。关掉窗口再开也不再记着。
        keys.occupied = []
        model.restore("host.search"); #expect(keys.combos == [j] && model.row("host.search")?.blocked == nil)
        model.clear("host.search"); #expect(model.row("host.search")?.blocked == nil)
        keys.occupied = [j]
        model.restore("host.search"); #expect(model.row("host.search")?.blocked != nil)
        model.stop(); model.start(); #expect(model.row("host.search")?.blocked == nil)
        // 建议键已给了别的动作，让出来后又可以用。
        try app.hotkeys.bind("demo.words", to: HotkeyBinding(r))
        #expect(model.row("demo.read")?.blocked?.contains("「文字翻译」") == true)
        model.clear("demo.words"); #expect(model.row("demo.read")?.blocked == nil)
    }

    @Test func 按功能恢复默认_一项冲突只留那一项() throws {
        let app = try launch(["host.search": j, "demo.read": free, "demo.shot": KeyCombo(1, [.control, .option]), "demo.words": KeyCombo(2, [.control, .option])])
        let model = app.shortcuts, group = try #require(model.groups.first { $0.id == "demo" })
        keys.occupied = [t]
        model.previewDefaults(of: group)
        #expect(Set(try #require(model.batch).items.map(\.id)) == ["demo.read", "demo.shot", "demo.words"] && model.batch?.items.allSatisfy { $0.failure == nil } == true)
        model.confirmBatch()
        let batch = try #require(model.batch)
        #expect(batch.isDone && batch.title == "1 项没有恢复" && batch.items.filter { $0.failure != nil }.map(\.id) == ["demo.shot"])
        #expect(app.hotkeys.bindings.mapValues(\.combo) == ["host.search": j, "demo.read": r, "demo.shot": KeyCombo(1, [.control, .option])])
        #expect(keys.combos == [j, r, KeyCombo(1, [.control, .option])] && badges(app) == ["搜索": "⌃⌘J", "取字": "⌃⌘R", "截图翻译": "⌃⌥S"])
        #expect(try launch().hotkeys.bindings == app.hotkeys.bindings)
        // 预览就能看出来的冲突，写在那一项上。
        try app.hotkeys.bind("host.search", to: HotkeyBinding(free)); try app.hotkeys.bind("demo.words", to: HotkeyBinding(j))
        model.previewDefaults(of: try #require(model.groups.first { $0.id == "host" }))
        #expect(model.batch?.items.first?.failure == "「文字翻译」在用" && model.batch?.count == 0)
    }

    @Test func 按名称_功能_组合键查找() throws {
        let app = try launch(["host.search": j, "demo.read": free]), model = app.shortcuts
        func found(_ query: String) -> [ActionID] { model.query = query; return model.visibleGroups.flatMap(\.rows).map(\.id) + model.visibleFixed.flatMap(\.rows).map(\.id) }
        #expect(found("取字") == ["demo.read"] && found("OCR") == ["demo.read"] && found("文字").count >= 4)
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
        #expect(found("方向键").isSuperset(of: ["host.search.up", "demo.words"]) && found("ctrl opt left") == ["demo.words"])
        for (code, names) in [(48, ["tab", "⇥"]), (49, ["空格", "space"]), (51, ["删除", "退格", "delete", "backspace"]), (116, ["page up", "上翻页"]), (83, ["小键盘 1"]), (96, ["f5"])] as [(UInt16, [String])] {
            for name in names { #expect(KeyCombo(code, .control).matches("ctrl+" + name) && KeyCombo(code).matches(name), "\(name)") }
        }
        #expect(found("cmd+esc").isEmpty && !KeyCombo(38).matches("j"))
    }

    @Test func 固定键只读列出_不能绑成全局键_失效记录可清除() throws {
        let app = try launch(["demo.old": r, "host.search": j]), model = app.shortcuts
        #expect(model.fixed.map(\.title) == ["搜索", "翻译"] && model.fixed[0].rows.flatMap(\.combos).map(\.displayText) == ["↑", "↓", "⏎", "⌘K", "Esc", "Tab", "⇧Tab", "⌘↓", "⌘↑", "⌘F"])
        #expect(model.row("demo.close") == nil && model.row("host.search.run") == nil)
        #expect(throws: BindFailure.fixedKey("demo.close")) { try app.hotkeys.bind("demo.read", to: HotkeyBinding(KeyCombo(2, [.option, .command]))) }
        #expect(throws: BindFailure.fixedKey("host.window.paste")) { try app.hotkeys.bind("demo.read", to: HotkeyBinding(KeyCombo(9, .command))) }
        #expect(model.orphans == [OrphanShortcut(id: "demo.old", combo: r)] && keys.combos == [j])
        model.clear("demo.old"); #expect(model.orphans.isEmpty && app.hotkeys.bindings.keys.sorted() == ["host.search"])
    }

    @Test func 主菜单里的标准按键都登记为固定键() throws {
        let fixed = Set(try launch().center.catalog.actions.filter { $0.scope == .appWindow }.compactMap(\.suggestedKey?.displayText))
        for item in MainMenu.make().items.flatMap({ $0.submenu?.items ?? [] }) {
            let isShifted = item.keyEquivalent != item.keyEquivalent.lowercased()
            #expect(fixed.contains((isShifted ? "⇧⌘" : "⌘") + item.keyEquivalent.uppercased()), "\(item.title)")
        }
    }

    @Test func 去开启跳到那个功能的页_换页时两个模型都不停_关窗才停() async throws {
        let app = try launch(), window = try await present(app), settings = try #require(settings); defer { window.close() }
        app.shortcuts.openFeature("demo.reader")
        #expect(settings.model.current?.id == "demo" && settings.model.selection == .page("demo"))
        for page in ["permissions", "hotkeys", "demo"] {
            try await Task.sleep(for: .milliseconds(100))                   // 上一次换页要等这一轮更新完，紧跟着再换，标题会漏掉一次
            settings.present(page)
            #expect(await eventually { window.title == settings.model.current?.title } && app.shortcuts.isWatching && app.pluginCenter.isWatching, "\(page)")
        }
        window.close()
        #expect(!app.shortcuts.isWatching && !app.pluginCenter.isWatching)
    }

    /// 设置窗还没开过、已经开在别的页，两种都要滚到，键盘也要从侧栏过来。
    @Test func 定位后那一行滚到看得见_键盘在列表上() async throws {
        let app = try real(), model = app.shortcuts, settings = app.makeSettings(autosaveName: ""); defer { settings.window?.close() }
        func scroller(in view: NSView) -> NSScrollView? { (view as? NSScrollView).flatMap { $0.documentView is NSTableView ? nil : $0 } ?? view.subviews.lazy.compactMap(scroller).first }
        for page in [nil, "permissions"] {
            if let page { settings.present(page); try await Task.sleep(for: .milliseconds(100)) }
            settings.present("hotkeys"); model.reveal("host.plugins")                                    // 最后一行「管理功能…」
            let window = try #require(settings.window)
            #expect(await eventually { window.isKeyWindow && model.revealed == nil && (scroller(in: window.contentView!)?.contentView.bounds.minY ?? 0) > 100 }, "\(page ?? "第一次打开")")
            try await Task.sleep(for: .milliseconds(200))
            #expect(!(window.firstResponder is NSTableView) && !(window.firstResponder is NSText) && window.firstResponder !== window)
            #expect(model.selection == "host.plugins" && model.recording == nil)
            press(126, "\u{F700}", in: window)
            #expect(await eventually { model.selection == "host.settings" })                             // 方向键接着在列表里走
        }
    }

    /// 真的图标占着菜单栏，所以放在这里。
    @Test func 有冲突时菜单栏图标不变() async throws {
        keys.occupied = [j]
        let app = try launch(["host.search": j]), model = app.shortcuts, menu = StatusMenu(center: app.center, shortcut: app.shortcut, runtime: app.runtime, vault: app.vault); defer { menu.remove() }
        func isPlain() -> Bool { menu.item.button?.image?.isTemplate == true && menu.item.button?.accessibilityLabel() == "Popdo 菜单" }
        #expect(model.hasConflict && isPlain())
        try await app.runtime.disable(["demo.reader"]); #expect(model.hasConflict && isPlain())
        keys.occupied = []; model.retry("host.search"); menu.refreshIcon()
        #expect(!model.hasConflict && isPlain())
    }

    @Test func CmdF停在快捷键页归页内查找_别的页归侧栏() async throws {
        let app = try launch(), window = try await present(app), model = try #require(settings).model; defer { window.close() }
        try #require(await eventually { window.firstResponder is NSTableView })
        press(3, "f", .command, in: window)
        #expect(await eventually { (window.firstResponder as? NSTextView)?.delegate is NSSearchField } && model.findRequests == 0)
        for (page, count) in [("demo", 1), ("permissions", 2)] {
            settings?.present(page)
            #expect(await eventually { window.title == model.current?.title && window.firstResponder is NSTableView })
            try await Task.sleep(for: .milliseconds(100))                   // 上一页刚换掉，它的 ⌘F 要等这一轮更新完才撤
            press(3, "f", .command, in: window)
            #expect(await eventually { ((window.firstResponder as? NSTextView)?.delegate as? NSTextField)?.accessibilityLabel() == "查找" } && model.findRequests == count, "\(page)")
        }
    }

    /// 不等窗口拿到键盘，别的应用占着前台时也能跑完。
    @Test func 恢复默认的面板开着时换页_面板收起_回来不再弹出() async throws {
        let app = try launch(["demo.read": free]), model = app.shortcuts, settings = app.makeSettings(autosaveName: "")
        settings.present("hotkeys")
        let window = try #require(settings.window); defer { window.close() }
        model.previewDefaults()
        try #require(await eventually { window.attachedSheet != nil })
        settings.present("features")                                                                    // 菜单里的「管理功能…」
        #expect(await eventually { window.attachedSheet == nil && model.batch == nil } && model.isWatching)
        settings.present("hotkeys")
        #expect(await eventually { window.title == "快捷键" })
        try await Task.sleep(for: .milliseconds(300))
        #expect(window.attachedSheet == nil && model.batch == nil && app.hotkeys.bindings["demo.read"]?.combo == free)
    }

    @Test func 被查找词藏起来的行_键盘不会动它() throws {
        let app = try launch(["host.search": j]), model = app.shortcuts
        model.query = "取字"
        model.begin("demo.shot"); model.recorder.press(free); model.recorder.release()                  // 在功能页录入
        #expect(app.hotkeys.bindings["demo.shot"]?.combo == free && model.selection == "demo.shot" && model.target == nil)
        model.moveSelection(0); #expect(model.target == "demo.read")
        model.query = "⌃⌘J"; model.selection = "host.search"; #expect(model.target == "host.search")
        model.clear("host.search"); #expect(model.selection == "host.search" && model.target == nil)     // 按组合键查找，清掉后那一行就不在了
        model.query = ""; model.selection = "demo.shot"; #expect(model.target == "demo.shot")
    }

    @Test func 功能页录过的键被查找词藏着_回来按删除和回车都不碰它() async throws {
        let app = try launch(), model = app.shortcuts, window = try await present(app); defer { window.close() }
        model.query = "取字"
        settings?.present("demo")
        #expect(await eventually { window.title == "文字" })
        model.begin("demo.shot"); model.recorder.press(free); model.recorder.release()
        settings?.present("hotkeys")
        #expect(await eventually { window.title == "快捷键" && window.firstResponder is NSTableView } && model.selection == "demo.shot")
        try await Task.sleep(for: .milliseconds(100))                       // 上一页刚换掉，窗口级的 ⌘F 要等这一轮更新完才撤
        press(3, "f", .command, in: window)
        try #require(await eventually { (window.firstResponder as? NSTextView)?.delegate is NSSearchField })
        press(125, "\u{F701}", in: window)
        #expect(await eventually { model.selection == "demo.read" && !(window.firstResponder is NSText) })   // 停在看得见的第一行
        model.selection = "demo.shot"                                                                   // 列表已有焦点时又录了一次
        try await Task.sleep(for: .milliseconds(60))
        press(51, "\u{7F}", in: window); press(36, "\r", in: window)
        try await Task.sleep(for: .milliseconds(100))
        #expect(app.hotkeys.bindings.mapValues(\.combo) == ["demo.shot": free] && model.recording == nil)
    }

    // MARK: 键帽控件。没有绑定的调用方，如首次打开窗口，只记草稿。

    @Test func 控件只交出录到的组合_调用方不绑定就什么都不变() async throws {
        let app = try launch(["demo.read": r]), recorder = KeyRecorder()
        var draft: [ActionID: KeyCombo] = [:], isSuspended = false
        recorder.onRecording = { isSuspended = $0 != nil }
        recorder.record = { id, combo in
            if combo == self.t { return "组合键不可用" }
            draft[id] = combo
            return nil
        }
        recorder.clear = { draft[$0] = nil }
        let window = host(HStack { KeyField(title: "取字", id: "demo.read", binding: HotkeyBinding(r), recorder: recorder, menu: []) }.background { KeyCapture(recorder: recorder) })
        defer { window.close() }
        // 窗口拿到键盘时，按键监听可能还没装上。
        func isCapturing(_ view: NSView) -> Bool { view is KeyCaptureView || view.subviews.contains(where: isCapturing) }
        #expect(await eventually { window.isKeyWindow && isCapturing(window.contentView!) })
        recorder.begin("demo.read", "取字"); #expect(isSuspended)
        press(17, "t", [.control, .command], in: window)
        #expect(recorder.failure == .init(id: "demo.read", combo: t, reason: "组合键不可用") && recorder.recording != nil && draft.isEmpty)
        press(5, "g", [.control, .option, .command], in: window)
        #expect(draft == ["demo.read": free] && recorder.recording == nil && recorder.failure == nil && !isSuspended)
        #expect(app.hotkeys.bindings.mapValues(\.combo) == ["demo.read": r] && keys.combos == [r] && saved?["demo.read"]?.combo == r)
        recorder.begin("demo.read", "取字"); press(51, "\u{8}", in: window)
        #expect(draft.isEmpty && recorder.recording == nil && app.hotkeys.bindings["demo.read"]?.combo == r && keys.combos == [r])
    }

    @Test func 点加号直接录入_点键帽弹菜单_功能关着没绑定时没有加号() async throws {
        let recorder = KeyRecorder(), opened = MenuCloser()
        NotificationCenter.default.addObserver(opened, selector: #selector(MenuCloser.began), name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { NotificationCenter.default.removeObserver(opened) }
        func field(_ binding: HotkeyBinding?, isPaused: Bool = false) -> some View {
            KeyField(title: "取字", id: "demo.read", binding: binding, recorder: recorder,
                     menu: [[.record("demo.read", "取字", isBound: true, in: recorder)], [KeyCommand(title: "清除", symbol: "xmark") {}]], isPaused: isPaused)
        }
        #expect(NSHostingView(rootView: HStack { field(nil, isPaused: true) }).fittingSize.width == 0)
        #expect(NSHostingView(rootView: HStack { field(HotkeyBinding(r), isPaused: true) }).fittingSize.width > 0)
        let empty = host(field(nil).padding(20)); defer { empty.close() }
        #expect(await eventually { empty.isKeyWindow })
        try await clickCenter(empty); #expect(await eventually { recorder.recording == "demo.read" } && opened.titles.isEmpty)
        recorder.cancel()
        let bound = host(field(HotkeyBinding(r)).padding(20)); defer { bound.close() }
        #expect(await eventually { bound.isKeyWindow })
        try await clickCenter(bound); #expect(await eventually { opened.titles == ["重新录入", "", "清除"] } && recorder.recording == nil)
    }
    /// 点下去时列表先得到焦点；那时如果跟着选中第一行、滚回顶部，松手就落了空。
    @Test func 没有选中行时滚到底点加号_列表不动_直接录入() async throws {
        let app = try real(), model = app.shortcuts, window = host(ShortcutsPage(model: model).frame(width: 636, height: 560)); defer { window.close() }
        func scroller(in view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(scroller).first }
        #expect(await eventually { window.isKeyWindow && scroller(in: window.contentView!)?.documentView.map { $0.frame.height > 560 } == true })
        let list = try #require(scroller(in: window.contentView!)), clip = list.contentView
        let bottom = list.documentView!.frame.height - clip.bounds.height
        clip.scroll(to: CGPoint(x: 0, y: bottom)); list.reflectScrolledClipView(clip)
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.selection == nil && clip.bounds.minY == bottom)
        // 「管理功能…」的「+」按名字找：它底下还有别的组，按离底多远点会点到「系统设置…」。
        let content = try #require(window.contentView), elements = Offstage(window).elements
        let plus = try #require(elements.first { $0.label == "「管理功能…」的快捷键" })
        let covering = elements.filter { $0.role == NSAccessibility.Role.button.rawValue && $0.frame.contains(CGPoint(x: plus.frame.midX, y: plus.frame.midY)) }
        let place = CGPoint(x: plus.frame.midX, y: content.bounds.height - plus.frame.midY)
        try #require(content.bounds.contains(place) && covering.map(\.label) == [plus.label])   // 看得见，落点上只有它这一个按钮
        try await post(clickAt: place, held: .milliseconds(80), in: window)
        #expect(await eventually { model.recording == "host.plugins" })
        try await Task.sleep(for: .milliseconds(200))
        #expect(clip.bounds.minY == bottom && model.selection == "host.plugins")
    }
    private func host(_ view: some View) -> NSWindow {
        let content = NSHostingView(rootView: view)   // 自己给尺寸：交给 NSHostingController 时，窗口显示后才有大小，点不中
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 200, y: 200), size: content.fittingSize), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = content
        NSApp.comeForward(); window.makeKeyAndOrderFront(nil)
        return window
    }
    private func clickCenter(_ window: NSWindow) async throws {
        let size = window.contentView!.bounds.size
        try await post(clickAt: CGPoint(x: size.width / 2, y: size.height / 2), in: window)
    }
    /// 排进队列而不是直接分发：菜单会停在自己的循环里等松手。
    private func post(clickAt point: CGPoint, held: Duration = .zero, in window: NSWindow) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            if type == .leftMouseDown, held > .zero { try await Task.sleep(for: held) }
        }
        try await Task.sleep(for: .milliseconds(100))   // 让主循环空下来取事件：`eventually` 问得太密，排队的点击轮不到
    }

    // MARK: 没录成时

    @Test func 没录成时显示刚按的组合_换行_Esc_离开后恢复原键() async throws {
        let app = try launch(["demo.read": r, "host.search": j]), model = app.shortcuts, window = try await present(app); defer { window.close() }
        func fail() {
            model.begin("demo.read"); press(38, "j", [.control, .command], in: window)
            #expect(model.recorder.failure == .init(id: "demo.read", combo: j, reason: "「搜索」在用"))
            #expect(model.row("demo.read")?.binding?.combo == r && app.hotkeys.bindings["demo.read"]?.combo == r && model.notice?.text.contains("仍使用原来的 Control Command R") == true)
        }
        func isBack() -> Bool { model.recorder.failure == nil && model.recording == nil && keys.combos == [r, j] && app.hotkeys.bindings["demo.read"]?.combo == r }
        fail(); press(53, "\u{1B}", in: window); #expect(isBack())
        fail(); model.moveSelection(1); #expect(isBack() && model.selection == "demo.shot")
        fail(); model.query = "取字"; #expect(isBack()); model.query = ""
        fail(); model.begin("demo.read"); #expect(model.recorder.failure == nil && model.recording == "demo.read"); model.recorder.cancel()   // 重新录入
        // 切走窗口只结束录入，红框还在；回来后按 Esc 收起。
        fail(); NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        #expect(model.recorder.failure != nil && model.recording == nil && keys.combos == [r, j])
        press(53, "\u{1B}", in: window); #expect(isBack() && window.isVisible)
        fail(); settings?.present("demo"); #expect(await eventually { isBack() })
    }

    @Test func 没录成后点进查找框_接着打字_原键不动() async throws {
        let app = try launch(["demo.read": r]), model = app.shortcuts, window = try await present(app); defer { window.close() }
        func field(in view: NSView) -> NSSearchField? { view as? NSSearchField ?? view.subviews.lazy.compactMap(field).first }
        let search = try #require(field(in: window.contentView!))
        model.begin("demo.read"); press(13, "w", .command, in: window)
        #expect(model.recorder.failure != nil && keys.combos.isEmpty)
        window.contentView!.layoutSubtreeIfNeeded()   // 窗口拿到键盘时页面可能还没排过版，那时算出的点在窗口外面
        let center = search.convert(CGPoint(x: search.bounds.midX, y: search.bounds.midY), to: nil)
        try #require(search.superview.map { window.contentView!.hitTest(center)?.isDescendant(of: $0) == true } == true)
        try await post(clickAt: center, in: window)
        #expect(await eventually { model.recording == nil && (window.firstResponder as? NSTextView)?.delegate is NSSearchField } && keys.combos == [r])
        press(38, "j", in: window); press(40, "k", in: window); #expect(await eventually { model.query == "jk" })
        press(51, "\u{7F}", in: window); #expect(await eventually { model.query == "j" })
        #expect(app.hotkeys.bindings["demo.read"]?.combo == r && keys.combos == [r])
    }

    @Test func 设置窗口在后面时从行菜单录入_窗口到前面来收按键() async throws {
        let app = try launch(), model = app.shortcuts, window = try await present(app); defer { window.close() }
        let other = host(Text("别的窗口").padding(20)); defer { other.close() }
        try #require(await eventually { other.isKeyWindow && !window.isKeyWindow })
        let row = try #require(model.row("demo.read"))
        try #require(model.menu(for: row).first?.first).run()
        #expect(await eventually { window.isKeyWindow } && model.recording == "demo.read")
        press(5, "g", [.control, .option, .command], in: window)
        #expect(app.hotkeys.bindings["demo.read"]?.combo == free && model.recording == nil && keys.combos == [free])
    }

    @Test func 恢复默认撞键时_原键不变_显示没收下的组合() throws {
        let app = try launch(["demo.read": free, "host.search": r]), model = app.shortcuts
        model.restore("demo.read")
        #expect(model.recorder.failure == .init(id: "demo.read", combo: r, reason: "「搜索」在用") && model.recording == nil && model.selection == "demo.read")
        #expect(app.hotkeys.bindings["demo.read"]?.combo == free && keys.combos == [free, r])
        model.selection = "demo.shot"; #expect(model.recorder.failure == nil)
    }

    // MARK: 分组、菜单、恢复默认

    /// 正式的登记，不是上面的假功能。
    private func real(_ saved: [ActionID: KeyCombo] = [:]) throws -> Composition {
        if !saved.isEmpty { try save(saved.mapValues { HotkeyBinding($0) }) }
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus, registrar: keys)
        app.useSystemKeys()
        app.shortcuts.start()
        return app
    }

    @Test func 键帽菜单随状态增减() async throws {
        keys.occupied = [t]
        let app = try launch(["demo.shot": t, "demo.talk": free]), model = app.shortcuts
        func menu(_ id: ActionID) throws -> [[KeyCommand]] { model.menu(for: try #require(model.row(id))) }
        func titles(_ id: ActionID) throws -> [[String]] { try menu(id).map { $0.map(\.title) } }
        #expect(try titles("demo.shot") == [["重新录入", "恢复默认", "重试"], ["清除"]])                      // 失效时多一项
        #expect(try titles("demo.talk") == [["重新录入", "恢复默认"], ["按一下", "按住"], ["清除"]])
        #expect(try menu("demo.talk")[1].map(\.isOn) == [true, false])
        try menu("demo.talk")[1][1].run(); #expect(app.hotkeys.bindings["demo.talk"] == HotkeyBinding(free, hold: true))
        // 没绑定的行也能单项恢复。
        #expect(try titles("demo.read") == [["录入", "恢复默认"], ["清除"]] && menu("demo.read").joined().map(\.isEnabled) == [true, true, false])
        try menu("demo.read")[0][1].run(); #expect(app.hotkeys.bindings["demo.read"]?.combo == r && keys.combos.contains(r))
        try menu("demo.read")[1][0].run(); #expect(app.hotkeys.bindings["demo.read"] == nil)
    }

    @Test func 全部恢复默认_按钮数字是能改的项数() throws {
        keys.reserved = [t]
        let app = try launch(["host.search": free, "demo.words": KeyCombo(2, [.control, .option]), "demo.shot": KeyCombo(1, [.control, .option])]), model = app.shortcuts
        model.previewDefaults()
        let batch = try #require(model.batch)
        #expect(batch.title == "恢复默认快捷键" && batch.count == 3)
        #expect(batch.items.map(\.id) == ["host.search", "demo.read", "demo.shot", "demo.words"] && batch.items.map(\.new) == [j, r, t, nil])
        #expect(batch.items.map(\.failure) == [nil, nil, "组合键不可用", nil])
        model.confirmBatch()
        #expect(model.batch?.isDone == true && model.batch?.title == "1 项没有恢复" && model.batch?.items.filter { $0.failure != nil }.map(\.id) == ["demo.shot"])
        #expect(app.hotkeys.bindings.mapValues(\.combo) == ["host.search": j, "demo.read": r, "demo.shot": KeyCombo(1, [.control, .option])])
        model.batch = nil; model.previewDefaults(); #expect(model.batch?.count == 0)                    // 只剩改不了的那一项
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

/// 只读模型，不显示窗口。
@MainActor @Suite final class 快捷键分组 {
    private let folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func launch(_ registrations: [Registration], _ headers: [PluginManifest] = Composition.pluginHeaders, keys: FakeKeys = FakeKeys()) -> Composition {
        let app = Composition(shell: RecordingShell(), defaults: UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)!, dataFolder: folder, permissions: NoPermissions(),
                              focus: FakeDesk().focus, registrar: keys, registrations: registrations, plugins: Composition.plugins(from: headers, registrations))
        app.shortcuts.start()
        return app
    }
    private func bindable(_ app: Composition) -> [ActionID] { app.center.catalog.actions.filter(app.hotkeys.isBindable).map(\.id).sorted() }

    @Test func 按类别分组_恢复按功能_可改绑的动作一个不少() {
        let app = launch(Composition.registrations(only: "capture", "clipboard")), model = app.shortcuts
        #expect(model.groups.map(\.title) == ["Popdo", "截图", "剪贴板"] && bindable(app).count == 22)
        for groups in [model.categories, model.groups] { #expect(groups.flatMap(\.rows).map(\.id).sorted() == bindable(app)) }
        #expect(model.categories.map(\.title) == ["查找", "图片", "其他"])
        #expect(model.categories.map { $0.rows.map(\.title) } == [
            ["搜索", "剪贴板历史", "暂停或继续记录"],
            ["区域截图", "窗口截图", "全屏截图", "3 秒后区域截图", "5 秒后区域截图", "长截图", "从剪贴板钉住", "隐藏全部贴图", "显示隐藏的贴图", "用键盘操作贴图", "取消鼠标穿透", "关闭全部贴图…", "显示或隐藏拖放架", "用键盘操作拖放架", "清空拖放架", "编辑剪贴板图片", "打开图片编辑…"],
            ["设置…", "管理功能…"],
        ])
        model.query = "截图"
        #expect(Set(model.visibleGroups.flatMap(\.rows).map(\.id)) == Set(model.groups[1].rows.map(\.id)))
    }

    /// 装进来的全部功能。以后加功能不用改这里。
    @Test func 正式的登记里动作一个不少_都归进规格的类别_输入功能名列得全() {
        let app = launch(Composition.registrations), model = app.shortcuts, titles = model.categories.map(\.title)
        #expect(titles == ["查找", "图片", "语言", "录制", "窗口", "鼠标", "其他"].filter(titles.contains))      // 「鼠标」是没有映射的功能，用自己的名字作组名
        for groups in [model.categories, model.groups] { #expect(groups.flatMap(\.rows).map(\.id).sorted() == bindable(app)) }
        for group in model.groups where group.id != "host" {
            model.query = group.title                                                                    // 名称里恰好有这个词的别家动作也会在，如「截图 OCR」
            #expect(Set(model.visibleGroups.flatMap(\.rows).map(\.id)).isSuperset(of: group.rows.map(\.id)), "\(group.title)")
        }
    }

    @Test func 没有映射的功能用功能名作组名_排在其他之前() {
        let app = launch([Registration(plugin: "demo", components: [Reader.self, Translator.self])], [PluginManifest(id: "demo", title: "文字", symbol: "text.viewfinder", components: [])])
        #expect(app.shortcuts.categories.map(\.title) == ["查找", "文字", "其他"])
    }

    /// 组名会翻译，编号不会；功能自己的编号、名称与类别相同也不混。
    @Test func 类别按代号认_同名同号的功能不混进去() {
        #expect(ActionCategory.allCases.map(\.rawValue) == ["find", "image", "language", "record", "window", "other"])
        #expect(ActionCategory.allCases.map(\.title) == ["查找", "图片", "语言", "录制", "窗口", "其他"])
        let registrations = Composition.registrations(only: "capture") + [Registration(plugin: "image", components: [Reader.self, Translator.self])]
        let model = launch(registrations, Composition.pluginHeaders + [PluginManifest(id: "image", title: "图片", components: [])]).shortcuts
        #expect(model.categories.map(\.title) == ["查找", "图片", "图片", "其他"] && Set(model.categories.map(\.id)).count == 4)
        #expect(model.categories.map { group in group.rows.contains { $0.id == "demo.read" } } == [false, false, true, false])
    }

    /// 这一批里每行的名称一样宽，后面几列才对得齐；中文的短名照画板的 96。
    @Test func 恢复默认的名称一列照最长的定宽() {
        func item(_ title: String, _ failure: String? = nil, old: KeyCombo? = nil) -> ShortcutBatch.Item {
            .init(id: ActionID(rawValue: title), title: title, symbol: "", old: old, new: KeyCombo(17, [.control, .command]), failure: failure)
        }
        let longest = "Capture Area in 3 Seconds", needed = textWidth(longest, .systemFont(ofSize: 13))
        #expect(ShortcutBatchView.nameWidth([item("搜索"), item("区域截图")]) == 96 && ShortcutBatchView.nameWidth([]) == 96)
        #expect(needed > 96 && ShortcutBatchView.nameWidth([item("Search"), item(longest)]) == needed)
        // 有一行写着「被占用，保留原键」时让出地方，名称折行；画出来的整行仍在 432 以内（窗宽 500，两边各 34）。
        let full = longest + " and Copy It to the Clipboard"
        let items = [item("Search", "Taken", old: KeyCombo(17, [.control, .option, .shift, .command])), item(full)], tight = ShortcutBatchView.nameWidth(items)
        #expect(tight > 96 && tight < textWidth(full, .systemFont(ofSize: 13)))
        let page = Offstage(ShortcutBatchView(model: launch([]).shortcuts, batch: ShortcutBatch(kind: .defaults, changes: [:], items: items)), width: 500)
        let rows = page.elements.filter { row in items.contains { row.label?.hasPrefix($0.title) == true } }.map(\.frame)
        #expect(rows.count == 2 && rows.allSatisfy { $0.minX > 33.5 && $0.maxX < 466.5 }, "\(rows)")
    }
    /// 面板上真的那个按钮：字里写着能改几项，一项都改不了就按不动。
    @Test func 恢复默认的按钮写着数目_能改零项时按不动() throws {
        let keys = FakeKeys(); keys.reserved = [KeyCombo(17, [.control, .command])]      // 「截图翻译」的建议键，系统不给
        let app = launch([Registration(plugin: "demo", components: [Reader.self, Translator.self])], [PluginManifest(id: "demo", title: "文字", symbol: "text.viewfinder", components: [])], keys: keys)
        let model = app.shortcuts
        var pages: [Offstage] = []
        func button() throws -> Offstage.Element {
            let page = Offstage(ShortcutBatchView(model: model, batch: try #require(model.batch)), width: 500)
            pages.append(page)
            return try #require(page.elements.first { $0.role == NSAccessibility.Role.button.rawValue && $0.label != "取消" })
        }
        model.previewDefaults()
        #expect(model.batch?.items.count == 3)
        let ready = try button(); #expect(ready.label == "恢复 2 项" && ready.isEnabled)
        ready.press(); #expect(model.batch?.isDone == true && keys.combos.count == 2)
        model.batch = nil; model.previewDefaults()
        let none = try button(); #expect(none.label == "恢复 0 项" && !none.isEnabled)
        none.press(); #expect(model.batch?.isDone == false)
    }
}

/// 只读模型，不显示窗口。
@MainActor @Suite final class 固定按键 {
    private let app: Composition, folder = temporaryFolder()
    private var model: ShortcutModel { app.shortcuts }
    init() { app = Self.launch(folder, Composition.registrations) }
    private static func launch(_ folder: URL, _ registrations: [Registration]) -> Composition {
        let app = Composition(shell: RecordingShell(), defaults: UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)!, dataFolder: folder, permissions: NoPermissions(),
                              focus: FakeDesk().focus, registrar: FakeKeys(), registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        app.shortcuts.start()
        return app
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func rows(_ scope: ScopeID) -> [String] { model.fixed.first { $0.id == scope }?.rows.map { "\($0.title) \($0.combos.map(\.displayText).joined())" } ?? [] }

    @Test func 只有标为列出的_同名并成一行_次序照清单() {
        #expect(rows(.searchPanel) == ["选择 ↑↓", "执行 ⏎", "更多动作 ⌘K", "返回 Esc", "换模式 Tab⇧Tab", "进入 ⌘↓", "回上一级 ⌘↑", "筛选 ⌘F"])   // 除了上下选、来回换，每件事只列一个键
        #expect(rows(.pin) == ["关闭 ⌘W", "复制 ⌘C"] && rows(.canvas) == ["撤销 ⌘Z", "重做 ⇧⌘Z", "复制 ⌘C", "保存 ⌘S"])
        #expect(rows(.selection).filter { $0 != "保存 ⌘S" } == ["复制 ⏎", "从中央开始 空格", "换屏 Tab", "移动 1 像素 ↑↓←→", "取消 Esc"])
        let listed = Set(app.center.catalog.actions.filter { $0.scope != .global && $0.isListed }.compactMap(\.suggestedKey))
        #expect(Set(model.fixed.flatMap(\.rows).flatMap(\.combos)) == listed && !listed.contains(KeyCombo(24, .command)))
    }
    /// 名称相同才并的，两处译名一不同就散成两行。
    @Test func 宿主同名的几个键都写明同组() {
        let same = Dictionary(grouping: HostComponent.manifest.actions.filter { $0.scope != .global && $0.isListed }) { "\($0.scope) \($0.title)" }.values.filter { $0.count > 1 }
        #expect(same.map { $0.map(\.id) } .sorted { $0[0].rawValue < $1[0].rawValue } == [["host.search.nextMode", "host.search.previousMode"], ["host.search.up", "host.search.down"]]
                && same.allSatisfy { Set($0.map(\.keyGroup)).count == 1 && $0[0].keyGroup != nil })
    }
    @Test func 写明同组的名称不同也并_没写的才看名称() {
        @MainActor final class Keys: Component {
            nonisolated static let manifest = ComponentManifest(id: "demo.keys", title: "键", enabledByDefault: true, actions: [
                .fixedKey("k.left", "Nudge Left", in: "demo.keys", KeyCombo(123), group: "move"), .fixedKey("k.right", "Nudge Right", in: "demo.keys", KeyCombo(124), group: "move"),
                .fixedKey("k.close", "关闭", in: "demo.keys", KeyCombo(13, .command)), .fixedKey("k.escape", "关闭", in: "demo.keys", KeyCombo(53)),
                .fixedKey("k.shut", "关闭", in: "demo.keys", KeyCombo(12, .command), group: "shut"),
            ])
            init(context: ComponentContext) throws(ActionError) {}
            func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
            func shutdown() async throws(ActionError) {}
        }
        let registrations = [Registration(plugin: "demo", components: [Keys.self])]
        let app = Composition(shell: RecordingShell(), defaults: UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)!, dataFolder: folder, permissions: NoPermissions(),
                              focus: FakeDesk().focus, registrar: FakeKeys(), registrations: registrations,
                              plugins: Composition.plugins(from: [PluginManifest(id: "demo", title: "演示", components: [])], registrations))
        let rows = app.shortcuts.fixed.first { $0.id == "demo.keys" }?.rows
        #expect(rows?.map(\.id) == ["k.left", "k.close", "k.shut"] && rows?.map(\.combos.count) == [2, 2, 1])
    }
    @Test func 两列与画板一致() {
        // 画板上只有搜索与截图的键，没有画后来的长截图与拖放架。
        let app = Self.launch(folder, Composition.registrations(only: "capture"))
        #expect(FixedKeysPage.columns(app.shortcuts.fixed.filter { $0.id != "scrollResult" && $0.id != "shelf" }).map { $0.map(\.title) } == [["搜索", "贴图"], ["截图选区", "编辑"]])
        #expect(FixedKeysPage.columns([]) == [[], []])
    }
    @Test func 界面再多也依次排进两列_一个不少() {
        let columns = FixedKeysPage.columns(model.fixed)
        #expect(columns.count == 2 && !columns.contains([]) && columns.flatMap { $0 } == model.fixed)
        #expect(Array(model.fixed.map(\.title).prefix(4)) == ["搜索", "贴图", "截图选区", "编辑"])            // 后来的功能接在后面
    }
    @Test func 两列按高度平衡_不按个数对半() {
        func cut(_ counts: Int...) -> [[Int]] {
            let groups = counts.enumerated().map { index, count in
                FixedKeyGroup(id: ScopeID("demo.\(index)"), title: "", rows: (0..<count).map { .init(id: ActionID("demo.\(index).\($0)"), title: "", combos: []) })
            }
            return FixedKeysPage.columns(groups).map { $0.map(\.rows.count) }
        }
        #expect(cut(1, 1, 1, 6) == [[1, 1, 1], [6]] && cut(6, 1, 1, 1) == [[6], [1, 1, 1]])
    }
    @Test func 没列出的仍拦住全局键_提示点名界面() {
        model.begin("capture.shot.window"); model.recorder.press(KeyCombo(24, .command)); model.recorder.release()   // ⌘+
        #expect(model.recorder.failure?.reason == "「编辑」的固定按键" && app.hotkeys.bindings.isEmpty)
    }
    @Test func 查找时命中的列在结果里() {
        model.query = "⌘Z"
        #expect(model.visibleGroups.isEmpty && model.visibleFixed.map(\.title).contains("编辑"))
    }
}

/// 快捷键页最下面的「访达右键菜单」。系统的键是虚构的，不读这台电脑的；窗口不上屏幕。
@MainActor @Suite final class 访达右键菜单的键 {
    private let model: ShortcutModel
    private let combo = KeyCombo(35, [.control, .option])
    init() {
        let center = CommandRouter.stub(Reader.self)
        model = ShortcutModel(hotkeys: HotkeyCenter(center: center, registrar: FakeKeys(), bindings: [:]), center: center, isRecovering: false) { false }
    }
    /// 应用编号默认是运行中的这一个。
    private func service(_ bundle: String? = Bundle.main.bundleIdentifier, title: String = "用 Popdo 处理…", message: String = "handleFile") -> SystemKeyList.MenuKey {
        SystemKeyList.MenuKey(id: "\(bundle ?? "(null)") - \(title) - \(message)", title: "看到的标题", combo: combo, usesGlobe: false)
    }
    private func read(_ system: @escaping @Sendable () async -> SystemKeyList) {
        model.directory = KeyDirectoryCenter(own: { OwnKeys() }, recheck: {}, system: system, open: { _ in })
    }

    @Test func 读到以前是读取中_读到后写出键() async {
        let gate = AsyncStream<Void>.makeStream(), list = SystemKeyList(services: [service()])
        #expect(model.finderKey == .reading)
        read { for await _ in gate.stream { break }; return list }
        model.check()
        #expect(model.finderKey == .reading)
        gate.continuation.yield()
        #expect(await eventually { model.finderKey == .set(Keystroke(combo)) })
    }

    @Test func 没设就是未设置_别的应用编号与别的服务不认() async {
        let others = [service("com.example.popdo"), service(title: "在 Popdo 里搜索", message: "searchFolder"), service(message: "editImage"),
                      service(title: "Use Popdo…")]
        read { SystemKeyList(services: others) }
        model.check()
        #expect(await eventually { model.finderKey == .unset })
    }

    @Test func 从系统设置回来时重读() async {
        let box = Mutex(SystemKeyList())
        read { box.withLock { $0 } }
        let window = UnseenWindow(NSHostingView(rootView: ShortcutsPage(model: model)), size: CGSize(width: 636, height: 560)); defer { window.contentView = nil }
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(await eventually { model.finderKey == .unset })
        let list = SystemKeyList(services: [service()])
        box.withLock { $0 = list }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #expect(await eventually { model.finderKey == .set(Keystroke(combo)) })
    }

    @Test(arguments: ["", "访达", "服务", "处理"]) func 页内查找找得到(query: String) {
        model.query = query
        #expect(model.showsFinderMenu)
    }

    @Test func 查别的词不列出_按设好的键能查到() async {
        model.query = "没有这个词"
        #expect(!model.showsFinderMenu)
        let list = SystemKeyList(services: [service()])
        read { list }
        model.check()
        #expect(await eventually { model.finderKey != .reading })
        model.query = combo.displayText
        #expect(model.showsFinderMenu)
    }

    /// 英文那一遍要在命令前面加 `TEST_RUNNER_POPDO_LANGUAGE=en`。
    @Test func 标题跟界面语言() {
        #expect(FinderMenuKey.title == (Words.language == .en ? "Use Popdo…" : "用 Popdo 处理…"))
        #expect(FinderMenuKey.group == (Words.language == .en ? "Finder Context Menu" : "访达右键菜单"))
    }

    /// 三种样子都画得出来。设了 `TEST_RUNNER_POPDO_FINDER_SHOTS=<目录>` 时把图存到那里。
    @Test func 三种样子都能画出来() throws {
        for (file, key) in [("reading", FinderMenuKey.reading), ("unset", .unset), ("set", .set(Keystroke(combo)))] {
            let view = NSHostingView(rootView: FinderMenuCard(key: key).padding(24).frame(width: 636).background(.page))
            let window = UnseenWindow(view, size: view.fittingSize); defer { window.contentView = nil }
            view.layoutSubtreeIfNeeded()
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            #expect(view.bounds.height > 40)
            if let folder = ProcessInfo.processInfo.environment["POPDO_FINDER_SHOTS"] {
                try rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "\(file)-\(Words.language.rawValue).png"))
            }
        }
    }
}
