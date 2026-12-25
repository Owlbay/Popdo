import AppKit
@testable import ClipboardHistory
import Contracts
import ExternalRequests
import Hotkeys
@testable import MacToolkit
import Providers
import SwiftUI
import Synchronization
import Testing

/// 不碰用户剪贴板的替身。
private final class Feed: PasteboardFeed {
    private let board = Mutex((count: 1, content: PasteboardSnapshot(), reads: 0))
    var reads: Int { board.withLock { $0.reads } }
    func copy(_ content: PasteboardSnapshot) { board.withLock { $0.count += 1; $0.content = content } }
    var changeCount: Int { board.withLock { $0.count } }
    let access = PasteboardAccess.allowed
    func snapshot(expecting count: Int, admit: @escaping @Sendable (PasteboardHeader) -> Bool) async -> PasteboardRead {
        guard admit(PasteboardHeader(types: ["public.utf8-plain-text"])) else { return .rejected }
        return board.withLock { $0.reads += 1; return $0.count == count ? .content($0.content) : .changed }
    }
    func types(expecting count: Int) async -> Set<String>? { nil }
    func write(_ items: [PasteboardWrite]) async -> Int? { nil }
    func openPrivacySettings() {}
}
@MainActor private final class Fronts: FrontApps {
    let current: String? = "com.example.editor", running: [ExcludedApp] = []
    func observe(_ body: @escaping @MainActor (String?) -> Void) -> Subscription { Subscription() }
    func icon(of bundleID: String) -> NSImage? { nil }
    func app(at url: URL) -> ExcludedApp? { nil }
}
/// 手动走的时钟与定时器。
@MainActor private final class Clock {
    private nonisolated let time = Mutex(Date())
    nonisolated var now: Date { time.withLock { $0 } }
    nonisolated func advance(days: Double) { time.withLock { $0 += days * 86400 } }
    private var timers: [UUID: @MainActor () -> Void] = [:]
    func every(_ body: @escaping @MainActor () -> Void) -> Subscription {
        let id = UUID()
        timers[id] = body
        return Subscription { [weak self] in self?.timers[id] = nil }
    }
    func tick() { for body in timers.values { body() } }
}
/// 记下问了什么，按测试说的答；不弹窗。
@MainActor private final class Desk: Prompts, Notices {
    var asked: [Question] = [], answer = Answer(button: "cancel"), notices: [Notice] = [], buttons: [(@MainActor () -> Void)?] = []
    func ask(_ question: Question) async -> Answer { asked.append(question); return answer }
    func show(_ notice: Notice, onButton: (@MainActor () -> Void)?) { notices.append(notice); buttons.append(onButton) }
    func dismiss(key: String) {}
}
/// 内存里的系统注册表，不向系统占任何键。
@MainActor private final class Keys: HotkeyRegistrar {
    let reserved: Set<KeyCombo> = []
    private var handlers: [KeyCombo: @MainActor (Bool) -> Void] = [:]
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) { handlers[combo] = handler }
    func unregister(_ combo: KeyCombo) { handlers[combo] = nil }
    func press(_ combo: KeyCombo) { handlers[combo]?(true); handlers[combo]?(false) }
}
private struct NoSecrets: SecretStore {
    func read(_ id: String) async throws(ExternalError) -> Secret { throw .noSecret }
    func write(_ secret: Secret, _ id: String) async -> Bool { false }
    func delete(_ id: String) async -> Bool { false }
    func ids() async -> [String]? { [] }
}
/// 不显示的面板。
@MainActor private final class UnseenPanel: HistoryPanelShowing {
    let model: HistoryPanelModel
    var onClose: () -> Void = {}
    init(_ model: HistoryPanelModel) { self.model = model }
    func show() {}
    func close() { onClose() }
}
/// 以后才合入的图片动作（识字）：只要声明了 `.resultPanel`，历史这边什么都不用改。
@MainActor private final class Reader: Component {
    static var received: Content.Kind?
    nonisolated static let manifest = ComponentManifest(id: "test.reader", title: "读图", enabledByDefault: true, actions: [
        ActionDescriptor(id: "test.read", title: "读图", accepts: [.image], entries: [.resultPanel], placement: .init(.more, 90)),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { Self.received = call.input.kind; return .empty }
    func shutdown() async throws(ActionError) {}
}

/// 用正式的登记表走一遍各处接线。不显示任何窗口，只把剪贴板、时钟、询问、提示、按键与钥匙串换成替身。
@MainActor @Suite(.serialized) final class 剪贴板历史装配 {
    private let id: ComponentID = "clipboard.history", folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk()
    private let feed = Feed(), clock = Clock(), dialogs = Desk(), keys = Keys()
    init() { desk.windows = { [] }; desk.isActive = false; Reader.received = nil }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch(_ extra: [Registration] = [], _ plugins: [PluginManifest] = []) throws -> Composition {
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"),
                              permissions: NoPermissions(), focus: desk.focus, registrar: keys, secrets: NoSecrets(),
                              registrations: Composition.registrations + extra, plugins: Composition.plugins + plugins)
        app.capabilities.register(.prompts) { [dialogs] _ in dialogs }
        app.capabilities.register(.notices) { [dialogs] _ in dialogs }
        app.capabilities.register(.historyEnvironment) { [feed, clock, fronts = Fronts()] _ in
            HistoryEnvironment(feed: feed, frontApps: fronts, fileExists: { _ in true }, now: { clock.now }, every: { _, _, body in clock.every(body) })
        }
        app.center.onFailure = { Issue.record("不该弹窗：\($0) \($1)") }   // 正式的会真的弹出来
        app.resumer.start()         // 整个 `app.launch()` 还会接系统服务，这里只要恢复这一样
        return app
    }
    private func history(_ app: Composition) -> HistoryComponent? { app.runtime.liveInstance(of: id) as? HistoryComponent }
    /// 像用户那样打开开关并答应，等它真的记录起来。
    private func enable(_ app: Composition) async throws -> HistoryComponent {
        dialogs.answer = Answer(button: "start", choice: "7")
        await app.pluginCenter.open([id])
        #expect(await eventually { self.history(app)?.state == .recording })
        dialogs.asked = []; dialogs.answer = Answer(button: "cancel")
        return try #require(history(app))
    }
    /// 停下来，再等设置区那一次短暂开库也关掉，才好删临时目录。
    private func finish(_ app: Composition) async throws {
        try await app.runtime.disable([id])
        for _ in 0..<5 { await Task.yield() }
        guard let database = app.data.existingDirectory(for: id, kind: .content) else { return }
        await Turn.take(database); Turn.pass(database)
    }
    private func copy(_ content: PasteboardSnapshot, _ history: HistoryComponent) async throws {
        let count = try await history.summary().count
        feed.copy(content); clock.tick()
        for _ in 0..<1000 where try await history.summary().count == count { try await Task.sleep(for: .milliseconds(2)) }
        #expect(try await history.summary().count == count + 1)
    }
    private func menu(_ app: Composition) -> (NSMenu, MenuContent) {
        let menu = NSMenu(), content = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime)
        content.menuNeedsUpdate(menu)
        return (menu, content)
    }

