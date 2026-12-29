import AppKit
@testable import ClipboardHistory
import CommandRouting
import Contracts
import Foundation
import Hotkeys
import PluginRuntime
@testable import Popdo
import SwiftUI
import Synchronization
import Testing
@testable import WindowsLayout

/// 内存里的系统注册表。
@MainActor private final class Keys: HotkeyRegistrar {
    private var handlers: [KeyCombo: @MainActor (Bool) -> Void] = [:]
    var reserved: Set<KeyCombo> = []
    var combos: Set<KeyCombo> { Set(handlers.keys) }
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) { handlers[combo] = handler }
    func unregister(_ combo: KeyCombo) { handlers[combo] = nil }
}
/// 要「只用 OCR」提供的能力。
@MainActor private final class Needy: Component {
    nonisolated static let manifest = ComponentManifest(id: "need.one", title: "缺搭档的", enabledByDefault: false, actions: [ActionDescriptor(id: "need.go", title: "要搭档", requires: ["test.power"])])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}
@MainActor private final class Giver: Component {
    nonisolated static let manifest = ComponentManifest(id: "need.two", title: "搭档", enabledByDefault: false, actions: [ActionDescriptor(id: "need.other", title: "别的")], provides: ["test.power"])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 记下问了什么，按标题答；没写答案就是取消。不弹窗。
@MainActor private final class Desk: Prompts {
    var asked: [String] = [], answers: [String: Answer] = [:]
    func ask(_ question: Question) async -> Answer { asked.append(question.title); return answers[question.title] ?? Answer(button: "cancel") }
}
/// 不碰用户剪贴板的替身，只数读了几次。
private final class Feed: PasteboardFeed {
    private let count = Mutex(0)
    var reads: Int { count.withLock { $0 } }
    let changeCount = 1, access = PasteboardAccess.allowed
    func snapshot(expecting count: Int, admit: @escaping @Sendable (PasteboardHeader) -> Bool) async -> PasteboardRead { self.count.withLock { $0 += 1 }; return .rejected }
    func types(expecting count: Int) async -> Set<String>? { nil }
    func write(_ items: [PasteboardWrite]) async -> Int? { nil }
    func openPrivacySettings() {}
}
/// 电脑上开着哪些应用，由测试说。
@MainActor private final class Apps: AppDirectory {
    var running: Set<String> = [], front: AppIdentity?
    let tilesByDragging = false
    func identity(of process: Int32) -> AppIdentity? { nil }
    func onFrontChange(_ body: @escaping @MainActor (AppIdentity) -> Void) -> Contracts.Subscription { Contracts.Subscription {} }
    func installed(_ bundleID: String) -> (name: String, icon: NSImage)? { nil }
    func identity(at url: URL) -> AppIdentity? { nil }
}

/// 首次打开的用途四格。窗口不上屏，确认由替身回答。
@MainActor @Suite(.serialized) final class 用途选择 {
    private let folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk(), keys = Keys(), permissions = NoPermissions()
    private lazy var defaults = UserDefaults(suiteName: folder.appending(path: "defaults").path)!
    private var asked: [ComponentID] = [], refused: Set<ComponentID> = [], told: [String] = []
    /// 真要弹的提示只记下来，一律当作取消。
    private func quiet(_ app: Composition) -> Composition {
        app.dialogs.present = { [weak self] alert, _ in self?.told.append(alert.messageText); return .cancel }
        return app
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private let j = KeyCombo(38, [.control, .command]), s = KeyCombo(1, [.control, .command])
    private let usual: Set<ComponentID> = ["search.apps", "search.files", "capture.shot", "capture.editor", "capture.pin", "ocr.text", "translate.system", "shortcuts.map", "phrases.list"]
    private func launch() -> Composition {
        quiet(Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: permissions, focus: desk.focus, registrar: keys))
    }
    private func model(_ app: Composition, isFirst: Bool = true) -> FirstRunModel {
        FirstRunModel(center: app.center, hotkeys: app.hotkeys, isFirst: isFirst, hasSetKeys: app.vault.hasSaved("host.hotkeys"), isEnabled: app.runtime.isOn) { [unowned self] id in
            guard id == "clipboard.history" || id == "windows.layout" else { return Consent() }
            asked.append(id); return refused.contains(id) ? nil : Consent()
        }
    }
    private func on(_ app: Composition) -> Set<ComponentID> { Set(app.center.catalog.components.filter { !$0.isShared && app.runtime.isOn($0.id) }.map(\.id)) }
    private func on(_ model: FirstRunModel) -> Set<ComponentID> { Set(model.features.flatMap(\.parts).map(\.id).filter(model.isChosen)) }

