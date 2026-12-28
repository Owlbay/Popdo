import AppKit
import CommandRouting
import Contracts
import Foundation
import Hotkeys
import Observation
@testable import Popdo
import Testing

/// 内存里的系统注册表。
@MainActor private final class Keys: HotkeyRegistrar {
    private var handlers: [KeyCombo: @MainActor (Bool) -> Void] = [:]
    /// `occupied` 当作别的应用独占着，注册时才知道。
    var reserved: Set<KeyCombo> = [], occupied: Set<KeyCombo> = []
    var combos: Set<KeyCombo> { Set(handlers.keys) }
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {
        if occupied.contains(combo) || handlers[combo] != nil { throw .occupied }
        handlers[combo] = handler
    }
    func unregister(_ combo: KeyCombo) { handlers[combo] = nil }
}

/// 窗开着时在别处改了键。不显示窗口。
@MainActor @Suite struct 首次设置的草稿 {
    private let hotkeys: HotkeyCenter, model: FirstRunModel
    private let id = ActionID("host.search"), j = KeyCombo(38, [.control, .command]), free = KeyCombo(5, [.control, .option, .command]), other = KeyCombo(40, [.control, .option, .command])
    init() {
        let center = CommandRouter.stub()
        hotkeys = HotkeyCenter(center: center, registrar: Keys(), bindings: [:])
        model = FirstRunModel(center: center, hotkeys: hotkeys)
    }
    private func record(_ combo: KeyCombo) { model.recorder.begin(id, ""); model.recorder.press(combo); model.recorder.release() }

    @Test func 没动过的行跟着别处的改动_点开始不盖回去() throws {
        #expect(model.drafts == [id: HotkeyBinding(j)] && model.isOn(id))
        var changes = 0
        withObservationTracking { _ = model.drafts } onChange: { MainActor.assumeIsolated { changes += 1 } }
        try hotkeys.bind(id, to: HotkeyBinding(free))
        #expect(changes == 1 && model.drafts == [id: HotkeyBinding(free)] && model.chosen == [id: HotkeyBinding(free)])
        #expect(hotkeys.apply(model.chosen).isEmpty && hotkeys.bindings == [id: HotkeyBinding(free)])
        hotkeys.clear(id)                                                 // 别处清掉就回到建议键，窗里照样看得见
        #expect(model.drafts == [id: HotkeyBinding(j)])
    }
    @Test func 在窗里录过或清过的行_以窗里的为准() throws {
        record(free)
        try hotkeys.bind(id, to: HotkeyBinding(other))
        #expect(model.drafts == [id: HotkeyBinding(free)] && model.chosen == [id: HotkeyBinding(free)])
        record(KeyCombo(51))
        #expect(model.drafts.isEmpty && model.chosen == [id: nil])
        try hotkeys.bind(id, to: HotkeyBinding(j))
        #expect(model.drafts.isEmpty && model.chosen == [id: nil])
    }
    /// 用正式的目录：窗口布局有 18 个建议键，但默认关着，不该一上来就列满（WIN-01）；开了的才列。
    @Test func 只列选中的功能的建议键() async throws {
        let folder = temporaryFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder,
                              permissions: NoPermissions(), focus: FakeDesk().focus, registrar: Keys())
        func rows() -> [ActionID] { FirstRunModel(center: app.center, hotkeys: app.hotkeys, isFirst: false, isEnabled: app.runtime.isOn).rows.map(\.id) }
        let usual: [ActionID] = ["host.search", "capture.shot.region"]
        #expect(rows() == usual)
        try app.runtime.enable(["windows.layout"])
        #expect(rows().count == usual.count + 18 && Set(rows()).isSuperset(of: usual + ["windows.leftHalf"]))
        try await app.runtime.disable(["windows.layout"])
        try await app.runtime.disable(["capture.shot"])
        #expect(rows() == ["host.search"])
    }
}

