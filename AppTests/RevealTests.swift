import AppKit
import CapabilityAccess
import Contracts
import Hotkeys
@testable import MacToolkit
import PluginRuntime
import SwiftUI
import Testing

/// 内存里的注册表，绝不碰系统。
@MainActor private final class Keys: HotkeyRegistrar {
    var reserved: Set<KeyCombo> = [], combos: Set<KeyCombo> = []
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) { if !combos.insert(combo).inserted { throw .occupied } }
    func unregister(_ combo: KeyCombo) { combos.remove(combo) }
}
/// 动作多到一屏放不下。
@MainActor private final class Many: Component {
    nonisolated static let manifest = ComponentManifest(id: "many.one", title: "虚构", enabledByDefault: true, actions: (0..<20).map {
        ActionDescriptor(id: ActionID(rawValue: "many.\($0)"), title: "动作\($0)", symbol: "star")
    } + [.fixedKey("many.close", "关闭", in: "many.panel", KeyCombo(2, [.option, .command]))])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 从别处来到快捷键页的某一行。不显示窗口。
@MainActor @Suite(.serialized) final class 定位到快捷键 {
    private let folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk(), keys = Keys()
    private let defaults: UserDefaults
    init() throws { defaults = try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch() throws -> Composition {
        let registrations = [Registration.hostPermissions, .hostSettings, Registration(plugin: "demo", components: [Many.self])]
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus, registrar: keys,
                              registrations: registrations, plugins: Composition.plugins(from: [PluginManifest(id: "demo", title: "虚构", components: [])], registrations))
        app.useSystemKeys()
        app.shortcuts.start()
        return app
    }
    /// 组件拿到的那一份。
    private func reveal(_ app: Composition) throws -> any Revealing {
        try app.capabilities.context(for: app.ledger.host, manifest: ComponentManifest(id: "test", title: "", enabledByDefault: true, actions: [], optional: [Capability.reveal.id])).service(.reveal)
    }
    private func views<V: NSView>(_ type: V.Type, in view: NSView) -> [V] { ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) } }

    @Test func 有查找词又停在子页时_都清掉_选中那一行_不进入录入() throws {
        let app = try launch(), model = app.shortcuts, reveal = try reveal(app)
        model.query = "动作3"; model.isShowingFixed = true; model.begin("many.3")
        reveal.reveal(.shortcut("many.15"))
        #expect(shell.calls == ["settings:hotkeys"])
        #expect(model.query.isEmpty && !model.isShowingFixed && model.selection == "many.15" && model.target == "many.15" && model.recording == nil && model.batch == nil)
        #expect(!app.hotkeys.isRecording)
    }

    @Test func 没有这个动作时_什么也不选_不报错() throws {
        let app = try launch(), model = app.shortcuts, reveal = try reveal(app)
        for id in ["many.none", "many.close"] as [ActionID] {                                            // 固定按键没有这一行
            model.selection = "many.1"; model.query = "动作"; model.isShowingFixed = true
            reveal.reveal(.shortcut(id))
            #expect(model.selection == nil && model.query.isEmpty && !model.isShowingFixed && model.recording == nil, "\(id)")
        }
        #expect(shell.calls == ["settings:hotkeys", "settings:hotkeys"])
    }

    @Test func 只说快捷键页时_只切到这一页() throws {
        let app = try launch(), model = app.shortcuts
        model.selection = "many.1"
        try reveal(app).reveal(.shortcuts)
        #expect(shell.calls == ["settings:hotkeys"] && model.selection == "many.1" && model.revealed == nil)
    }

    // MARK: 不上屏幕的页面

    @Test func 从固定按键子页_没有结果_滚开了_都滚到那一行_没有的回到页头() async throws {
        let app = try launch(), model = app.shortcuts
        let window = UnseenWindow(NSHostingView(rootView: ShortcutsPage(model: model)), size: CGSize(width: 636, height: 300)); defer { window.contentView = nil }
        window.hasKeyboard = true
        let content = try #require(window.contentView)
        func top() -> CGFloat? { content.layoutSubtreeIfNeeded(); return views(NSScrollView.self, in: content).first?.contentView.bounds.minY }
        let leave: [(String, () -> Void)] = [("子页", { model.isShowingFixed = true }), ("没有结果", { model.query = "没有这样的动作" }), ("停在页头", {})]
        for (name, leave) in leave {
            leave()
            try await Task.sleep(for: .milliseconds(50)); _ = top()
            model.reveal("many.15")
            #expect(await eventually { model.revealed == nil && (top() ?? 0) > 200 }, "\(name) \(top() ?? -1)")
            #expect(await eventually { window.firstResponder is NSView && !(window.firstResponder is NSText) } && model.selection == "many.15" && model.recording == nil, "\(name)")
            model.reveal("many.none")
            #expect(await eventually { model.revealed == nil && top() == 0 }, "\(name) \(top() ?? -1)")
        }
    }

    /// 换页时侧栏的列表也来要焦点，要在这一行上才算数。
    @Test func 整个设置窗里_键盘在那一行所在的列表上_不在侧栏() async throws {
        let app = try launch(), settings = app.makeSettings(autosaveName: "").model, model = app.shortcuts
        app.pluginCenter.start(); defer { app.pluginCenter.stop(); model.stop() }
        settings.open("permissions")
        let view = NSHostingView(rootView: TapSettingsView(model: settings) { _ in }.shortcutControls(model))
        let window = UnseenWindow(view, size: CGSize(width: 820, height: 560)); defer { window.contentView = nil }
        window.hasKeyboard = true
        view.layoutSubtreeIfNeeded()
        settings.focusList()
        #expect(await eventually { window.firstResponder is NSTableView })
        settings.open("hotkeys"); settings.focusList(); model.reveal("many.15")                            // 与 `TapSettingsWindow.present` 同样的次序
        #expect(await eventually { view.layoutSubtreeIfNeeded(); return model.revealed == nil })
        #expect(await eventually { window.firstResponder is NSView && !(window.firstResponder is NSTableView) && !(window.firstResponder is NSText) }, "\(String(describing: window.firstResponder))")
        try await Task.sleep(for: .milliseconds(100))
        #expect(!(window.firstResponder is NSTableView) && window.firstResponder !== window && model.selection == "many.15")
    }
}