    // MARK: 用途

    @Test func 四种用途选中的组件_都不直接要权限() {
        let app = launch(), model = model(app)
        #expect(model.purposes == [.recommended, .search, .shots, .custom] && model.purposes.map(\.title) == ["推荐", "只用搜索", "截图与标注", "自选"])
        #expect(model.purpose == .recommended && on(model) == usual && model.choice == FirstRunChoice())   // 推荐就是默认的，什么也不用改
        #expect(model.rows.map(\.title) == ["搜索", "区域截图"])
        model.pick(.search); #expect(on(model) == ["search.apps", "search.files"] && model.rows.map(\.title) == ["搜索"])
        model.pick(.shots); #expect(on(model) == ["capture.shot", "capture.editor", "capture.pin"] && model.rows.map(\.title) == ["区域截图"])
        model.pick(.custom); #expect(on(model) == ["capture.shot", "capture.editor", "capture.pin"])           // 从切过来那一刻的选择起步
        #expect(asked.isEmpty && permissions.asked == 0)
    }
    @Test func 没交付的用途与选出同样东西的不出现() {
        func purposes(_ plugins: PluginID...) -> [Purpose] {
            let only = Composition.registrations.filter { $0.plugin.map(plugins.contains) == true }
            return Purpose.presets(in: Catalog(host: HostComponent.manifest, plugins: Composition.plugins(from: Composition.pluginHeaders, only))).map(\.purpose)
        }
        #expect(purposes("capture").first == .recommended && !purposes("capture").contains(.search) && !purposes("capture").contains(.shots))
        #expect(purposes("capture", "search") == [.recommended, .search, .shots] && purposes("speech").isEmpty)
    }
    @Test func 自选逐个勾_有确认的当场问_取消就不勾() async {
        let app = launch(), model = model(app)
        await model.choose("ocr.text", on: false); #expect(model.isChosen("ocr.text"))        // 不在自选时点不了
        model.pick(.custom)
        await model.choose("ocr.text", on: false); #expect(!model.isChosen("ocr.text") && asked.isEmpty)
        refused = ["clipboard.history"]
        await model.choose("clipboard.history", on: true); #expect(asked == ["clipboard.history"] && !model.isChosen("clipboard.history"))
        refused = []
        await model.choose("clipboard.history", on: true); #expect(asked.count == 2 && model.isChosen("clipboard.history"))
        await model.choose("clipboard.history", on: false); await model.choose("clipboard.history", on: true)
        #expect(asked.count == 2)                                                             // 答应过一次就不再问
        #expect(model.choice == FirstRunChoice(components: ["ocr.text": false, "clipboard.history": true], agreed: ["clipboard.history": Consent()]))
        #expect(on(app) == usual)                                                             // 点「开始」前什么都没改
        model.pick(.recommended); #expect(model.choice == FirstRunChoice())
    }
    @Test func 快捷键跟着勾选_动过的不再跟() async {
        let app = launch(), model = model(app), shot = ActionID("capture.shot.region")
        model.set(shot, on: false); model.pick(.search); model.pick(.shots); #expect(!model.isOn(shot) && model.chosen.isEmpty)
        model.pick(.custom)
        await model.choose("windows.layout", on: true)
        #expect(model.rows.count == 19 && model.chosen.count == 18)                           // 搜索一个都没勾，它那一行不出现
        await model.choose("search.apps", on: true); #expect(model.rows.first?.id == "host.search" && model.isOn("host.search"))
    }
    @Test func 全不勾也可以() async {
        let app = launch(), model = model(app)
        model.pick(.custom)
        for id in usual { await model.choose(id, on: false) }
        #expect(on(model).isEmpty && model.rows.isEmpty && model.chosen.isEmpty && model.choice.components.count == usual.count)
        await finish(app, model)
        #expect(on(app).isEmpty && keys.combos.isEmpty)
        #expect(app.center.actions(for: .empty, target: nil, from: .menu).map(\.id).contains("host.search"))   // 菜单里的搜索、管理功能、设置、退出都在
        #expect(on(launch()).isEmpty)                                                         // 重启不变
    }
    @Test func 缺搭档只说明_不替用户补勾() async {
        let own = [Registration(plugin: "need", components: [Needy.self, Giver.self])]
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: permissions, focus: desk.focus, registrar: keys, registrations: own,
                              plugins: [PluginManifest(id: "need", title: "要搭档的", components: [Needy.manifest, Giver.manifest])])
        let model = model(quiet(app)), feature = model.features[0]
        #expect(model.purposes == [.custom] && model.missing(for: feature) == nil)
        await model.choose("need.one", on: true); #expect(model.missing(for: feature) == "需要搭档" && !model.isChosen("need.two"))
        await model.choose("need.two", on: true); #expect(model.missing(for: feature) == nil)
    }
    @Test func 以前设置过_停在自选_没绑的键不替他绑() async throws {
        let app = launch()
        try app.hotkeys.bind("host.search", to: HotkeyBinding(j))
        try await app.runtime.disable(["ocr.text"])
        let model = model(app, isFirst: false)
        #expect(model.purpose == .custom && on(model) == usual.subtracting(["ocr.text"]) && model.choice == FirstRunChoice())
        #expect(model.isOn("host.search") && !model.isOn("capture.shot.region") && model.chosen == ["host.search": HotkeyBinding(j)])
        await model.choose("windows.layout", on: true); #expect(model.isOn("windows.leftHalf"))   // 这次新勾的照样跟着开
        // 第一次打开、但开关已经改过，也按改过的来。
        #expect(self.model(app).purpose == .custom)
    }

