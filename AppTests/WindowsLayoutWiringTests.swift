import AppKit
import Contracts
import ExternalRequests
import Hotkeys
import KeyDirectory
@testable import Popdo
import Providers
import SwiftUI
import Synchronization
import Testing
@testable import WindowsLayout

/// 屏幕上的窗口，全部是假的：编号随便取，还在不在、位置与读写都在这里，从不碰真的那扇。
private final class Windows: WindowSystem {
    struct State: Sendable {
        var frames: [ScreenTarget.Window: CGRect] = [:], least = CGSize.zero, canMove = true, keepsSize = false, isTrusted = true
        var writes: [ScreenTarget.Window] = []
    }
    let state = Mutex(State())
    subscript(_ window: ScreenTarget.Window) -> CGRect? { get { state.withLock { $0.frames[window] } } set { state.withLock { $0.frames[window] = newValue } } }
    var writes: [ScreenTarget.Window] { state.withLock { $0.writes } }
    func change(_ body: @Sendable (inout State) -> Void) { state.withLock { body(&$0) } }

    var isTrusted: Bool { state.withLock { $0.isTrusted } }
    func onScreen() -> [WindowInfo] { state.withLock { $0.frames.map { WindowInfo(window: $0.key, frame: $0.value, layer: 0) } } }
    func info(_ window: ScreenTarget.Window) -> WindowInfo? { self[window].map { WindowInfo(window: window, frame: $0, layer: 0) } }
    func existing(_ windows: Set<ScreenTarget.Window>) -> Set<ScreenTarget.Window> { state.withLock { windows.intersection($0.frames.keys) } }
    func inspect(_ window: ScreenTarget.Window, timeout: Double) throws(WindowFault) -> WindowTraits {
        guard isTrusted else { throw .untrusted }
        guard let frame = self[window] else { throw .notFound }
        return WindowTraits(role: "AXWindow", subrole: "AXStandardWindow", isFullScreen: false, canMove: state.withLock { $0.canMove }, frame: frame)
    }
    func place(_ window: ScreenTarget.Window, _ rect: CGRect, resize: Bool, stop: @Sendable () -> Bool) throws(WindowFault) -> CGRect {
        guard isTrusted else { throw .untrusted }
        return state.withLock { state in
            var frame = rect
            if state.keepsSize { frame.size = state.frames[window]!.size } else { frame.size = CGSize(width: max(rect.width, state.least.width), height: max(rect.height, state.least.height)) }
            state.frames[window] = frame; state.writes.append(window)
            return frame
        }
    }
}
@MainActor private final class Screens: DisplayProvider {
    static let main = Display(id: 1, uuid: "主屏", frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visible: CGRect(x: 0, y: 30, width: 1440, height: 870))
    static let side = Display(id: 2, uuid: "副屏", frame: CGRect(x: 1440, y: 0, width: 1440, height: 900), visible: CGRect(x: 1440, y: 30, width: 1440, height: 870))
    var displays = [main]
    let pointer = CGPoint.zero
    func layout() -> DisplayLayout { DisplayLayout(displays: displays) }
}
@MainActor private final class Apps: AppDirectory {
    var names: [Int32: AppIdentity] = [:], running: Set<String> = [], front: AppIdentity?
    let tilesByDragging = false
    private var watchers: [UUID: @MainActor (AppIdentity) -> Void] = [:]
    var isWatched: Bool { !watchers.isEmpty }
    func identity(of process: Int32) -> AppIdentity? { names[process] }
    func onFrontChange(_ body: @escaping @MainActor (AppIdentity) -> Void) -> Contracts.Subscription {
        let id = UUID()
        watchers[id] = body
        return Contracts.Subscription { [weak self] in self?.watchers[id] = nil }
    }
    func activate(_ process: Int32) { front = names[process]; if let front { watchers.values.forEach { $0(front) } } }
    func installed(_ bundleID: String) -> (name: String, icon: NSImage)? { nil }
    func identity(at url: URL) -> AppIdentity? { nil }
}
@MainActor private final class Pointer: PointerEvents, PreviewPresenting {
    private var watchers: [UUID: (Set<PointerEvent.Kind>, @MainActor (PointerEvent) -> Void)] = [:]
    var isWatched: Bool { !watchers.isEmpty }
    private(set) var landing: CGRect?
    func watch(_ kinds: Set<PointerEvent.Kind>, _ body: @escaping @MainActor (PointerEvent) -> Void) -> Contracts.Subscription {
        let id = UUID()
        watchers[id] = (kinds, body)
        return Contracts.Subscription { [weak self] in self?.watchers[id] = nil }
    }
    func send(_ kind: PointerEvent.Kind, _ x: CGFloat, _ y: CGFloat) {
        for (kinds, body) in Array(watchers.values) where kinds.contains(kind) { body(PointerEvent(kind: kind, point: CGPoint(x: x, y: y))) }
    }
    func show(_ rect: CGRect, below window: ScreenTarget.Window?) { landing = rect }
    func hide() { landing = nil }
    func close() { landing = nil }
}
/// 布局面板那扇窗，不显示。
@MainActor private final class Plate: PanelSurface {
    let model: PanelModel
    var closesOnResign = true
    private(set) var isShown = false
    init(_ model: PanelModel) { self.model = model }
    func place(in area: CGRect) {}
    func show() { isShown = true }
    func announce(_ text: String) {}
    func close() { isShown = false; model.close() }
}
/// 系统设置里的授权，由测试改；请求时不弹窗。
@MainActor private final class Trust: PermissionAccess {
    var granted: Set<Permission> = [.accessibility], asked: Set<Permission> = [.accessibility]
    /// 用户在授权窗里给不给。
    var gives = false
    private(set) var requests = 0, opened: [Permission] = []
    func isGranted(_ permission: Permission) -> Bool { granted.contains(permission) }
    func wasAsked(_ permission: Permission) -> Bool { asked.contains(permission) }
    func request(_ permission: Permission, reason: String) async -> Bool { requests += 1; asked.insert(permission); if gives { granted.insert(permission) }; return gives }
    func openSettings(_ permission: Permission) { opened.append(permission) }
}
/// 内存里的系统注册表，不向系统占任何键。
@MainActor private final class Keys: HotkeyRegistrar {
    var reserved: Set<KeyCombo> = []
    /// 别的应用已经占着的键。
    var occupied: Set<KeyCombo> = []
    private var handlers: [KeyCombo: @MainActor (Bool) -> Void] = [:]
    var combos: Set<KeyCombo> { Set(handlers.keys) }
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) { if occupied.contains(combo) { throw .occupied }; handlers[combo] = handler }
    func unregister(_ combo: KeyCombo) { handlers[combo] = nil }
    func press(_ combo: KeyCombo) { handlers[combo]?(true); handlers[combo]?(false) }
}
private struct NoSecrets: SecretStore {
    func read(_ id: String) async throws(ExternalError) -> Secret { throw .noSecret }
    func write(_ secret: Secret, _ id: String) async -> Bool { false }
    func delete(_ id: String) async -> Bool { false }
    func ids() async -> [String]? { [] }
}
/// 正式的结果提示只差上屏这一步。
@MainActor private final class Board: NoticePresenting {
    private var items: [(id: UUID, notice: Notice, press: @MainActor () -> Void)] = []
    var titles: [String] { items.map(\.notice.title) }
    func present(_ notice: Notice, onButton: @escaping @MainActor () -> Void, onClose: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        let id = UUID()
        items.append((id, notice, onButton))
        return { [weak self] in self?.items.removeAll { $0.id == id } }
    }
    func press(_ button: String) throws { try #require(items.last { $0.notice.button == button }).press() }
}
/// 采集屏幕的动作，什么时候结束由测试定。
@MainActor private final class Grabber: Component {
    static var isDone = false
    nonisolated static let manifest = ComponentManifest(id: "test.grab", title: "采集", enabledByDefault: true, actions: [ActionDescriptor(id: "test.grab.go", title: "采集", effects: [.capturesScreen])])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { _ = await eventually { Self.isDone || Task.isCancelled }; return .empty }
    func shutdown() async throws(ActionError) {}
}

/// 用正式的登记表走一遍窗口布局的各处接线。不显示任何窗口；别的应用的窗口、屏幕、指针、授权、按键与钥匙串都是替身。
@MainActor @Suite(.serialized) final class 窗口布局装配 {
    private let id: ComponentID = "windows.layout", folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk()
    private let windows = Windows(), screens = Screens(), apps = Apps(), pointer = Pointer(), trust = Trust(), keys = Keys(), board = Board()
    private let writing = ScreenTarget.Window(number: 5, processID: 7), drawing = ScreenTarget.Window(number: 6, processID: 8)
    private static let home = CGRect(x: 100, y: 100, width: 800, height: 600), left = CGRect(x: 0, y: 30, width: 720, height: 870), arrow = KeyCombo(0x7B, [.control, .option])
    /// 用户眼前最靠前的别的应用的窗口。
    private var front: ScreenTarget?, failures: [ActionError] = []
    /// 最近一次打开的布局面板；上屏的用例才建真的那扇。
    private var plate: Plate?
    fileprivate var showsPanel = false
    /// 弹过的提示窗，按哪个按钮、选哪一项由测试定。
    private var asked: [NSAlert] = [], button = "取消", choice: String?