@MainActor @Suite(.serialized, .ownsScreen) final class 首次打开 {
    private let shell = RecordingShell(), defaults = UserDefaults.fresh, folder = temporaryFolder(), desk = FakeDesk()
    private let keys = Keys()
    private var outcomes: [FirstRunOutcome] = []
    private let j = KeyCombo(38, [.control, .command]), s = KeyCombo(1, [.control, .command]), free = KeyCombo(5, [.control, .option, .command])
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch() -> (Composition, FirstRunWindow) {
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus, registrar: keys)
        return (app, FirstRunWindow(center: app.center, hotkeys: app.hotkeys, focus: desk.focus, isEnabled: app.runtime.isOn) { [weak self] in self?.outcomes.append($0) })
    }
    private func present(_ first: FirstRunWindow) throws -> (NSWindow, FirstRunModel) {
        first.present()
        return (try #require(first.window), try #require(first.model))
    }
    private func record(_ id: ActionID, _ combo: KeyCombo, in model: FirstRunModel) {
        model.recorder.begin(id, "")
        model.recorder.press(combo)
        model.recorder.release()
    }
    private var saved: Data? { defaults.data(forKey: "preferences.host.hotkeys") }

    // MARK: 旁白看到的

    private func read(_ element: NSObject, _ name: String, _ old: NSAccessibility.Attribute) -> Any? {
        if element.responds(to: Selector(name)) { return element.perform(Selector(name))?.takeUnretainedValue() }
        let legacy = NSSelectorFromString("accessibilityAttributeValue:")
        return element.responds(to: legacy) ? element.perform(legacy, with: old.rawValue)?.takeUnretainedValue() : nil
    }
    private func nodes(_ element: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 40 else { return [] }
        return [element] + (read(element, "accessibilityChildren", .children) as? [NSObject] ?? []).flatMap { nodes($0, depth: depth + 1) }
    }
    private func names(of node: NSObject) -> [String] {
        [read(node, "accessibilityLabel", .description), read(node, "accessibilityTitle", .title), read(node, "accessibilityValue", .value)]
            .compactMap { $0 as? String }.filter { !$0.isEmpty }
    }
    private func texts(_ window: NSWindow) -> [String] { nodes(window).flatMap(names) }
    private func activate(_ name: String, in window: NSWindow) async throws {
        #expect(await eventually { self.texts(window).contains(name) })
        let element = try #require(nodes(window).first { node in
            let role = read(node, "accessibilityRole", .role) as? String
            return [NSAccessibility.Role.button.rawValue, NSAccessibility.Role.checkBox.rawValue].contains(role ?? "") && names(of: node).contains(name)
        })
        let action = NSSelectorFromString("accessibilityPerformPress")
        _ = unsafeBitCast(element.method(for: action), to: (@convention(c) (NSObject, Selector) -> Bool).self)(element, action)
    }

    // MARK: 内容

    @Test func 只列已交付且有建议键的动作_开关默认开_打开不注册() throws {
        let (app, first) = launch()
        let (window, model) = try present(first)
        #expect(model.rows.map(\.title) == ["搜索", "区域截图"])
        #expect(model.rows.map { model.drafts[$0.id]?.combo } == [j, s])
        #expect(model.rows.allSatisfy { model.isOn($0.id) && !model.isBlocked($0.id) })
        #expect(window.contentLayoutRect.width == 520)
        #expect(keys.combos.isEmpty && app.hotkeys.bindings.isEmpty && saved == nil)
        window.close()
    }

    @Test func 界面上的文字_开关和开始按钮都接上了() async throws {
        let (_, first) = launch()
        let (window, model) = try present(first)
        for text in ["Popdo", "图标在菜单栏右侧", "推荐", "只用搜索", "截图与标注", "自选", "搜索", "区域截图", "开始", "开启搜索", "开启区域截图"] {
            #expect(await eventually { self.texts(window).contains(text) }, "缺 \(text)")
        }
        #expect(!texts(window).contains("组合键不可用"))
        try await activate("开启区域截图", in: window)
        #expect(await eventually { !model.isOn(model.rows[1].id) })
        try await activate("开始", in: window)
        #expect(await eventually { !self.outcomes.isEmpty })
        #expect(outcomes == [.started(["host.search": HotkeyBinding(j)])])
    }

    // MARK: 两个结果

    @Test func 直接关窗后一个键也没有() throws {
        let (app, first) = launch()
        let (window, _) = try present(first)
        window.performClose(nil)
        #expect(outcomes == [.closed] && first.window == nil)
        #expect(keys.combos.isEmpty && app.hotkeys.bindings.isEmpty && saved == nil)
        #expect(desk.given == [desk.a] && !desk.focus.isListening)
    }

    @Test func 点开始后只交出开着的_由调用方注册() throws {
        let (app, first) = launch()
        let (window, model) = try present(first)
        model.set(model.rows[1].id, on: false)
        first.start()
        #expect(outcomes == [.started(["host.search": HotkeyBinding(j)])] && first.window == nil && !window.isVisible)
        #expect(keys.combos.isEmpty && app.hotkeys.bindings.isEmpty && saved == nil)   // 本窗自己什么都不绑
        #expect(desk.given == [desk.a] && !desk.focus.isListening)
        guard case .started(let chosen, _) = outcomes.first else { return }
        #expect(app.hotkeys.apply(chosen).isEmpty && keys.combos == [j])
    }

    @Test func 开着时再打开还是同一扇窗_关掉后释放() async throws {
        let (_, first) = launch()
        weak var window: NSWindow?
        weak var model: FirstRunModel?
        try autoreleasepool {
            let (shown, draft) = try present(first)
            draft.set("host.search", on: false)
            first.present()
            #expect(first.window === shown && first.model === draft && !draft.isOn("host.search"))
            (window, model) = (shown, draft)
            shown.close()
        }
        #expect(outcomes == [.closed] && desk.given == [desk.a] && !desk.focus.isListening)
        #expect(await eventually { window == nil && model == nil })
    }

    @Test func 改过键再开始_交出草稿里的组合() throws {
        let (app, first) = launch()
        let (_, model) = try present(first)
        record("host.search", free, in: model)
        #expect(model.drafts["host.search"]?.combo == free && app.hotkeys.bindings.isEmpty)
        #expect(model.notice == "已设为 \(free.spokenText)")
        let shot = model.rows[1].id
        first.start()
        #expect(outcomes == [.started(["host.search": HotkeyBinding(free), shot: HotkeyBinding(s)])])
    }

    @Test func 改过键再关窗_绑定和注册都不变() throws {
        let (app, first) = launch()
        try app.hotkeys.bind("host.search", to: HotkeyBinding(j))
        let before = saved
        let (window, model) = try present(first)
        record("host.search", free, in: model)
        record(model.rows[1].id, KeyCombo(40, [.control, .command]), in: model)
        #expect(app.hotkeys.bindings == ["host.search": HotkeyBinding(j)] && keys.combos == [j] && saved == before)
        window.close()
        #expect(outcomes == [.closed] && app.hotkeys.bindings == ["host.search": HotkeyBinding(j)] && keys.combos == [j] && saved == before)
        // 草稿不留到下一次。
        let (again, fresh) = try present(first)
        #expect(fresh.drafts["host.search"]?.combo == j)
        again.close()
    }

    @Test func 录入时撤下全部全局键_关窗后放回() throws {
        let (app, first) = launch()
        try app.hotkeys.bind("host.search", to: HotkeyBinding(j))
        let (window, model) = try present(first)
        model.recorder.begin("host.search", "搜索")
        #expect(app.hotkeys.isRecording && keys.combos.isEmpty)
        window.close()
        #expect(!app.hotkeys.isRecording && keys.combos == [j] && model.recorder.recording == nil)
    }

    // MARK: 接入

    private var isWelcomed: Bool { defaults.bool(forKey: "host.welcomed") }

    @Test(arguments: [false, true]) func 已欢迎只在关窗或开始后写入(starts: Bool) throws {
        let (app, _) = launch(), settings = app.makeSettings(autosaveName: "")
        app.openAtLaunch(settings)
        let window = try #require(app.firstRun.window)
        #expect(window.isVisible && settings.window == nil && !isWelcomed)
        if starts { app.firstRun.start() } else { window.close() }
        #expect(isWelcomed && keys.combos == (starts ? [j, s] : []) && (saved != nil) == starts)
        #expect(desk.given == [desk.a] && !desk.focus.isListening)
        // 下次启动什么都不开。
        let (next, _) = launch(), quiet = next.makeSettings(autosaveName: "")
        next.openAtLaunch(quiet)
        #expect(next.firstRun.window == nil && quiet.window == nil)
    }

    /// 不联网，只数请求（A7）。
    @Test(arguments: [true, false]) func 自动检查更新的勾选框_点开始才算数(isOn: Bool) async throws {
        let desk = UpdateDesk(folder), app = desk.app
        app.launch(); app.firstRun.present()
        let window = try #require(app.firstRun.window), model = try #require(app.firstRun.model)
        #expect(model.checksUpdates == true && desk.asked == 0 && desk.saved == nil)
        #expect(await eventually { self.texts(window).contains("自动检查更新") })
        if !isOn { try await activate("自动检查更新", in: window); #expect(await eventually { model.checksUpdates == false }) }
        #expect(desk.asked == 0 && desk.saved == nil)
        app.firstRun.start()
        #expect(desk.model.isAutomatic == isOn)
        #expect(await eventually { desk.asked == (isOn ? 1 : 0) })
        // 再打开照现在的开关，不替他勾上；直接关窗什么都不改。
        app.firstRun.present()
        #expect(app.firstRun.model?.checksUpdates == isOn)
        app.firstRun.model?.setChecksUpdates(!isOn)
        app.firstRun.window?.close()
        #expect(desk.model.isAutomatic == isOn)
    }

    @Test func 搜索首次设置能再次打开_关窗仍不注册键() async throws {
        let (app, _) = launch()
        shell.onCall = { [shell, weak app] in if shell.calls.last == "welcome" { app?.firstRun.present() } }
        for query in ["首次设置", "scsz", "开始使用"] {
            let items = CommandSource(center: app.center, shortcut: { _ in nil }).rows(query)
            #expect(items.first?.title == "首次设置…", "\(query)：\(items.map(\.title))")
            try await #require(items.first?.actions.first).perform()
            #expect(await eventually { app.firstRun.window?.isVisible == true })
            try #require(app.firstRun.window).close()
            #expect(keys.combos.isEmpty && app.hotkeys.bindings.isEmpty && isWelcomed)
        }
    }

    @Test func 重开后关掉或清掉已绑的行_点开始才解除_直接关窗不变() throws {
        let (app, _) = launch(), first = app.firstRun
        first.present(); first.start(); #expect(keys.combos == [j, s])
        let shot = ActionID("capture.shot.region")

        first.present(); try #require(first.model).set(shot, on: false)
        try #require(first.window).close()
        #expect(keys.combos == [j, s])
        first.present(); try #require(first.model).set(shot, on: false)
        first.start()
        #expect(keys.combos == [j] && app.hotkeys.bindings == ["host.search": HotkeyBinding(j)])

        first.present()
        let model = try #require(first.model)
        model.set(shot, on: false)
        model.recorder.begin("host.search", ""); model.recorder.press(KeyCombo(51))
        #expect(model.chosen == ["host.search": nil])                       // 没绑过、又关着的不列
        first.start()
        #expect(keys.combos.isEmpty && app.hotkeys.bindings.isEmpty)
    }

    @Test func 有一项没设成_说明是哪一项_其余照常() async throws {
        keys.occupied = [s]
        let (app, _) = launch()
        app.firstRun.present(); app.firstRun.start()
        #expect(keys.combos == [j] && app.hotkeys.bindings == ["host.search": HotkeyBinding(j)] && isWelcomed)
        #expect(await eventually { !sheets("快捷键没有设成").isEmpty } && desk.given.isEmpty)   // 提示出来之前不交还焦点
        try await click("关闭", in: "「区域截图」 ⌃⌘S：组合键不可用")
        #expect(await eventually { desk.given == [desk.a] } && !desk.focus.isListening)
    }

    // MARK: 占用

    @Test func 键被占用_改一个就好() throws {
        keys.reserved = [s]
        let (_, first) = launch()
        let (window, model) = try present(first)
        let shot = model.rows[1].id
        #expect(model.isBlocked(shot) && !model.isBlocked("host.search"))
        record(shot, free, in: model)
        #expect(!model.isBlocked(shot) && model.drafts[shot]?.combo == free)
        window.close()
    }

    @Test func 绑过的键没生效_那一行不可用_换一个就好() throws {
        let (app, first) = launch()
        try app.hotkeys.bind("host.search", to: HotkeyBinding(j))
        // 撤下再放回时，别的应用已经占走了它。
        app.hotkeys.isRecording = true
        try keys.register(j) { _ in }
        app.hotkeys.isRecording = false
        #expect(app.hotkeys.state(of: "host.search") == .conflicted(.occupied))
        let (window, model) = try present(first)
        #expect(model.isBlocked("host.search") && !model.isBlocked(model.rows[1].id))
        record("host.search", j, in: model)   // 重按同一个不能当成设好了
        #expect(model.recorder.failure?.reason == "组合键不可用" && model.notice == "\(j.spokenText) 没有设成，组合键不可用")
        record("host.search", free, in: model)
        #expect(!model.isBlocked("host.search") && model.drafts["host.search"]?.combo == free)
        window.close()
    }

    @Test func 键被占用的行写组合键不可用() async throws {
        keys.reserved = [s]
        let (_, first) = launch()
        let (window, model) = try present(first)
        #expect(await eventually { self.texts(window).contains("组合键不可用") })
        record(model.rows[1].id, free, in: model)
        #expect(await eventually { !self.texts(window).contains("组合键不可用") })
        window.close()
    }

    @Test func 录到用不了的组合不收下_与另一行撞键也算() throws {
        keys.reserved = [free]
        let (_, first) = launch()
        let (window, model) = try present(first)
        let shot = model.rows[1].id
        for (id, combo, old) in [("host.search", free, j), ("host.search", s, j), (shot, j, s)] as [(ActionID, KeyCombo, KeyCombo)] {
            record(id, combo, in: model)
            #expect(model.recorder.failure?.reason == "组合键不可用" && model.drafts[id]?.combo == old)
            #expect(model.notice == "\(combo.spokenText) 没有设成，组合键不可用")
            model.recorder.cancel()
        }
        // 另一行关着就不算撞；重新打开后两行里有一行用不了。
        model.set(shot, on: false)
        record("host.search", s, in: model)
        #expect(model.drafts["host.search"]?.combo == s && model.isBlocked(shot))
        model.set(shot, on: true)
        #expect(model.isBlocked(shot) != model.isBlocked("host.search"))
        window.close()
    }

    @Test func 清掉组合的那行不交出() throws {
        let (_, first) = launch()
        let (window, model) = try present(first)
        model.recorder.begin("host.search", "搜索")
        model.recorder.press(KeyCombo(51))
        #expect(model.drafts["host.search"] == nil && Set(model.chosen.keys) == [model.rows[1].id])
        #expect(model.notice == "已清除 \(j.spokenText)")
        window.close()
    }

    // MARK: 真实按键

    @Test func 在窗里按键改组合_回车即开始() async throws {
        let (app, first) = launch()
        let (window, model) = try present(first)
        #expect(await eventually { window.isKeyWindow })
        func isCapturing(_ view: NSView) -> Bool { view is KeyCaptureView || view.subviews.contains(where: isCapturing) }
        #expect(await eventually { window.contentView.map(isCapturing) == true })
        model.recorder.begin("host.search", "搜索")
        press(5, "g", [.control, .option, .command], in: window)
        #expect(model.drafts["host.search"]?.combo == free && model.recorder.recording == nil && app.hotkeys.bindings.isEmpty)
        press(36, "\r", in: window)
        #expect(await eventually { !self.outcomes.isEmpty })
        guard case .started(let chosen, _) = outcomes.first else { Issue.record("没有开始"); return }
        #expect(chosen["host.search"]??.combo == free)
    }
}