    /// 误关了再从搜索打开：一个键都没设过，开关照样默认开着，不然点「开始」什么也绑不上。
    @Test func 误关后再打开_开关仍是开的_点开始能绑上() async {
        let app = launch()
        app.finishFirstRun(.closed)
        let model = model(app, isFirst: false)
        #expect(model.purpose == .custom && model.isOn("host.search") && model.isOn("capture.shot.region") && model.chosen.count == 2)
        model.pick(.recommended); #expect(model.chosen.count == 2)
        await finish(app, model); #expect(keys.combos == [j, s])
    }
    @Test func 设过又全清掉的_再打开不替他绑() async {
        let app = launch()
        app.hotkeys.apply(["host.search": HotkeyBinding(j)]); app.hotkeys.clear("host.search")
        #expect(model(app, isFirst: false).chosen.isEmpty)
        // 在这扇窗里把开关全拨掉再点「开始」，也算设过。
        let other = Composition(shell: shell, defaults: UserDefaults(suiteName: folder.appending(path: "other").path)!, dataFolder: folder, permissions: permissions, focus: desk.focus, registrar: keys)
        let first = model(quiet(other))
        for row in first.rows { first.set(row.id, on: false) }
        other.finishFirstRun(.started(first.chosen, first.choice))
        #expect(model(other, isFirst: false).chosen.isEmpty && keys.combos.isEmpty)
    }

    // MARK: 开启前确认。走正式登记的那两份，只把询问、剪贴板、应用清单与授权换成替身。