    init() {
        windows[writing] = Self.home; windows[drawing] = Self.home
        apps.names = [writing.processID: AppIdentity(bundleID: "test.writing", name: "写作"), drawing.processID: AppIdentity(bundleID: "test.drawing", name: "画板")]
        apps.activate(writing.processID)
        front = .window(writing)
        desk.windows = { [] }; desk.isActive = false; Grabber.isDone = false
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    fileprivate func launch(_ extra: [Registration] = [], _ plugins: [PluginManifest] = []) throws -> Composition {
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"),
                              permissions: trust, focus: desk.focus, registrar: keys, secrets: NoSecrets(),
                              isTargetCurrent: { [windows] in if case .window(let window) = $0 { windows[window] != nil } else { false } },
                              registrations: Composition.registrations + extra, plugins: Composition.plugins + plugins)
        let environment = LayoutEnvironment(windows: windows, displays: screens, apps: apps, pointer: pointer, preview: pointer, panel: { [unowned self] in
            if showsPanel { return LayoutPanel($0) }
            let plate = Plate($0); self.plate = plate; return plate
        }, ownProcess: 0)
        app.capabilities.register(.layoutEnvironment) { _ in environment }
        let notices = SystemNotices(presenter: board, focus: desk.focus) { _ in try await Task.sleep(for: .seconds(3600)) }
        app.capabilities.register(.notices) { notices.service(for: $0) }
        app.dialogs.present = { [unowned self] alert, _ in
            asked.append(alert)
            if let choice { (alert.accessoryView as? NSHostingView<QuestionDetails>)?.rootView.picked.id = choice }
            return NSApplication.ModalResponse(alert.buttons.first { $0.title == button }?.tag ?? 0)
        }
        app.center.onFailure = { [unowned self] in failures.append($1) }   // 正式的会真的弹出来
        app.hotkeys.target = { [unowned self] in front }
        app.resumer.start()         // 整个 `app.launch()` 还会接系统服务，这里只要恢复这一样
        return app
    }
    private func layout(_ app: Composition) -> LayoutComponent? { app.runtime.liveInstance(of: id) as? LayoutComponent }
    /// 像用户那样打开开关，等启动后的那次对齐做完。
    @discardableResult fileprivate func enable(_ app: Composition) async throws -> LayoutComponent {
        #expect(await app.pluginCenter.open([id]))
        #expect(await eventually { self.layout(app) != nil && app.center.sessions.isEmpty })
        return try #require(layout(app))
    }
    private func save(_ app: Composition, _ change: (inout LayoutSettings) -> Void) { LayoutSettings.update(in: app.vault.preferences(id, version: 1), change) }
    fileprivate func saved(_ app: Composition) -> LayoutSettings { .load(from: app.vault.preferences(id, version: 1)) }
    private func trustChanged(_ app: Composition, to isTrusted: Bool) {
        trust.granted = isTrusted ? [.accessibility] : []; windows.change { $0.isTrusted = isTrusted }
        app.capabilities.service(.permissionCenter, for: app.ledger.host)?.changes.send()
    }
    fileprivate func finish(_ app: Composition) async throws { try await app.runtime.disable([id]); #expect(!pointer.isWatched && !apps.isWatched && keys.combos.isEmpty) }

    // MARK: 设置页

    /// 真的设置窗内容，放在从不显示的窗口里。
    private func settings(_ app: Composition, _ body: (SidebarModel, NSWindow) async throws -> Void) async throws {
        let model = app.makeSettings(autosaveName: "").model
        app.pluginCenter.start(); app.shortcuts.start()
        let window = UnseenWindow(NSHostingView(rootView: PopdoSettingsView(model: model) { _ in }.shortcutControls(app.shortcuts)), size: CGSize(width: 820, height: 760))
        window.hasKeyboard = true   // 没有键盘时一录键就会激活本应用，抢走前台：打扰用户，也搅乱同时在跑的真窗口用例
        NSApp.accessibilitySetValue(true, forAttribute: .enhanced)      // 像旁白那样声明一声，SwiftUI 才建无障碍树
        defer {
            NSApp.accessibilitySetValue(false, forAttribute: .enhanced)
            model.close(); window.contentView = nil; app.pluginCenter.stop(); app.shortcuts.stop()
        }
        model.open("windows")
        try await body(model, window)
    }
    private func read(_ element: NSObject, _ name: String, _ old: NSAccessibility.Attribute) -> Any? {
        if element.responds(to: Selector(name)) { return element.perform(Selector(name))?.takeUnretainedValue() }
        let legacy = NSSelectorFromString("accessibilityAttributeValue:")
        return element.responds(to: legacy) ? element.perform(legacy, with: old.rawValue)?.takeUnretainedValue() : nil
    }
    fileprivate func nodes(_ element: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 40 else { return [] }
        return [element] + (read(element, "accessibilityChildren", .children) as? [NSObject] ?? []).flatMap { nodes($0, depth: depth + 1) }
    }
    fileprivate func names(_ node: NSObject) -> [String] {
        [read(node, "accessibilityLabel", .description), read(node, "accessibilityTitle", .title), read(node, "accessibilityValue", .value)].compactMap { $0 as? String }.filter { !$0.isEmpty }
    }
    private func texts(_ window: NSWindow) -> [String] { window.contentView?.layoutSubtreeIfNeeded(); return nodes(window).flatMap(names) }
    fileprivate func press(_ name: String, _ window: NSWindow) throws {
        let roles = [NSAccessibility.Role.button, .checkBox, .radioButton].map(\.rawValue)
        let node = try #require(nodes(window).last { roles.contains(read($0, "accessibilityRole", .role) as? String ?? "") && names($0).contains(name) }, "\(texts(window))")
        let press = Selector(("accessibilityPerformPress"))
        _ = unsafeBitCast(node.method(for: press), to: (@convention(c) (NSObject, Selector) -> Bool).self)(node, press)
    }
    private func caps(_ window: NSWindow) -> [String] { texts(window).filter { $0.hasSuffix("」的快捷键") } }

    /// 画板 WinSetDefault、WinSetLayout：键帽只在网格里，不另列一遍动作行；布局面板没有格子，跟在网格下面。
    @Test func 设置页的键帽只摆一处_开关管着显示() async throws {
        let app = try launch()
        try await enable(app)
        try await settings(app) { _, window in
            #expect(await eventually { self.texts(window).contains("连按切换大小") }, "\(texts(window))")
            #expect(caps(window).isEmpty && texts(window).filter { $0 == "左半屏" }.count == 1)
            try press("窗口快捷键", window)
            #expect(await eventually { self.caps(window).count == 22 })
            #expect(Set(caps(window)).count == 22 && caps(window).last == "「布局面板」的快捷键" && !caps(window).contains("「拖动吸附」的快捷键") && !app.hotkeys.isPaused(id))
            try press("拖动吸附", window)
            #expect(await eventually { self.caps(window) == ["「拖动吸附」的快捷键"] })
            try press("直接拖动", window)
            #expect(await eventually { self.layout(app)?.snapState == .listening && self.pointer.isWatched })
            try press("排除的应用", window)
            #expect(await eventually { self.texts(window).contains("添加应用") && self.caps(window).isEmpty })
        }
        try await finish(app)
    }
    @Test func 录键时不撑开那一行_也不伸出卡片() async throws {
        let app = try launch()
        try await enable(app)
        try await settings(app) { _, window in
            app.hotkeys.setPaused(false, for: id)
            #expect(await eventually { self.caps(window).count == LayoutAction.allCases.count + 1 })
            @MainActor func frame(_ name: String) -> CGRect? { nodes(window).last { names($0).contains { $0.contains(name) } }.map(place) }
            let below = try #require(frame("屏幕边距")), card = try #require(frame("应用预设…"))
            #expect(card.width > 0 && below.minY < card.minY)
            for (action, title) in [("windows.topLeft", "左上角"), ("windows.maxHeight", "最大高度")] {
                app.shortcuts.recorder.begin(ActionID(rawValue: action), title)
                #expect(await eventually { frame("正在录入") != nil }, "\(texts(window))")
                #expect(frame("屏幕边距") == below)
                let field = try #require(frame("正在录入"))
                #expect(field.width > 120 && field.minX >= window.frame.minX + 208 && field.maxX <= window.frame.minX + 796, "\(field)")
                app.shortcuts.recorder.cancel()
            }
        }
        try await finish(app)
    }
    private func place(_ node: NSObject) -> CGRect {
        let frame = Selector(("accessibilityFrame"))
        return unsafeBitCast(node.method(for: frame), to: (@convention(c) (NSObject, Selector) -> CGRect).self)(node, frame)
    }
    /// 没生效的键一直留在格子里：几个挨着的都被占时，键帽都露着，互不重叠，也不伸到旁边的格子里。
    @Test func 挨着的键都被占_键帽都看得到() async throws {
        let app = try launch(), next = KeyCombo(0x7C, [.control, .option]), top = KeyCombo(0x7E, [.control, .option])
        try await enable(app)
        for (action, combo) in [("leftHalf", Self.arrow), ("rightHalf", next), ("topHalf", top)] { try app.hotkeys.bind(ActionID(rawValue: "windows." + action), to: HotkeyBinding(combo)) }
        keys.occupied = [Self.arrow, next]
        app.hotkeys.setPaused(false, for: id)
        #expect(keys.combos == [top])
        try await settings(app) { _, window in
            @MainActor func frame(_ name: String) -> CGRect? { nodes(window).last { names($0).contains(name) }.map(place) }
            #expect(await eventually { frame(Self.arrow.spokenText) != nil && self.texts(window).filter { $0 == "已被占用" }.count == 2 }, "\(texts(window))")
            let find = try #require(app.capabilities.service(.keyConflicts, for: app.ledger.host)).find
            #expect(find("windows.leftHalf")?.combo == Self.arrow && find("windows.rightHalf")?.reason == "已被占用" && find("windows.topHalf") == nil && find("windows.center") == nil)
            // 绑着的键帽按念出来的组合找，没绑的按名字找。
            let row = try [Self.arrow.spokenText, next.spokenText, top.spokenText, "「下半屏」的快捷键"].map { try #require(frame($0)) }
            #expect(row.allSatisfy { $0.width > 30 } && zip(row, row.dropFirst()).allSatisfy { $0.maxX < $1.minX }, "\(row)")
            // 每格一样宽：键帽都在自己那格的正中，没有往旁边挪。
            #expect(zip(row, row.dropFirst()).allSatisfy { abs(($1.midX - $0.midX) - (row[3].midX - row[2].midX)) < 1 }, "\(row)")
            // 重新录入时换回录入框，取消后又是键帽。
            app.shortcuts.recorder.begin("windows.leftHalf", "左半屏")
            #expect(find("windows.leftHalf") == nil)
            #expect(await eventually { frame("「左半屏」的快捷键")?.width ?? 0 > 100 })
            app.shortcuts.recorder.cancel()
            #expect(await eventually { frame(Self.arrow.spokenText)?.width ?? .infinity < 80 })
        }
        try await finish(app)
    }
    /// 英文最窄的设置窗，换屏那两个挨着的四键键帽。功能一开一关，列数不变，键帽都不重叠；只有一块屏时换屏的键也用不了，同样照画。
    @Test func 功能关着_只有一块屏时_淡下去的键帽也算宽() async throws {
        let app = try launch()
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        save(app) { $0.didSetUpKeys = true }
        for (action, key) in [(LayoutAction.previousDisplay, 0x7B), (.nextDisplay, 0x7C)] as [(LayoutAction, UInt16)] { try app.hotkeys.bind(action.id, to: HotkeyBinding(KeyCombo(key, [.control, .option, .shift]))) }
        let context = try #require(app.settingsContext(id)), names = [KeyCombo(0x7B, [.control, .option, .shift]), KeyCombo(0x7C, [.control, .option, .shift])].map(\.spokenText)
        defer { context.close() }
        func look() async throws -> [CGRect] {
            let model = LayoutSettingsModel(context: context, environment: app.capabilities.service(.layoutEnvironment, for: app.ledger.host)!)
            #expect(model.isKeysOn && LayoutAction.allCases.allSatisfy { context.shortcuts.combo(for: $0.id) == nil })
            let page = Offstage(LayoutTab(model: model) { $0.label().others[0] }.shortcutControls(app.shortcuts).frame(maxHeight: .infinity, alignment: .top), width: 378, height: 900)
            func caps() -> [CGRect] { names.compactMap { name in page.elements.last { $0.value as? String == name }?.frame } }
            #expect(await eventually { let caps = caps(); return caps.count == 2 && !caps[0].intersects(caps[1]) }, "\(caps())")
            return caps()
        }
        let closed = try await look()
        try await enable(app)
        #expect(try await look() == closed)
        try await finish(app)
    }
    /// 设置窗最窄、「左三分之一」没有生效：点「重新录入」、没录成、取消，整张网格都停在原处；录成能用的键才重排。
    @Test func 最窄的设置窗里录入没生效的键_网格不重排() async throws {
        let app = try launch(), mine = LayoutAction.firstThird.id, next = KeyCombo(0x7C, [.control, .option])
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        try await enable(app)
        try app.hotkeys.bind(mine, to: HotkeyBinding(Self.arrow))
        keys.occupied = [Self.arrow]
        app.hotkeys.setPaused(false, for: id)
        let context = try #require(app.settingsContext(id)), recorder = app.shortcuts.recorder
        defer { context.close() }
        let find = try #require(app.capabilities.service(.keyConflicts, for: app.ledger.host)).find
        let page = Offstage(LayoutTab(model: LayoutSettingsModel(context: context, environment: app.capabilities.service(.layoutEnvironment, for: app.ledger.host)!))
            .shortcutControls(app.shortcuts).frame(maxHeight: .infinity, alignment: .top), width: 408, height: 900)
        func caps() -> [CGRect] { LayoutAction.allCases.filter { $0.id != mine }.compactMap { action in page.elements.last { $0.label == "「\(action.title())」的快捷键" }?.frame } }
        #expect(await eventually { find(mine) != nil && caps().count == 20 && Set(caps().map { $0.midX.rounded() }).count == 4 }, "\(caps())")
        let before = caps()
        func stays(_ step: String) async throws {
            for _ in 0..<5 { page.view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
            #expect(caps() == before, "\(step) \(caps())")
        }
        recorder.begin(mine, "左三分之一"); #expect(find(mine) == nil); try await stays("录入")
        recorder.press(Self.arrow); try await stays("按着"); recorder.release(); #expect(recorder.failure != nil && find(mine) == nil); try await stays("没录成")
        recorder.cancel(); #expect(find(mine) != nil); try await stays("取消")
        recorder.begin(mine, "左三分之一"); recorder.press(next); recorder.release()
        #expect(app.hotkeys.bindings[mine]?.combo == next && find(mine) == nil)
        #expect(await eventually { Set(caps().map { $0.midX.rounded() }).count == 6 }, "\(caps())")
        try await finish(app)
    }
    /// 功能没开时也看得到、改得了，改动不把组件拉起来。
    @Test func 组件关着时设置页照样能用() async throws {
        let app = try launch()
        try await settings(app) { _, window in
            #expect(await eventually { self.texts(window).contains("连按切换大小") })
            try press("连按切换大小", window)
            #expect(await eventually { self.saved(app).cycleSizes } && layout(app) == nil)
        }
    }
    /// 画板 WinSetDefault：默认关。开启前就打开了的，开启时不替他关掉。
    @Test func 从没开过时快捷键是关的_先打开再开启_绑好的键就生效() async throws {
        let app = try launch()
        try await settings(app) { _, window in
            @MainActor func isOn() throws -> Bool { (read(try #require(nodes(window).last { names($0).contains("窗口快捷键") }), "accessibilityValue", .value) as? NSNumber)?.boolValue == true }
            #expect(await eventually { self.texts(window).contains("连按切换大小") })
            #expect(try !isOn())
            try press("窗口快捷键", window)
            #expect(await eventually { (try? isOn()) == true } && saved(app).didSetUpKeys && layout(app) == nil)
            try press("应用预设…", window)
            app.shortcuts.confirmBatch()
            #expect(app.hotkeys.bindings.count == 18 && keys.combos.isEmpty)
            try await enable(app)
            // 只有一块屏：换屏的两个键绑着，但不占。
            #expect(await eventually { self.keys.combos.count == 16 } && !app.hotkeys.isPaused(id))
            #expect(try isOn() && asked.isEmpty)
        }
        try await finish(app)
    }
    @Test func 查找到某个动作_停在摆着它的那一页() async throws {
        let app = try launch()
        try await enable(app)
        try await settings(app) { model, window in
            #expect(await eventually { self.texts(window).contains("连按切换大小") })
            let door = try #require(app.capabilities.service(.reveal, for: app.ledger.host))
            door.reveal(.shortcut("windows.snapToggle"))
            #expect(await eventually { self.texts(window).contains("两屏接缝也吸附") })
            door.reveal(.shortcut("windows.nextDisplay"))
            #expect(await eventually { self.texts(window).contains("连按切换大小") } && shell.calls == ["settings:windows", "settings:windows"])
            app.hotkeys.setPaused(false, for: id)
            door.reveal(.shortcut("windows.snapToggle")); door.reveal(.shortcut("windows.panel"))
            #expect(await eventually { self.caps(window).contains("「布局面板」的快捷键") })
        }
        try await finish(app)
    }
    /// 画板 WinSetPreset：先列用不了的，确认了才绑。
    @Test func 应用预设先预检_只绑可用的() async throws {
        let app = try launch()
        keys.reserved = [KeyCombo(0x7C, [.control, .option])]
        try await enable(app)
        try await settings(app) { _, window in
            #expect(await eventually { self.texts(window).contains("连按切换大小") })
            try press("窗口快捷键", window)
            try press("应用预设…", window)
            let batch = try #require(app.shortcuts.batch)
            #expect(shell.calls == ["settings:hotkeys"] && batch.items.count == 18 && batch.items.filter { $0.failure != nil }.map(\.title) == ["右半屏"] && batch.count == 17)
            #expect(app.hotkeys.bindings.isEmpty && keys.combos.isEmpty)
            app.shortcuts.confirmBatch()
            #expect(app.hotkeys.bindings.count == 17)
            // 只有一块屏：换屏的两个键绑着，但不占。
            #expect(await eventually { self.keys.combos.count == 15 })
        }
        try await finish(app)
    }
    /// 权限名跟系统版本走（multilingual 决策 14），不写死。
    private var warning: String { "窗口需要「\(Permission.accessibility.shortName)」权限" }
    /// 画板 WinSetNoPerm。
    @Test func 没有权限时页头有警告条_去允许() async throws {
        let app = try launch()
        try await enable(app)
        trustChanged(app, to: false)
        try await settings(app) { _, window in
            #expect(await eventually { self.texts(window).contains(self.warning) }, "\(texts(window))")
            try press("去允许「\(Permission.accessibility.shortName)」", window)
            #expect(await eventually { self.trust.opened == [.accessibility] })
            trustChanged(app, to: true); app.pluginCenter.permissionsChanged()      // 正式的在回到本应用时读一次
            #expect(await eventually { !self.texts(window).contains(self.warning) })
        }
        try await finish(app)
    }

    // MARK: 菜单与搜索里看得到的

    /// 「窗口布局 ›」里的各段；整行都没有时为 nil。
    private func menu(_ app: Composition) -> (sections: [[NSMenuItem]], content: MenuContent)? {
        let menu = NSMenu(), content = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime, front: { [unowned self] in front })
        content.menuNeedsUpdate(menu)
        guard let list = menu.items.first(where: { $0.title == "全部工具" })?.submenu?.items.first(where: { $0.title == "窗口布局" })?.submenu else { return nil }
        return (list.items.split(whereSeparator: \.isSeparatorItem).map(Array.init), content)
    }
    private func row(_ title: String, _ app: Composition) throws -> (item: NSMenuItem, content: MenuContent) {
        let menu = try #require(menu(app))
        return (try #require(menu.sections.joined().first { $0.title == title }), menu.content)
    }
    private func choose(_ row: (item: NSMenuItem, content: MenuContent)) { _ = (row.item.target as? NSObject)?.perform(row.item.action, with: row.item) }
    private func search(_ query: String, _ app: Composition) -> [SearchResult] {
        var items: [SearchResult] = []
        _ = app.makeSearchSources()[0].search(SearchRequest(session: UUID(), text: query), target: front) { items = $0.items }
        return items
    }
    fileprivate func openPanel(_ app: Composition) throws { choose(try row("布局面板", app)) }
    fileprivate var landing: CGRect? { pointer.landing }
    fileprivate var writeCount: Int { windows.writes.count }
    private var frames: [CGRect?] { [windows[writing], windows[drawing]] }

    // MARK: 目标窗口（A33）

    @Test func 菜单_搜索_快捷键排的都是触发那一刻的窗() async throws {
        let app = try launch()
        try await enable(app)
        app.hotkeys.setPaused(false, for: id); try app.hotkeys.bind("windows.leftHalf", to: HotkeyBinding(Self.arrow))
        let row = try row("左半屏", app), item = try #require(search("左半屏", app).first)
        let ways: [(String, () async throws -> Void)] = [("菜单", { self.choose(row) }), ("搜索", { try await item.actions[0].perform() }), ("快捷键", { self.keys.press(Self.arrow) })]
        for (name, go) in ways {
            windows[writing] = Self.home; windows[drawing] = Self.home
            // 菜单和搜索的目标在打开时就定了；快捷键在按下时才取，所以按之前换回来。
            front = name == "快捷键" ? .window(writing) : .window(drawing)
            try await go()
            front = .window(drawing); apps.activate(drawing.processID)
            #expect(await eventually { self.frames == [Self.left, Self.home] && app.center.sessions.isEmpty }, "\(name)")
        }
        #expect(failures.isEmpty && Set(windows.writes) == [writing] && board.titles.isEmpty)
        try await finish(app)
    }
    /// 关掉的窗，以及同一个编号换了应用的窗：三条路都不动别的窗口。
    @Test func 目标已关或换了窗口_什么都不动() async throws {
        let app = try launch()
        try await enable(app)
        app.hotkeys.setPaused(false, for: id); try app.hotkeys.bind("windows.leftHalf", to: HotkeyBinding(Self.arrow))
        for gone in [ScreenTarget.Window(number: .max - 7, processID: writing.processID), ScreenTarget.Window(number: writing.number, processID: drawing.processID)] {
            front = .window(gone); failures = []
            choose(try row("左半屏", app))
            try await #require(search("左半屏", app).first).actions[0].perform()
            keys.press(Self.arrow)
            #expect(await eventually { self.failures == [.stale, .stale, .stale] }, "\(failures)")
        }
        // 前面什么窗口都没有。
        front = nil
        choose(try row("左半屏", app))
        #expect(await eventually { self.board.titles == ["没有可移动的窗口"] })
        #expect(windows.writes.isEmpty && frames == [Self.home, Self.home])
        try await finish(app)
    }

    // MARK: 四个入口

    @Test func 启动后的恢复与设置改动都送到组件() async throws {
        do {
            let app = try launch()
            save(app) { $0.set(.direct) }
            try await enable(app)
        }
        // 重新启动：什么都没点，吸附已经在听。
        pointer.hide()
        let app = try launch()
        #expect(await eventually { self.layout(app)?.snapState == .listening } && pointer.isWatched)
        let context = try #require(app.settingsContext(id)); defer { context.close() }
        let model = LayoutSettingsModel(context: context, environment: .system)
        model.setSnap(.off)
        #expect(await eventually { self.layout(app)?.snapState == .off && !self.pointer.isWatched })
        model.setSnap(.modifier)
        #expect(await eventually { self.layout(app)?.settings.snap == .modifier && self.pointer.isWatched } && failures.isEmpty)
        try await finish(app)
    }
    /// A36。「连按切换大小」开着：多执行一遍会接着走到三分之二宽，关着时第二遍原地不动，光数写入看不出来。
    @Test func 停用再启用_重新启动_改绑之后_四个入口各只执行一次() async throws {
        windows[drawing] = CGRect(x: 1000, y: 600, width: 300, height: 200)
        let new = KeyCombo(0x26, [.control, .option]), aside = windows[drawing]
        var ran: [ActionID] = []
        @MainActor func check(_ app: Composition, _ combo: KeyCombo, _ note: String) async throws {
            let told = app.center.onSuccess
            app.center.onSuccess = { ran.append($0); told($0) }
            defer { app.center.onSuccess = told }
            let ways: [(String, () async throws -> Void)] = [
                ("菜单", { self.choose(try self.row("左半屏", app)) }), ("搜索", { try await #require(self.search("左半屏", app).first).actions[0].perform() }), ("快捷键", { self.keys.press(combo) }),
                ("吸附", {
                    self.pointer.send(.pressed, 300, 110); self.pointer.send(.dragged, 300, 110)
                    self.windows[self.writing] = Self.home.offsetBy(dx: -300, dy: 340)
                    self.pointer.send(.dragged, 0, 450); self.pointer.send(.released, 0, 450)
                }),
            ]
            for (name, go) in ways {
                windows[writing] = Self.home; ran = []
                let before = windows.writes.count
                try await go()
                #expect(await eventually { !ran.isEmpty && app.center.sessions.isEmpty }, "\(note)，\(name)")
                try await Task.sleep(for: .milliseconds(30))        // 多出来的那一次会晚一点到
                #expect(ran == ["windows.leftHalf"] && windows.writes.count == before + 1 && frames == [Self.left, aside], "\(note)，\(name)：\(ran) \(windows.writes.count - before) \(frames)")
            }
        }
        var app: Composition! = try launch()
        save(app) { $0.set(.direct); $0.cycleSizes = true }
        try await enable(app)
        app.hotkeys.setPaused(false, for: id); try app.hotkeys.bind("windows.leftHalf", to: HotkeyBinding(Self.arrow))
        try await check(app, Self.arrow, "刚开启")
        for _ in 0..<3 { try await app.runtime.disable([id]); try await enable(app) }
        try await check(app, Self.arrow, "停用再启用")
        app = nil
        app = try launch()
        #expect(await eventually { self.layout(app)?.snapState == .listening && app.center.sessions.isEmpty })
        try await check(app, Self.arrow, "重新启动")
        try app.hotkeys.bind("windows.leftHalf", to: HotkeyBinding(new))
        try await check(app, new, "改绑")
        windows[writing] = Self.home; ran = []
        let before = windows.writes.count
        keys.press(Self.arrow)
        try await Task.sleep(for: .milliseconds(30))
        #expect(windows.writes.count == before && frames == [Self.home, aside] && ran.isEmpty && app.center.sessions.isEmpty && failures.isEmpty)
        try await finish(app)
    }
    @Test func 拖到边缘松手_经路由排好_还原回到拖动之前() async throws {
        let app = try launch()
        save(app) { $0.set(.direct) }
        windows[drawing] = CGRect(x: 1000, y: 600, width: 300, height: 200)
        try await enable(app)
        pointer.send(.pressed, 300, 110); pointer.send(.dragged, 300, 110)
        windows[writing] = Self.home.offsetBy(dx: -300, dy: 340)
        pointer.send(.dragged, 0, 450)
        #expect(pointer.landing == Self.left && windows.writes.isEmpty)
        pointer.send(.released, 0, 450)
        #expect(await eventually { self.windows[self.writing] == Self.left && app.center.sessions.isEmpty } && pointer.landing == nil)
        choose(try row("还原", app))
        #expect(await eventually { self.windows[self.writing] == Self.home } && failures.isEmpty)
        try await finish(app)
    }
    /// 按钮按下去时前台已经是别的窗口：作用的仍是那条提示说的那一扇。
    @Test func 提示上的还原_重试_排除按得动() async throws {
        let app = try launch()
        try await enable(app)
        windows.change { $0.least = CGSize(width: 780, height: 100) }
        choose(try row("左三分之一", app))
        #expect(await eventually { self.board.titles == ["已达到窗口尺寸限制"] })
        front = .window(drawing); windows.change { $0.least = .zero; $0.keepsSize = true }
        try board.press("还原")
        #expect(await eventually { self.board.titles == ["只还原了位置"] })
        windows.change { $0.keepsSize = false }
        try board.press("重试")
        #expect(await eventually { self.windows[self.writing] == Self.home } && board.titles.isEmpty)

        front = .window(writing); windows.change { $0.canMove = false }
        choose(try row("左半屏", app))
        #expect(await eventually { self.board.titles == ["「写作」的窗口不能移动"] })
        try board.press("排除")
        #expect(saved(app).excluded.map(\.bundleID) == ["test.writing"] && board.titles.isEmpty && windows[drawing] == Self.home)
        #expect(menu(app)?.sections.map { $0.map(\.title) } == [["拖动吸附", "布局面板"]])      // 它就在前面，动作都收起
        apps.activate(drawing.processID)
        #expect(menu(app)?.sections.first?.first?.title == "左半屏")
        #expect(failures.allSatisfy { if case .failed(.told, _) = $0 { true } else { false } })
        try await finish(app)
    }

    // MARK: 菜单（WinMenu）

    @Test func 子菜单的分段_图标_勾选与键() async throws {
        let app = try launch()
        #expect(menu(app) == nil)
        try await enable(app)
        let halves = [["左半屏", "右半屏", "上半屏", "下半屏"], ["左上角", "右上角", "左下角", "右下角"], ["左三分之一", "中三分之一", "右三分之一", "左三分之二", "右三分之二"], ["居中", "最大化", "最大高度", "放大", "缩小"]]
        #expect(menu(app)?.sections.map { $0.map(\.title) } == halves + [["还原"], ["拖动吸附", "布局面板"]])
        screens.displays = [Screens.main, Screens.side]
        let sections = try #require(menu(app)).sections
        #expect(sections.map { $0.map(\.title) } == halves + [["上一屏", "下一屏"], ["还原"], ["拖动吸附", "布局面板"]])
        #expect(sections.joined().allSatisfy { $0.image != nil && $0.badge == nil && $0.state == .off })
        // 默认只用菜单：绑着的键不生效，也不显示。
        try app.hotkeys.bind("windows.leftHalf", to: HotkeyBinding(Self.arrow))
        #expect(keys.combos.isEmpty)
        #expect(try row("左半屏", app).item.badge == nil)
        app.hotkeys.setPaused(false, for: id)
        #expect(try row("左半屏", app).item.badge?.stringValue == "⌃⌥←" && keys.combos == [Self.arrow])
        choose(try row("拖动吸附", app))
        #expect(await eventually { self.pointer.isWatched })
        #expect(try row("拖动吸附", app).item.state == .on && saved(app).snap == .direct)
        choose(try row("拖动吸附", app))
        #expect(await eventually { !self.pointer.isWatched })
        #expect(try row("拖动吸附", app).item.state == .off)
        try await finish(app)
        #expect(menu(app) == nil)
    }

    // MARK: 权限（WIN-02）

    @Test func 撤权后键与监听都放开_整个子菜单收起_给回来就恢复() async throws {
        let app = try launch()
        save(app) { $0.set(.direct) }
        try await enable(app)
        app.hotkeys.setPaused(false, for: id); try app.hotkeys.bind("windows.leftHalf", to: HotkeyBinding(Self.arrow))
        #expect(pointer.isWatched && keys.combos == [Self.arrow])
        trustChanged(app, to: false)
        #expect(await eventually { !self.pointer.isWatched && self.keys.combos.isEmpty })
        #expect(menu(app) == nil && search("左半屏", app).isEmpty && search("拖动吸附", app).isEmpty && search("布局面板", app).isEmpty)
        trustChanged(app, to: true)
        #expect(await eventually { self.pointer.isWatched && self.keys.combos == [Self.arrow] })
        #expect(try row("拖动吸附", app).item.state == .on)
        keys.press(Self.arrow)
        #expect(await eventually { self.windows[self.writing] == Self.left } && failures.isEmpty && trust.requests == 0)
        try await finish(app)
    }
    @Test func 没问过权限时留着入口_第一次用才问() async throws {
        let app = try launch()
        trust.asked = []; trustChanged(app, to: false)
        try await enable(app)
        #expect(trust.requests == 0)
        choose(try row("左半屏", app))
        #expect(await eventually { self.trust.requests == 1 && self.failures == [] && app.center.sessions.isEmpty } && windows.writes.isEmpty)
        trust.asked = []; trust.gives = true; windows.change { $0.isTrusted = true }
        choose(try row("左半屏", app))
        #expect(await eventually { self.windows[self.writing] == Self.left } && trust.requests == 2)
        try await finish(app)
    }

    // MARK: 布局面板（WIN-15）

    @Test func 面板从三处打开_锁定那扇窗_选了才写一次_能还原() async throws {
        let app = try launch(), key = KeyCombo(0x23, [.control, .option])
        try await enable(app)
        app.hotkeys.setPaused(false, for: id); try app.hotkeys.bind("windows.panel", to: HotkeyBinding(key))
        let ways: [(String, () async throws -> Void)] = [("菜单", { self.choose(try self.row("布局面板", app)) }), ("搜索", { try await #require(self.search("布局面板", app).first).actions[0].perform() }), ("快捷键", { self.keys.press(key) })]
        for (name, go) in ways {
            plate = nil; front = .window(writing)
            try await go()
            #expect(await eventually { self.plate?.isShown == true && app.center.sessions.isEmpty }, "\(name)")
            let model = try #require(plate?.model), before = windows.writes.count
            // 打开之后前面换成另一扇窗，作用的仍是锁定的那扇。
            front = .window(drawing)
            #expect(model.window == writing && model.keys[.leftHalf] == nil && app.ledger.entries().contains { $0.label == "布局面板" }, "\(name)")
            #expect(model.handle(0x7C) && pointer.landing == Self.left && windows.writes.count == before, "\(name)")
            #expect(model.handle(0x24) && plate?.isShown == false && pointer.landing == nil, "\(name)")
            #expect(await eventually { self.frames == [Self.left, Self.home] && app.center.sessions.isEmpty }, "\(name)")
            #expect(windows.writes.count == before + 1, "\(name)")
            front = .window(writing)
            choose(try row("还原", app))
            #expect(await eventually { self.frames == [Self.home, Self.home] && app.center.sessions.isEmpty }, "\(name)")
        }
        // 再按一次键就收起。
        keys.press(key)
        #expect(await eventually { self.plate?.isShown == true && app.center.sessions.isEmpty })
        keys.press(key)
        #expect(await eventually { self.plate?.isShown == false && app.ledger.entries().isEmpty && !self.apps.isWatched })
        #expect(failures.isEmpty && board.titles.isEmpty)
        try await finish(app)
    }
    @Test func 面板开着时窗口真的没了_不动别的() async throws {
        let app = try launch()
        try await enable(app)
        choose(try row("布局面板", app))
        #expect(await eventually { self.plate?.isShown == true })
        let model = try #require(plate?.model)
        #expect(model.handle(0x7C) && pointer.landing != nil)
        windows[writing] = nil
        #expect(model.handle(0x24) && model.state == .noWindow && pointer.landing == nil && plate?.isShown == true)
        #expect(windows.writes.isEmpty && windows[drawing] == Self.home)
        try await finish(app)
        #expect(plate?.isShown == false && app.ledger.entries().isEmpty)
    }
    @Test func 面板右上角的按钮_设置_去允许_取消排除() async throws {
        let app = try launch()
        try await enable(app)
        @MainActor func open() async throws -> PanelModel {
            choose(try row("布局面板", app))
            #expect(await eventually { self.plate?.isShown == true && app.center.sessions.isEmpty })
            return try #require(plate?.model)
        }
        try await open().pressButton()
        #expect(shell.calls == ["settings:windows"] && plate?.isShown == false)

        save(app) { $0.exclude(AppIdentity(bundleID: "test.writing", name: "写作")) }
        let excluded = try await open()
        #expect(excluded.state == .excluded)
        excluded.pressButton()
        #expect(excluded.state == .ready && saved(app).excluded.isEmpty && excluded.enabled.contains(.leftHalf))
        #expect(menu(app)?.sections.first?.first?.title == "左半屏")
        excluded.close()

        trust.asked = []; trustChanged(app, to: false)
        let model = try await open()
        #expect(model.state == .needsPermission && trust.requests == 0)
        model.pressButton()
        #expect(await eventually { self.trust.requests == 1 && self.plate?.closesOnResign == true } && plate?.isShown == true && trust.opened.isEmpty)
        model.pressButton()       // 问过没给，系统不会再弹窗
        #expect(await eventually { self.trust.opened == [.accessibility] } && trust.requests == 1 && plate?.isShown == false && windows.writes.isEmpty)
        try await finish(app)
    }

    /// WIN-04：键还给那个应用，菜单与搜索照旧；快捷键页与「全部快捷键」的说法与整体暂停一样。
    @Test func 排除的应用在前台_面板与吸附的键放开_菜单和搜索还在() async throws {
        let app = try launch(), extra: [ActionID: KeyCombo] = ["windows.panel": KeyCombo(0x23, [.control, .option]), "windows.snapToggle": KeyCombo(0x01, [.control, .option])]
        save(app) { $0.exclude(AppIdentity(bundleID: "test.drawing", name: "画板")) }
        app.shortcuts.start(); defer { app.shortcuts.stop() }
        try await enable(app)
        app.hotkeys.setPaused(false, for: id)
        for (id, combo) in extra { try app.hotkeys.bind(id, to: HotkeyBinding(combo)) }
        func trouble(_ id: ActionID) -> KeyEntry.Trouble? { app.shortcuts.directory?.ownSnapshot().entries.first { $0.source == .own(id) }?.trouble }
        @MainActor func expect(released: Bool, _ note: Comment) throws {
            #expect(keys.combos == (released ? [] : Set(extra.values)), note)
            for (id, combo) in extra {
                #expect(app.shortcuts.row(id)?.status == (released ? .paused("已暂停", enable: nil) : .active) && trouble(id) == (released ? .idle : nil), note)
                let title = try #require(app.center.catalog.action(id)?.title)
                #expect(try row(title, app).item.badge?.stringValue == (released ? nil : combo.displayText) && search(title, app).contains { $0.title == title }, note)
            }
        }
        try expect(released: false, "开着")
        app.hotkeys.setPaused(true, for: id); try expect(released: true, "整体暂停"); app.hotkeys.setPaused(false, for: id)
        apps.activate(drawing.processID); try expect(released: true, "排除的应用在前台")
        let free = KeyCombo(0x22, [.control, .option])
        app.shortcuts.begin("windows.panel"); app.shortcuts.recorder.press(free); app.shortcuts.recorder.release()
        #expect(app.shortcuts.notice?.text.hasSuffix("，已暂停，恢复后生效") == true && keys.combos.isEmpty)
        try app.hotkeys.bind("windows.panel", to: HotkeyBinding(try #require(extra["windows.panel"])))
        apps.activate(writing.processID); try expect(released: false, "切回来")
        try await finish(app)
    }

    // MARK: 开启前确认与断屏询问（WinDialogs）

    @Test func 有同类工具时先问_取消就不开_选了什么就用什么() async throws {
        let app = try launch()
        apps.running = ["com.knollsoft.Rectangle"]
        #expect(await app.pluginCenter.open([id]) == false)
        #expect(!app.runtime.isOn(id) && layout(app) == nil && asked.map(\.messageText) == ["「Rectangle」也在管理窗口"])
        #expect(asked.first?.informativeText == "同时使用会重复响应。" && asked.first?.buttons.map(\.title) == ["打开", "取消"])
        button = "打开"
        try await enable(app)
        #expect(app.hotkeys.isPaused(id) && saved(app).snap == .off && !pointer.isWatched)      // 默认「只用菜单」
        try await app.runtime.disable([id])
        choice = "all"
        try await enable(app)
        #expect(!app.hotkeys.isPaused(id) && saved(app).snap == .direct && asked.count == 3)
        #expect(await eventually { self.pointer.isWatched })
        try await finish(app)
    }
    @Test func 没有同类工具时不问_默认不占任何键() async throws {
        let app = try launch()
        try await enable(app)
        #expect(asked.isEmpty && trust.requests == 0 && app.hotkeys.isPaused(id) && keys.combos.isEmpty && !pointer.isWatched && app.hotkeys.bindings.isEmpty)
        try await finish(app)
    }
    @Test func 原来的屏幕断开_问了才放到这块屏上() async throws {
        let app = try launch()
        screens.displays = [Screens.main, Screens.side]
        windows[writing] = Self.home.offsetBy(dx: 1440, dy: 0)
        try await enable(app)
        choose(try row("上一屏", app))
        #expect(await eventually { self.windows[self.writing]?.minX ?? .infinity < 1440 && app.center.sessions.isEmpty })
        screens.displays = [Screens.main]
        let before = windows[writing]
        choose(try row("还原", app))
        #expect(await eventually { !self.asked.isEmpty && app.center.sessions.isEmpty })
        let question = try #require(asked.first)
        #expect(question.messageText == "原来的屏幕已断开" && question.buttons.map(\.title) == ["还原到这块屏幕", "取消"] && windows[writing] == before)
        button = "还原到这块屏幕"; windows[writing] = Self.left
        choose(try row("还原", app))
        #expect(await eventually { self.windows[self.writing]?.size == Self.home.size } && asked.count == 2)
        #expect(Screens.main.visible.contains(try #require(windows[writing])))
        #expect(failures.isEmpty && board.titles.isEmpty)
        try await finish(app)
    }

    // MARK: 截图与录制进行中

    @Test func 采集时吸附暂停_菜单写明原因_结束就恢复() async throws {
        let app = try launch([Registration(plugin: "test", components: [Grabber.self])], [PluginManifest(id: "test", title: "测试", components: [Grabber.manifest])])
        save(app) { $0.set(.direct) }
        try await enable(app)
        #expect(pointer.isWatched)
        _ = try app.center.start(Invocation(action: "test.grab.go", source: .menu))
        #expect(!pointer.isWatched && layout(app)?.snapState == .paused)
        let paused = try row("拖动吸附", app).item
        #expect(paused.state == .on && paused.badge?.stringValue == DeferralReason.recording.text)
        Grabber.isDone = true
        #expect(await eventually { self.pointer.isWatched })
        #expect(try row("拖动吸附", app).item.badge == nil)
        // 实时采集的占用（录屏、长截图）走另一路：占用者变了由宿主发变化。
        app.liveOccupancy = { .busy("record.video", InvocationID()) }; app.center.changes.send()
        #expect(!pointer.isWatched)
        app.liveOccupancy = { nil }; app.center.changes.send()
        #expect(pointer.isWatched)
        try await finish(app)
    }

    // MARK: 开关组合

    @Test func 几个插件任意开关_各处只跟着自己的() async throws {
        let app = try launch(), others: [ComponentID] = ["capture.shot", "capture.pin", "search.apps", "ocr.text"]
        app.shortcuts.start(); defer { app.shortcuts.stop() }
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        try await app.runtime.disable(Set(others))
        try app.hotkeys.bind("windows.leftHalf", to: HotkeyBinding(Self.arrow))
        for mask in 0..<16 {
            let on = Set(others.enumerated().filter { mask >> $0.offset & 1 == 1 }.map(\.element))
            try app.runtime.enable(on)
            for isOn in [true, false] {
                if isOn { try await enable(app) } else { try await app.runtime.disable([id]) }
                let note: Comment = "\(on.sorted())，窗口布局 \(isOn)"
                #expect((menu(app) != nil) == isOn, note)
                #expect(search("左半屏", app).map(\.title) == (isOn ? ["左半屏"] : []), note)
                #expect(app.center.actions(for: .empty, target: nil, from: .menu).contains { $0.id == "capture.shot.region" } == on.contains("capture.shot"), note)
                // 快捷键页与设置页里的行一直在，只是写明没开。
                #expect(await eventually { app.shortcuts.row("windows.leftHalf")?.status == .paused(isOn ? "已暂停" : "窗口布局未开启", enable: isOn ? nil : self.id) }, note)
                #expect(app.pluginCenter.plugins.first { $0.id == "windows" }?.isOn == isOn, note)
            }
            try await app.runtime.disable(on)
        }
        #expect(failures.isEmpty)
    }
}
/// 要真的键盘与焦点：设置窗会出现在屏幕上。
@MainActor @Suite(.serialized, .ownsScreen) struct 窗口布局上屏 {
    @Test func 在设置页里录键_填间距() async throws {
        let bench = 窗口布局装配(), app = try bench.launch(), id: ComponentID = "windows.layout"
        try await bench.enable(app)
        app.hotkeys.setPaused(false, for: id)
        let settings = app.makeSettings(autosaveName: "")
        settings.present("windows")
        let window = try #require(settings.window); defer { window.close() }
        #expect(await eventually { window.isKeyWindow && app.shortcuts.isWatching && bench.nodes(window).contains { bench.names($0).contains("「放大」的快捷键") } })
        try bench.press("「放大」的快捷键", window)
        #expect(await eventually { app.shortcuts.recorder.recording == "windows.larger" })
        AppTests.press(24, "=", [.control, .option], in: window)
        #expect(await eventually { app.hotkeys.bindings["windows.larger"]?.combo == KeyCombo(24, [.control, .option]) && app.shortcuts.recorder.recording == nil })

        func fields(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []) + view.subviews.flatMap(fields) }
        let edits = fields(try #require(window.contentView)).filter { $0.stringValue == "0" }
        try #require(edits.count == 2)
        #expect(window.makeFirstResponder(edits[0]))
        window.fieldEditor(false, for: edits[0])?.selectAll(nil)
        AppTests.press(19, "2", in: window)
        try await Task.sleep(for: .milliseconds(100))       // 人按得没这么快：SwiftUI 要先知道焦点进来了，离开时才会提交
        AppTests.press(48, "\t", in: window)
        #expect(await eventually { let kept = bench.saved(app); return kept.screenMargin + kept.windowGap == 2 })
        window.close()
        try await bench.finish(app)
    }
    /// 真的那扇面板：接得住键盘、不把本应用推到前面、收起后前台还是原来的应用。窗口读写仍是替身。
    @Test func 布局面板接键盘_收起后前台没变() async throws {
        let bench = 窗口布局装配(), app = try bench.launch()
        bench.showsPanel = true
        try await bench.enable(app)
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var panel: LayoutPanel? { NSApp.windows.lazy.compactMap { $0 as? LayoutPanel }.first { $0.isVisible } }
        for round in 1...2 {
            try bench.openPanel(app)
            #expect(await eventually { panel?.isKeyWindow == true })
            let window = try #require(panel), area = Display.flipped(Screens.main.visible, mainHeight: try #require(NSScreen.screens.first).frame.height)
            #expect(window.frame == LayoutPanel.corner(CGSize(width: 540, height: 216), in: area))
            AppTests.press(0x7C, "\u{F703}", in: window)
            #expect(await eventually { bench.landing != nil } && bench.writeCount == 0)
            if round == 1 { AppTests.press(0x35, "\u{1B}", in: window) } else { AppTests.press(0x24, "\r", in: window) }
            #expect(await eventually { panel == nil && app.ledger.entries().isEmpty && app.center.sessions.isEmpty && bench.writeCount == round - 1 })
            #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier == front && bench.landing == nil)
        }
        try await bench.finish(app)
    }
}
private extension NSAccessibility.Attribute { static let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface") }