    // MARK: 设置区

    /// 真的设置窗内容，放在从不显示的窗口里。
    private func settings(_ app: Composition, _ body: (SidebarModel, NSWindow) async throws -> Void) async throws {
        let model = app.makeSettings(autosaveName: "").model
        app.pluginCenter.start(); app.shortcuts.start()
        let window = UnseenWindow(NSHostingView(rootView: TapSettingsView(model: model) { _ in }.shortcutControls(app.shortcuts)), size: CGSize(width: 820, height: 680))
        NSApp.accessibilitySetValue(true, forAttribute: .enhanced)      // 像旁白那样声明一声，SwiftUI 才建无障碍树
        defer {
            NSApp.accessibilitySetValue(false, forAttribute: .enhanced)
            model.close(); window.contentView = nil; app.pluginCenter.stop(); app.shortcuts.stop()
        }
        model.open("clipboard")
        try await body(model, window)
    }
    private func read(_ element: NSObject, _ name: String, _ old: NSAccessibility.Attribute) -> Any? {
        if element.responds(to: Selector(name)) { return element.perform(Selector(name))?.takeUnretainedValue() }
        let legacy = NSSelectorFromString("accessibilityAttributeValue:")
        return element.responds(to: legacy) ? element.perform(legacy, with: old.rawValue)?.takeUnretainedValue() : nil
    }
    private func nodes(_ element: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 40 else { return [] }
        return [element] + (read(element, "accessibilityChildren", .children) as? [NSObject] ?? []).flatMap { nodes($0, depth: depth + 1) }
    }
    private func names(_ node: NSObject) -> [String] {
        [read(node, "accessibilityLabel", .description), read(node, "accessibilityTitle", .title), read(node, "accessibilityValue", .value)].compactMap { $0 as? String }.filter { !$0.isEmpty }
    }
    /// 这个名字的元素在屏幕坐标里的位置；没有为 nil。
    private func frame(_ name: String, _ window: NSWindow) -> CGRect? {
        window.contentView?.layoutSubtreeIfNeeded()
        return nodes(window).last { names($0).contains(name) }.flatMap { ($0.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue }
    }
    /// 这个名字的元素离页面顶多远；没有为 nil。
    private func top(_ name: String, _ window: NSWindow) -> CGFloat? { frame(name, window).map { window.frame.maxY - $0.maxY } }
    private func press(_ name: String, _ role: NSAccessibility.Role, _ window: NSWindow) throws {
        let node = try #require(nodes(window).first { read($0, "accessibilityRole", .role) as? String == role.rawValue && names($0).contains(name) }, "\(nodes(window).flatMap(names))")
        let press = Selector(("accessibilityPerformPress"))
        _ = unsafeBitCast(node.method(for: press), to: (@convention(c) (NSObject, Selector) -> Bool).self)(node, press)
    }

    @Test func 设置区在功能页里的位置_开关与状态行按得动() async throws {
        let app = try launch()
        try await settings(app) { _, window in
            #expect(await eventually { self.top("没有记录", window) != nil }, "\(nodes(window).flatMap(names))")
            #expect(top("正在记录", window) == nil && top("保存时间", window) == nil && history(app) == nil)   // 看一眼不把组件拉起来
            dialogs.answer = Answer(button: "start", choice: "30")
            try press("开启剪贴板", .checkBox, window)
            #expect(await eventually { self.top("正在记录", window) != nil && self.top("保存时间", window) != nil })
            #expect(top("占用空间", window) == nil)          // 还没有记录
            try await copy(PasteboardSnapshot(text: "一条"), #require(history(app)))
            #expect(await eventually { self.top("清理…", window) != nil })
            // 次序照画板 ClipSettings：状态行、两行动作、保存、占用空间、不记录。
            let order = ["正在记录", "剪贴板历史", "暂停或继续记录", "保存时间", "最多条数", "最大容量", "占用空间", "清理…", "不记录"].map { top($0, window) ?? -1 }
            #expect(order == order.sorted() && order[0] > 0, "\(order)")
            #expect(HistoryDesk.load(app.vault.preferences(id, version: HistoryComponent.manifest.settingsVersion)).policy == Policy(keep: 30))
            try press("暂停", .button, window)
            #expect(await eventually { self.top("已暂停记录", window) != nil } && history(app)?.state == .paused)
            try press("继续", .button, window)
            #expect(await eventually { self.top("正在记录", window) != nil } && history(app)?.state == .recording)
            try press("开启剪贴板", .checkBox, window)
            #expect(await eventually { self.history(app) == nil && self.top("正在记录", window) == nil })
        }
        try await finish(app)
    }
    @Test func 键帽绑上就能用_暂停后有一句提示() async throws {
        let app = try launch(), history = try await enable(app), combo = KeyCombo(9, [.control, .command])
        let listed = app.center.catalog.component(id)?.actions.filter { $0.entries.contains(.hotkey) }.map(\.title)
        #expect(listed == ["剪贴板历史", "暂停或继续记录"])
        #expect(app.shortcut("clipboard.history.toggle") == nil)            // 不替用户绑
        try app.hotkeys.bind("clipboard.history.toggle", to: HotkeyBinding(combo, hold: false))
        #expect(app.shortcut("clipboard.history.toggle") == combo)
        keys.press(combo)
        #expect(await eventually { history.state == .paused && self.dialogs.notices.map(\.title) == ["已暂停记录"] })
        keys.press(combo)
        #expect(await eventually { history.state == .recording && self.dialogs.notices.last?.title == "已继续记录" })
        try await app.runtime.disable([id])
        keys.press(combo)
        #expect(app.shortcut("clipboard.history.toggle") == nil && self.history(app) == nil)
    }

    // MARK: 开启前确认

    @Test func 开启前问一次_不答应就不开_同意过不再问() async throws {
        let app = try launch()
        await app.pluginCenter.open([id])
        #expect(dialogs.asked.map(\.title) == ["从现在起记录复制的内容？"] && !app.runtime.isOn(id) && history(app) == nil && feed.reads == 0)
        #expect(HistoryDesk.load(app.vault.preferences(id, version: HistoryComponent.manifest.settingsVersion)).consentedAt == nil && app.data.existingDirectory(for: id, kind: .content) == nil)
        let question = try #require(dialogs.asked.first)
        // 画板 ClipFirst。
        #expect(question.rows.map(\.title) == ["记录", "跳过", "保存", "注意"] && question.choice?.options.map(\.title) == ["1 天", "7 天", "30 天", "90 天", "1 年", "不限时间"] && question.choice?.selected == "7")
        #expect(question.buttons.map(\.title) == ["取消", "开始记录"])
        dialogs.asked = []; dialogs.answer = Answer(button: "start", choice: "1")
        await app.pluginCenter.open([id])
        #expect(await eventually { self.history(app)?.state == .recording } && dialogs.asked.count == 1)
        #expect(history(app)?.settings.policy == Policy(keep: 1))
        #expect(try await history(app)?.summary().count == 0)               // 之前复制的不补录
        try await app.runtime.disable([id])
        await app.pluginCenter.open([id])
        #expect(await eventually { self.history(app)?.state == .recording } && dialogs.asked.count == 1)
        try await finish(app)
    }

    @Test func 正式的环境读得到磁盘余量() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(try #require(HistoryEnvironment.system(Composition.deskBoard).freeSpace(folder)) > 0)
    }
    /// 开关没关，设置重置过，再从菜单打开：有记录就沿用库里的策略，不给选。
    @Test func 开着时重置设置_再从菜单打开_看到现有策略_同意后不变() async throws {
        let app = try launch(), first = try await enable(app), mine = Policy(keep: 365, count: 5000, megabytes: nil)
        var alerts: [String] = []
        app.dialogs.present = { alert, _ in alerts.append(alert.informativeText); return .alertFirstButtonReturn }
        try await HistoryDesk(live: first, preferences: app.vault.preferences(id, version: HistoryComponent.manifest.settingsVersion), folder: app.data.existingDirectory(for: self.id, kind: .content)).apply { $0.policy = mine }
        try await copy(PasteboardSnapshot(text: "重置前就有的"), first)
        await app.pluginCenter.resetPreferences(id)
        #expect(app.runtime.isOn(id) && !app.vault.hasSaved(id))
        // 说清楚哪些不变，别的功能没有后半句。
        #expect(alerts == ["设置回到默认，它的窗口会关闭。快捷键不变，已有历史的保存时间和上限不变。"])
        #expect(PluginCenterDialogs.reset("capture.shot", "截图").informativeText == "设置回到默认，它的窗口会关闭。快捷键不变。")
        let history = try #require(try app.runtime.activate(id).0 as? HistoryComponent)
        #expect(history !== first && history.state == .needsConsent)
        var panel: UnseenPanel?
        history.makePanel = { let new = UnseenPanel($0); panel = new; return new }
        dialogs.answer = Answer(button: "start", choice: "7")
        let opening = Task { try await app.center.start(Invocation(action: "clipboard.history.open", source: .menu)).value.get() }
        #expect(await eventually { panel?.model.rows.map(\.title) == ["重置前就有的"] })
        #expect(dialogs.asked.count == 1 && dialogs.asked.first?.choice == nil && dialogs.asked.first?.rows[2].text == "1 年，最多 5,000 条，容量不限，已有 1 条")
        #expect(history.state == .recording && history.settings.policy == mine && history.settings.consentedAt != nil)
        panel?.close()
        _ = try await opening.value
        try await finish(app)
        let store = HistoryStore(folder: try #require(app.data.existingDirectory(for: id, kind: .content)))
        #expect(try await store.open() == mine)
        await store.close()
    }

    // MARK: 菜单与搜索

    @Test func 菜单里的正在记录与已暂停() async throws {
        let app = try launch()
        #expect(!menu(app).0.entries.contains { $0.title.contains("剪贴板历史") || $0.title.contains("记录") })
        _ = try await enable(app)
        var (now, content) = menu(app)
        #expect(Array(now.titles.prefix(3)) == ["剪贴板历史 正在记录", "暂停记录", "-"])     // 画板 ClipMenu
        #expect(now.entries.contains { $0.title == "剪贴板历史" })
        now.update(); #expect(!now.items[0].isEnabled && now.items[1].isEnabled)
        try now.choose("暂停记录")
        #expect(await eventually { self.history(app)?.state == .paused })
        (now, content) = menu(app)
        #expect(Array(now.titles.prefix(3)) == ["剪贴板历史 已暂停", "继续记录", "-"])       // 画板 ClipMenuPaused
        try now.choose("继续记录")
        #expect(await eventually { self.history(app)?.state == .recording })
        withExtendedLifetime(content) {}
        try await app.runtime.disable([id])
        #expect(!menu(app).0.entries.contains { $0.title.contains("记录") })
    }
    @Test func 搜索找得到_没开启时搜不会拉起它_执行就说未开启() async throws {
        let app = try launch()
        func found(_ text: String) throws -> [String] { try #require(app.makeSearchSources().first as? CommandSource).rows(text).map(\.id) }
        // 没开启时列不列由搜索框架定（QCK-04 要列出「未开启」行），这里只管搜的时候不创建实例。
        _ = try found("剪贴板历史")
        #expect(history(app) == nil)
        var told: [String] = []
        let catalog = app.center.catalog
        app.center.onFailure = { told += [FailureNotice.title(for: $0, in: catalog), FailureNotice.text(for: $1, in: catalog, action: $0)] }
        await #expect(throws: ActionError.disabled(id)) { try await app.center.start(Invocation(action: "clipboard.history.open", source: .menu)).value.get() }
        #expect(told == ["没有打开剪贴板历史", "「历史」未开启"] && history(app) == nil)      // `.disabled` 的提示窗带「去开启」
        _ = try await enable(app)
        for text in ["剪贴板历史", "复制历史", "粘贴历史"] { #expect(try found(text).first == "clipboard.history.open", "\(text)") }
        #expect(try found("暂停记录").first == "clipboard.history.pause" && !found("继续记录").contains("clipboard.history.resume"))
        try await finish(app)
    }

    // MARK: 定位

    @Test func 去开启与清理历史停在各自那一行() async throws {
        let app = try launch(), reveal = try #require(app.capabilities.service(.reveal, for: app.ledger.host))
        reveal.reveal(.component(id))
        #expect(shell.calls == ["settings:clipboard"] && app.pluginCenter.landing == SettingsLanding(page: "clipboard", component: id))
        let history = try await enable(app)
        try await copy(PasteboardSnapshot(text: "有记录才有「清理…」"), history)
        history.goToClear()
        #expect(shell.calls.count == 2 && shell.calls.last == "settings:clipboard" && app.pluginCenter.landing == SettingsLanding(page: "clipboard", anchor: "clear"))
        let window = UnseenWindow(size: CGSize(width: 636, height: 300))       // 矮到「占用空间」在屏幕外
        app.pluginCenter.start(); app.shortcuts.start()
        NSApp.accessibilitySetValue(true, forAttribute: .enhanced)
        defer {
            NSApp.accessibilitySetValue(false, forAttribute: .enhanced)
            app.pluginCenter.stop(); app.shortcuts.stop(); window.contentView = nil
        }
        let view = NSHostingView(rootView: FeaturePage(model: app.pluginCenter, shortcuts: app.shortcuts, id: "clipboard").shortcutControls(app.shortcuts))
        window.contentView = view
        func scrolls(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls) }
        /// 「清理…」与页面看得见的那一段，都是屏幕坐标。
        func places() -> (row: CGRect, page: CGRect)? {
            guard let row = frame("清理…", window), let page = scrolls(view).first else { return nil }
            return (row, window.convertToScreen(page.convert(page.bounds, to: nil)))
        }
        // 看得见，而且停在中间，不是碰巧露出来。滚动认的是这一格上沿的分隔线，所以会低半行。
        #expect(await eventually { places().map { $0.page.contains($0.row) && abs($0.row.midY - $0.page.midY) < 30 } ?? false }, "\(String(describing: places()))")
        #expect((scrolls(view).first?.contentView.bounds.minY ?? 0) > 0 && app.pluginCenter.landing == nil)
        try await finish(app)
    }

    // MARK: 关着时的维护与占用

    @Test func 关着时到期的照样清_不创建实例() async throws {
        clock.advance(days: -8)             // 维护用的是真时间，好在最后走到现在
        let app = try launch(), history = try await enable(app)
        try await copy(PasteboardSnapshot(text: "会到期的"), history)
        clock.advance(days: 5)
        try await copy(PasteboardSnapshot(text: "还没到期"), history)
        try await app.runtime.disable([id])
        clock.advance(days: 3)
        let events = SystemEventMonitor(workspace: NotificationCenter(), distributed: NotificationCenter(), local: NotificationCenter())
        app.maintenance.start(events: events, notifications: NotificationCenter())
        let database = try #require(app.data.existingDirectory(for: id, kind: .content))
        /// 库里真的剩几条：按无限长的保存时间看，到期没删的也数得出来。
        func left() async throws -> Int {
            await Turn.take(database); defer { Turn.pass(database) }
            let store = HistoryStore(folder: database)
            try await store.open()
            let count = try await store.summary(Quota.Limits(keep: 1e9, count: 1000, bytes: 1 << 40), now: clock.now).count
            await store.close()
            return count
        }
        for _ in 0..<200 where try await left() != 1 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(try await left() == 1 && self.history(app) == nil)
    }
    @Test func 占用空间算得到_开着与关着都能清() async throws {
        let app = try launch(), history = try await enable(app)
        let model = StorageModel(features: app.pluginCenter, center: app.center)
        model.start(); defer { model.stop() }
        func bytes() -> Int? { model.usage[id]?[.content] }
        #expect(await eventually { bytes() != nil })
        let empty = try #require(bytes()), row = try #require(model.rows.first { $0.id.component == id && $0.id.kind == .content })
        let text = String(repeating: "长", count: 200_000)
        try await copy(PasteboardSnapshot(text: text), history)
        model.stop(); model.start()         // 后台写入不实时跳数，重新打开页面才量
        #expect(await eventually { (bytes() ?? 0) > empty + 500_000 }, "\(empty) \(model.usage)")
        // 开着时由组件自己问：条数与收藏写得出来。
        dialogs.answer = Answer(button: "all")
        await model.press(row)
        #expect(dialogs.asked.map(\.title) == ["清除剪贴板历史？"] && dialogs.asked.last?.detail?.contains("共 1 条") == true)
        #expect(try await history.summary().count == 0 && history.state == .recording)
        // 关着时由宿主按大小问，删掉目录。
        try await copy(PasteboardSnapshot(text: text), history)
        try await app.runtime.disable([id])
        var alerts: [String] = []
        let center = PluginCenterModel(runtime: app.runtime, center: app.center, ledger: app.ledger, vault: app.vault, data: app.data, permissions: NoPermissions(), hotkeys: app.hotkeys,
                                       hostItems: [], ask: { alerts.append($0.messageText); return .alertFirstButtonReturn })
        center.wiring = app.pluginCenter.wiring
        await center.eraseData(id)
        #expect(alerts.count == 1 && app.data.existingDirectory(for: id, kind: .content) == nil, "\(alerts)")
        #expect(await center.usage(of: id)[.content, default: 0] == 0)
    }

    // MARK: 图片交给别的功能

    @Test func 图片条目列出编辑与钉住_以后声明了入口的自动出现() async throws {
        let app = try launch([Registration(plugin: "test", components: [Reader.self])], [PluginManifest(id: "test", title: "测试", components: [Reader.manifest])])
        let history = try await enable(app)
        var panel: UnseenPanel?
        history.makePanel = { let new = UnseenPanel($0); panel = new; return new }
        try app.runtime.enable(["capture.editor", "capture.pin", "test.reader"])
        try await copy(PasteboardSnapshot(image: PasteboardImage(type: "public.png", data: png())), history)
        let opening = Task { try await app.center.start(Invocation(action: "clipboard.history.open", source: .menu)).value.get() }
        #expect(await eventually { panel?.model.rows.count == 1 })
        let model = try #require(panel?.model)
        model.toggleActions()
        #expect(model.actions.map(\.title) == ["复制", "编辑", "识字", "钉住", "读图", "收藏", "删除"])   // 画板 ClipHistoryImageActions
        model.run(try #require(model.actions.first { $0.title == "读图" }))
        #expect(await eventually { Reader.received == .image })
        _ = try await opening.value                                                                 // 先收起面板再交出去
        try await app.runtime.disable(["capture.editor", "test.reader"])
        #expect(history.imageActions.map(\.title) == ["识字", "钉住"])
        try await finish(app)
    }
    private func png() -> Data {
        let context = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 0.5, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    }
}
extension NSAccessibility.Attribute { fileprivate static let enhanced = Self(rawValue: "AXEnhancedUserInterface") }