    private let dialogs = Desk(), feed = Feed(), apps = Apps()
    private let history: ComponentID = "clipboard.history", layout: ComponentID = "windows.layout"
    private func consenting() -> (Composition, FirstRunModel) {
        let app = launch()
        var environment = LayoutEnvironment.none; environment.apps = apps
        var clipboard = HistoryEnvironment.system(Composition.deskBoard); clipboard.feed = feed
        app.capabilities.register(.prompts) { [dialogs] _ in dialogs }
        app.capabilities.register(.layoutEnvironment) { [environment] _ in environment }
        app.capabilities.register(.historyEnvironment) { [clipboard] _ in clipboard }
        let model = FirstRunModel(center: app.center, hotkeys: app.hotkeys, isEnabled: app.runtime.isOn) { await app.pluginCenter.agrees(to: $0) }
        model.pick(.custom)
        return (app, model)
    }
    /// 偏好、暂停、授权、剪贴板，一样都没动。
    private func isUntouched(_ app: Composition) -> Bool {
        !app.vault.hasSaved(history) && !app.vault.hasSaved(layout) && !app.hotkeys.isPaused(layout) && permissions.asked == 0 && feed.reads == 0
    }
    @Test func 同意后关窗_什么都没变_以后开启照样问() async {
        apps.running = ["com.knollsoft.Rectangle"]
        dialogs.answers = ["从现在起记录复制的内容？": Answer(button: "start", choice: "30"), "「Rectangle」也在管理窗口": Answer(button: "open", choice: "all")]
        let (app, model) = consenting()
        await model.choose(history, on: true); await model.choose(layout, on: true)
        #expect(model.isChosen(history) && model.isChosen(layout) && dialogs.asked == ["从现在起记录复制的内容？", "「Rectangle」也在管理窗口"])
        #expect(isUntouched(app))
        app.finishFirstRun(.closed)
        #expect(isUntouched(app) && on(app) == usual)
        dialogs.answers = [:]
        #expect(await !app.pluginCenter.open([history]) && dialogs.asked.count == 3 && isUntouched(app))
    }
    @Test func 同意后点开始_照答复落实_不再问_不申请权限() async throws {
        apps.running = ["com.knollsoft.Rectangle"]
        dialogs.answers = ["从现在起记录复制的内容？": Answer(button: "start", choice: "30"), "「Rectangle」也在管理窗口": Answer(button: "open", choice: "all")]
        let (app, model) = consenting()
        await model.choose(history, on: true); await model.choose(layout, on: true)
        #expect(model.rows.contains { $0.id == "windows.leftHalf" })
        app.finishFirstRun(.started(model.chosen, model.choice))
        #expect(await eventually { app.runtime.isOn(self.history) && app.runtime.isOn(self.layout) && !self.desk.focus.isListening })
        let kept = HistoryDesk.load(app.vault.preferences(history, version: HistoryComponent.manifest.settingsVersion)), window = LayoutSettings.load(from: app.vault.preferences(layout, version: 1))
        #expect(kept.consentedAt != nil && kept.policy == Policy(keep: 30) && feed.reads == 1)
        #expect(window.snap == .direct && window.didSetUpKeys && !app.hotkeys.isPaused(layout) && app.hotkeys.bindings["windows.leftHalf"] != nil)
        #expect(dialogs.asked.count == 2 && permissions.asked == 0 && told.isEmpty)
        try await app.runtime.disable([history, layout])
    }
    /// 库还在、一条也没有，设置重置过：勾选时选的值只记着，关窗后库里的策略不变。
    @Test func 以前用过_选了值又关窗_库里的策略不变_点开始才改() async throws {
        dialogs.answers = ["从现在起记录复制的内容？": Answer(button: "start", choice: "365")]
        let (app, model) = consenting(), folder = try app.data.directory(for: history, kind: .content), store = HistoryStore(folder: folder)
        func policy() async throws -> Policy { let store = HistoryStore(folder: folder), found = try await store.open(); await store.close(); return found }
        try await store.open(Policy(keep: 30))
        await store.close()
        await model.choose(history, on: true)
        #expect(model.isChosen(history) && dialogs.asked == ["从现在起记录复制的内容？"] && isUntouched(app))
        app.finishFirstRun(.closed)
        #expect(try await policy() == Policy(keep: 30) && isUntouched(app))
        // 取消的不算答应。
        dialogs.answers = [:]
        let again = FirstRunModel(center: app.center, hotkeys: app.hotkeys, isEnabled: app.runtime.isOn) { await app.pluginCenter.agrees(to: $0) }
        again.pick(.custom)
        await again.choose(history, on: true)
        #expect(!again.isChosen(history) && isUntouched(app))
        dialogs.answers = ["从现在起记录复制的内容？": Answer(button: "start", choice: "365")]
        await again.choose(history, on: true)
        app.finishFirstRun(.started(again.chosen, again.choice))
        #expect(await eventually { app.runtime.isOn(self.history) && !self.desk.focus.isListening })
        try await app.runtime.disable([history])
        #expect(try await policy() == Policy(keep: 365) && dialogs.asked.count == 3)
    }
    @Test func 选了只用菜单_不列它的键_点开始才暂停() async throws {
        apps.running = ["com.knollsoft.Rectangle"]
        dialogs.answers = ["「Rectangle」也在管理窗口": Answer(button: "open", choice: "menu")]
        let (app, model) = consenting()
        await model.choose(layout, on: true)
        #expect(model.isChosen(layout) && model.rows.map(\.id) == ["host.search", "capture.shot.region"] && isUntouched(app))
        app.finishFirstRun(.started(model.chosen, model.choice))
        #expect(await eventually { app.runtime.isOn(self.layout) && !self.desk.focus.isListening } && app.hotkeys.isPaused(layout) && dialogs.asked.count == 1)
        try await app.runtime.disable([layout])
    }
    @Test func 没有同类工具_不用问也只是草稿_取消就不勾() async throws {
        let (app, model) = consenting()
        await model.choose(layout, on: true); await model.choose(history, on: true)
        #expect(model.isChosen(layout) && !model.isChosen(history) && dialogs.asked == ["从现在起记录复制的内容？"] && isUntouched(app))
        #expect(!model.rows.contains { $0.id == "windows.leftHalf" })                          // 默认不占任何键（WIN-01）
        // 点「开始」时情况变了：没问过的这一句当面问，不替他答应。
        apps.running = ["com.knollsoft.Rectangle"]
        app.finishFirstRun(.started(model.chosen, model.choice))
        #expect(await eventually { self.dialogs.asked.last == "「Rectangle」也在管理窗口" && !self.desk.focus.isListening } && !app.runtime.isOn(layout) && isUntouched(app))
    }

    // MARK: 贴在哪扇窗上、启动时开哪扇

    @Test func 询问贴在正在操作的那扇窗上() {
        let first = UnseenWindow(), settings = UnseenWindow()
        #expect(DialogHost.parent(among: [first, settings]) === first && DialogHost.parent(among: [nil, settings]) === settings && DialogHost.parent(among: [nil, nil]) == nil)
        settings.hasKeyboard = true; #expect(DialogHost.parent(among: [first, settings]) === settings)
        settings.hasKeyboard = false; first.hasKeyboard = true; #expect(DialogHost.parent(among: [first, settings]) === first)
    }
    @Test func 登录时带起来的_有事也不开窗() {
        let app = launch(), settings = app.makeSettings(autosaveName: "")
        app.openAtLaunch(settings, atLogin: true)                                              // 首次打开还没处理
        #expect(app.firstRun.window == nil && settings.window == nil && !defaults.bool(forKey: "host.welcomed"))
        defaults.set(Data("坏的".utf8), forKey: "preferences.host.switches")
        let broken = launch(), other = broken.makeSettings(autosaveName: "")
        broken.openAtLaunch(other, atLogin: true)
        #expect(broken.pluginCenter.showsOverview && broken.firstRun.window == nil && other.window == nil)
        #expect(MenuContent(center: broken.center, shortcut: { _ in nil }, runtime: broken.runtime, vault: broken.vault).needsAttention)   // 菜单栏图标会提醒
    }
    @Test func 启动事件里有没有登录项的标记() {
        func event(_ id: AEEventID, _ mark: OSType?) -> NSAppleEventDescriptor {
            let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: id, targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            if let mark { event.setParam(NSAppleEventDescriptor(enumCode: mark), forKeyword: keyAEPropData) }
            return event
        }
        #expect(AppDelegate.isAtLogin(event(kAEOpenApplication, keyAELaunchedAsLogInItem)))
        #expect(!AppDelegate.isAtLogin(event(kAEOpenApplication, nil)) && !AppDelegate.isAtLogin(event(kAEOpenApplication, keyAELaunchedAsServiceItem)))
        #expect(!AppDelegate.isAtLogin(event(kAEReopenApplication, keyAELaunchedAsLogInItem)) && !AppDelegate.isAtLogin(nil))
    }

    // MARK: 开始

    /// 开和关都要等，等到开关与键都到位。
    private func finish(_ app: Composition, _ model: FirstRunModel) async {
        let wanted = on(model), chosen = Set(model.chosen.values.compactMap { $0?.combo })
        app.finishFirstRun(.started(model.chosen, model.choice))
        #expect(await eventually { self.on(app) == wanted && self.keys.combos == chosen && !self.desk.focus.isListening } && told.isEmpty)
    }
    @Test func 点开始才改开关与键_重启后不变() async {
        let app = launch(), model = model(app)
        model.pick(.search)
        #expect(on(app) == usual && keys.combos.isEmpty)
        await finish(app, model)
        #expect(on(app) == ["search.apps", "search.files"] && keys.combos == [j] && defaults.bool(forKey: "host.welcomed"))
        #expect(on(launch()) == ["search.apps", "search.files"])
        #expect(permissions.asked == 0)
    }
    @Test func 截图与标注_只开截图三项() async {
        let app = launch(), model = model(app)
        model.pick(.shots); await finish(app, model)
        #expect(on(app) == ["capture.shot", "capture.editor", "capture.pin"] && keys.combos == [s])
        #expect(app.favorites.visible == ["host.search", "capture.shot.region"])                // 菜单常用项跟着少，没有失效的
        let again = launch()
        #expect(on(again) == on(app) && again.hotkeys.bindings == ["capture.shot.region": HotkeyBinding(s)] && keys.combos == [s])
    }
    @Test func 直接关窗_推荐的开着_一个键也没有() {
        let app = launch()
        app.finishFirstRun(.closed)
        #expect(on(app) == usual && keys.combos.isEmpty && defaults.bool(forKey: "host.welcomed"))
        let again = launch()
        #expect(on(again) == usual && again.hotkeys.bindings.isEmpty && keys.combos.isEmpty)
    }

    // MARK: 界面

    private struct Page: View {
        let model: FirstRunModel
        var body: some View { FirstRunView(model: model) {}.background(.page) }
    }
    @Test func 方格与自选行的文字() async throws {
        let app = launch(), model = model(app), page = Offstage(Page(model: model), width: 520)
        for text in ["用途", "推荐", "只用搜索", "截图与标注", "自选", "截图，已选", "剪贴板，未选", "开始"] { #expect(page.texts.contains(text), "缺 \(text)") }
        page.labeled("自选")?.press()
        #expect(await eventually { page.texts.contains("截图：贴图") } && model.purpose == .custom)
        page.labeled("截图：贴图")?.press()
        #expect(await eventually { !model.isChosen("capture.pin") })
    }
    @Test func 窗口跟着内容变高_顶边不动_出了屏幕才上移() {
        let old = CGRect(x: 100, y: 300, width: 520, height: 400), screen = CGRect(x: 0, y: 0, width: 1440, height: 860)
        #expect(FirstRunWindow.frame(old, height: 500, in: screen) == CGRect(x: 100, y: 200, width: 520, height: 500))
        #expect(FirstRunWindow.frame(old, height: 300, in: screen) == CGRect(x: 100, y: 400, width: 520, height: 300))
        #expect(FirstRunWindow.frame(old, height: 800, in: screen) == CGRect(x: 100, y: 0, width: 520, height: 800))
        #expect(FirstRunWindow.frame(old, height: 1000, in: screen).maxY == 860)
    }
}

/// 要真的窗口与键盘：不靠系统的「键盘导航」，只用键盘走完首次打开与常用项。
@MainActor @Suite(.serialized, .ownsScreen) final class 首次用途与常用项的键盘 {
    private let folder = temporaryFolder(), desk = FakeDesk(), keys = Keys(), item = LoginDesk(), defaults = UserDefaults.fresh
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func launch() -> Composition {
        Composition(shell: RecordingShell(), defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus, registrar: keys, loginItem: item)
    }
    private func focus(_ window: NSWindow) -> String { (window.firstResponder as? NSControl)?.accessibilityLabel() ?? "" }
    private func key(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) async {
        press(code, characters, modifiers, in: window); try? await Task.sleep(for: .milliseconds(80))
    }
    /// 一直按 Tab 到停在那一个上。
    private func tab(to name: String, in window: NSWindow) async -> Bool {
        for _ in 0..<30 { await key(48, "\t", in: window); if focus(window) == name { return true } }
        return false
    }

    @Test func 首次打开只用键盘_换用途_勾组件_开始() async throws {
        let app = launch(); app.attachDialogs { [weak app] in app?.firstRun.window }
        app.firstRun.present()
        let window = try #require(app.firstRun.window), model = try #require(app.firstRun.model); defer { app.firstRun.window?.close() }
        try #require(await eventually { window.isKeyWindow }); try await Task.sleep(for: .milliseconds(200))
        let top = window.frame.maxY
        for _ in 0..<4 where model.purpose == .recommended { await key(48, "\t", in: window); await key(124, "\u{F703}", [.function, .numericPad], in: window) }
        #expect(model.purpose == .search)
        await key(124, "\u{F703}", [.function, .numericPad], in: window); #expect(model.purpose == .shots)
        await key(124, "\u{F703}", [.function, .numericPad], in: window); #expect(model.purpose == .custom)
        #expect(await eventually { window.frame.height == window.contentView?.fittingSize.height && window.frame.height > 600 } && window.frame.maxY == top)   // 窗口跟着内容变高，顶边不动
        #expect(await tab(to: "OCR：OCR", in: window)); await key(49, " ", in: window)
        #expect(await eventually { model.isChosen("ocr.text") })
        // 要确认的贴在这扇窗上；取消就不勾，也没有读剪贴板。
        #expect(await tab(to: "剪贴板：历史", in: window)); press(49, " ", in: window)
        try await click("取消", in: "从现在起记录复制的内容？"); #expect(!model.isChosen("clipboard.history"))
        await key(36, "\r", in: window)
        #expect(await eventually { app.firstRun.window == nil && !app.runtime.isOn("translate.system") } && app.runtime.isOn("ocr.text") && !app.runtime.isOn("clipboard.history"))
        #expect(await eventually { self.keys.combos.count == 1 && !self.desk.focus.isListening })
    }

    /// 两扇窗都开着时，跟着键盘在哪扇走。
    @Test func 设置窗也开着_询问贴在正在操作的那扇() async throws {
        let app = launch(), settings = app.makeSettings(autosaveName: "")
        app.firstRun.present(); defer { app.firstRun.window?.close() }
        let first = try #require(app.firstRun.window)
        #expect(await eventually { first.isKeyWindow } && app.dialogs.window() === first)
        settings.present("general"); defer { settings.window?.close() }
        let other = try #require(settings.window)
        #expect(await eventually { other.isKeyWindow } && app.dialogs.window() === other)
        first.makeKeyAndOrderFront(nil)
        #expect(await eventually { first.isKeyWindow } && app.dialogs.window() === first)
    }

    @Test func 常用项用键盘排序与取消_拖动换位() async throws {
        let app = launch(), settings = app.makeSettings(autosaveName: "")
        settings.present("general")
        let window = try #require(settings.window); defer { window.close() }
        try #require(await eventually { window.isKeyWindow && window.firstResponder is NSTableView }); try await Task.sleep(for: .milliseconds(200))
        let store = app.favorites, before = store.visible
        #expect(await tab(to: "登录时启动", in: window)); await key(49, " ", in: window)
        #expect(item.requests == [true] && item.status == .on)
        await key(48, "\t", in: window)
        await key(125, "\u{F701}", in: window); await key(125, "\u{F701}", .option, in: window)     // 停在第一行，往下挪一位
        #expect(store.visible == [before[1], before[0], before[2], before[3]])
        await key(126, "\u{F700}", .option, in: window); #expect(store.visible == before)
        await key(51, "\u{7F}", in: window); #expect(store.visible == Array(before.dropFirst()))
        store.pin(before[0]); try await Task.sleep(for: .milliseconds(100))

        // 拖把手：最后一行往上一格。
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        func grips(_ node: NSObject, _ depth: Int = 0) -> [CGRect] {
            let label = node.responds(to: Selector(("accessibilityLabel"))) ? node.value(forKey: "accessibilityLabel") as? String : nil
            if label == "拖动排序", let frame = (node.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue { return [frame] }
            guard depth < 40, node.responds(to: Selector(("accessibilityChildren"))) else { return [] }
            return (node.value(forKey: "accessibilityChildren") as? [NSObject] ?? []).flatMap { grips($0, depth + 1) }
        }
        #expect(await eventually { grips(window).count == 4 })
        let old = store.visible, grip = window.convertFromScreen(try #require(grips(window).last)), start = CGPoint(x: grip.midX, y: grip.midY)
        func mouse(_ type: NSEvent.EventType, _ up: CGFloat) async {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: start.x, y: start.y + up), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!)
            try? await Task.sleep(for: .milliseconds(30))
        }
        await mouse(.leftMouseDown, 0); for up in stride(from: 8.0, through: 40, by: 8) { await mouse(.leftMouseDragged, up) }
        #expect(store.visible == old)                                                             // 松手才存
        await mouse(.leftMouseUp, 40)
        #expect(await eventually { store.visible == [old[0], old[1], old[3], old[2]] })
    }
}
