import AppKit
import Contracts
import Foundation
@testable import Popdo
import Testing

/// 清单含一个组件；创建实例即计数。
@MainActor private final class Counted: Component {
    static var created = 0
    nonisolated static let manifest = ComponentManifest(id: "test.counted", title: "计数", enabledByDefault: true, actions: [
        ActionDescriptor(id: "counted.go", title: "测试动作", permissions: [.screenCapture]),
    ], permissions: [.screenCapture: "测试"])
    init(context: ComponentContext) throws(ActionError) { Self.created += 1 }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 读菜单用的写法，各套件共用。
extension NSMenu {
    /// 本层的标题，分隔线记作「-」。
    var titles: [String] { items.map { $0.isSeparatorItem ? "-" : $0.title } }
    /// 「全部工具」子菜单，没有这一项时为 nil。
    var tools: NSMenu? { items.first { $0.title == "全部工具" }?.submenu }
    /// 各层里的全部项目，不含分隔线与带子菜单的行自己。
    var entries: [NSMenuItem] { items.flatMap { $0.submenu?.entries ?? [$0] }.filter { !$0.isSeparatorItem } }
    /// 按标题点，先找首层。
    @MainActor func choose(_ title: String) throws {
        let item = try #require(entries.first { $0.title == title && $0.menu === self } ?? entries.first { $0.title == title }, "\(title)")
        _ = try #require(item.target).perform(item.action, with: item)
    }
}

/// 提示窗里「去开启」该带人去哪儿，不弹窗也查得到。
@MainActor @Suite struct 去开启的去处 {
    private func catalog() -> Catalog {
        Catalog(host: HostComponent.manifest, plugins: [PluginManifest(id: "test", title: "测试", components: [
            ComponentManifest(id: "test.a", title: "甲", enabledByDefault: true, actions: [], provides: ["test.one", "test.both"]),
            ComponentManifest(id: "test.b", title: "乙", enabledByDefault: true, actions: [], provides: ["test.both"]),
        ])])
    }
    @Test func 指得出组件就到它_指不出才到总页_没人提供的不给按钮() {
        let catalog = catalog()
        func place(_ error: ActionError) -> FailureNotice.Destination? { FailureNotice.destination(for: error, in: catalog) }
        #expect(place(.disabled("test.b")) == .component("test.b") && place(.disabled("没有这个")) == .overview)
        #expect(place(.missing("test.one")) == .component("test.a") && place(.missing("test.both")) == .overview && place(.missing("test.none")) == nil)
        #expect(place(.stale) == nil && place(.needsPermission(.microphone)) == nil && place(.failed(.file, "原因")) == nil)
    }
    @Test func 按钮与点了之后去哪儿照去处走() {
        let catalog = catalog()
        for (error, titles, went) in [
            (.disabled("test.b"), ["去开启", "取消"], "test.b"), (.missing("test.one"), ["去开启", "取消"], "test.a"),
            (.missing("test.both"), ["去开启", "取消"], "总页"), (.missing("test.none"), ["关闭"], nil), (.stale, ["关闭"], nil),
        ] as [(ActionError, [String], String?)] {
            var places: [String] = []
            let notice = FailureNotice.make("host.settings", error, catalog: catalog, openPlugins: { places.append("总页") }, openComponent: { places.append($0.rawValue) })
            #expect(notice.alert.buttons.map(\.title) == titles, "\(error)")
            notice.enable?(); #expect(places == [went].compactMap(\.self), "\(error)")
        }
        // 老的调用没给定位的办法，一律到总页。
        var opens = 0
        FailureNotice.make("host.settings", .disabled("test.b"), catalog: catalog, openPlugins: { opens += 1 }).enable?(); #expect(opens == 1)
    }
}

/// 不弹窗。标题会翻译，照动作归谁判断。
@MainActor @Suite struct 失败说明不看标题 {
    private let catalog = Catalog(host: HostComponent.manifest, plugins: [PluginManifest(id: "test", title: "测试", components: [
        ComponentManifest(id: "capture.shot", title: "Screenshot", enabledByDefault: true, actions: [ActionDescriptor(id: "shot.new", title: "Capture Area…", failureTitle: "Nothing Captured")], provides: ["test.both"]),
        ComponentManifest(id: "test.other", title: "Other", enabledByDefault: true, actions: [
            ActionDescriptor(id: "other.same", title: "Record...", failureTitle: "没截到图"), ActionDescriptor(id: "other.dots", title: "录动图…"),
        ], provides: ["test.both"]),
    ])])
    @Test func 是不是截图看归属() {
        #expect(FailureNotice.text(for: .stale, in: catalog, action: "shot.new") == "显示器断开或屏幕已锁定" && FailureNotice.verb(for: "shot.new", in: catalog) == "截图")
        #expect(FailureNotice.text(for: .stale, in: catalog, action: "other.same") == "内容或目标变了")
        #expect(FailureNotice.verb(for: "other.same", in: catalog) == "Record" && FailureNotice.verb(for: "other.dots", in: catalog) == "录动图" && FailureNotice.verb(for: "没有这个", in: catalog) == nil)
    }
    @Test func 几个都能提供时逐个带引号() {
        #expect(FailureNotice.text(for: .missing("test.both"), in: catalog) == "要先开启「Screenshot」或「Other」")
    }
    @Test func 原因照原样显示_不补句号() {
        for text in ["Turn it on first", "先退出。", ""] { #expect(PluginCenterDialogs.failure("标题", text).informativeText == text) }
        #expect(SystemPermissions.explanation(.microphone, reason: "Only while dictating", opensSettings: true).informativeText == "Only while dictating\n在「麦克风」里打开。")
        #expect(SystemPermissions.explanation(.microphone, reason: "录制时才收音。", opensSettings: false).informativeText == "录制时才收音。")
    }
}

@MainActor @Suite(.serialized, .ownsScreen) struct 空宿主 {
    let shell = RecordingShell(), permissions = NoPermissions()
    func make(_ plugins: [PluginManifest] = [], focus: FocusKeeper = FocusKeeper()) -> Composition {
        let app = Composition(shell: shell, defaults: .fresh, permissions: permissions, focus: focus, plugins: plugins)
        app.useSystemKeys()   // 打开设置就停在快捷键页，那一页会读系统快捷键
        return app
    }

    @Test func 没有插件时仍能搜索_打开设置_退出_且不请求授权() async throws {
        let center = make().center
        #expect(center.catalog.plugins.isEmpty && center.catalog.conflicts.isEmpty)
        #expect(center.actions(for: .empty, target: nil, from: .menu).map(\.id) == ["host.search", "host.settings", "host.plugins", "host.quit"])
        #expect(center.actions(for: .empty, target: nil, from: .search).map(\.id) == ["host.settings", "host.plugins", "host.welcome", "host.appearance.dark", "host.appearance.light", "host.appearance.system", "host.appearance.theme", "host.updates.check", "host.about", "host.quit"])   // 不含再开搜索
        for (action, entry) in [("host.search", EntryID.menu), ("host.settings", .search), ("host.plugins", .search), ("host.welcome", .search), ("host.updates.check", .search), ("host.about", .search), ("host.quit", .menu)] as [(ActionID, EntryID)] {
            _ = try await center.start(Invocation(action: action, source: entry)).value.get()
        }
        #expect(shell.calls == ["search", "settings", "plugins", "welcome", "updates", "settings:about", "quit"] && permissions.asked == 0)
    }

    @Test func 入口或内容不符时不执行_并交给统一提示() {
        let center = make().center
        var failures: [ActionError] = []
        center.onFailure = { failures.append($1) }
        #expect(throws: ActionError.notAccepted) { try center.start(Invocation(action: "host.quit", source: .hotkey)) }
        #expect(throws: ActionError.notAccepted) { try center.start(Invocation(action: "host.settings", source: .menu, input: .text("x"))) }
        #expect(throws: ActionError.notAccepted) { try center.start(Invocation(action: "没有这个", source: .menu)) }
        #expect(failures.count == 3 && shell.calls.isEmpty)
    }

    @Test func 列出和搜索动作不创建业务实例() {
        let app = make([PluginManifest(id: "test", title: "测试", components: [Counted.manifest])])
        #expect(app.center.catalog.action("counted.go")?.title == "测试动作")
        #expect(app.center.availability(of: "counted.go", kind: .empty, from: .menu) == .disabled("test.counted"))   // 只有清单、没有登记组件类型
        #expect(app.center.actions(for: .empty, target: nil, from: .menu).allSatisfy { $0.id != "counted.go" })
        #expect(Counted.created == 0 && permissions.asked == 0)
    }

    @Test func 插件冒用宿主编号时设置与退出不受影响() async throws {
        let fake = ComponentManifest(id: "x.a", title: "冒名", enabledByDefault: true, actions: [
            ActionDescriptor(id: "host.quit", title: "假退出"), ActionDescriptor(id: "x.ok", title: "正常"),
        ])
        let center = make([PluginManifest(id: "x", title: "甲", components: [fake])]).center
        #expect(center.catalog.conflicts.map(\.reason) == [.reservedID] && center.catalog.action("x.ok") != nil)
        _ = try await center.start(Invocation(action: "host.quit", source: .menu)).value.get()
        #expect(shell.calls == ["quit"])
    }

    @Test func 登记单元归入所属插件_没有组件的插件不出现() {
        let headers = [PluginManifest(id: "test", title: "测试", components: []), PluginManifest(id: "empty", title: "未交付", components: [])]
        let plugins = Composition.plugins(from: headers, [Registration(plugin: "test", components: [Counted.self]), Registration()])
        #expect(plugins.map(\.id) == ["test"] && plugins[0].components.map(\.id) == ["test.counted"])
    }

    @Test func 能力只发给声明过的组件() throws {
        let app = make()
        var manifest = Counted.manifest
        manifest.optional = [Capability.clipboard.id]
        let context = app.capabilities.context(for: app.ledger.host, manifest: manifest)
        _ = try context.service(.clipboard)
        #expect(throws: ActionError.missing("host.imageFiles")) { try context.service(.imageFiles) }
        #expect(!app.systemEvents.isListening)
    }

    @Test func 菜单栏图标有名称_菜单可用且每次重建() throws {
        let menu = StatusMenu(center: make().center, shortcut: { $0 == "host.search" ? KeyCombo(38, [.control, .command]) : nil })
        defer { menu.remove() }
        let button = try #require(menu.item.button)
        #expect(button.image?.isTemplate == true && button.accessibilityLabel() == "Popdo 菜单")   // 模板图随深浅外观变色
        let items = try #require(menu.item.menu)
        menu.menuNeedsUpdate(items); menu.menuNeedsUpdate(items)
        #expect(items.titles == ["搜索", "管理功能…", "-", "设置…", "退出"])
        #expect(items.items[0].badge?.stringValue == "⌃⌘J" && items.items[1].badge == nil && items.items[0].keyEquivalent.isEmpty)
        #expect(items.items.filter { !$0.isSeparatorItem }.allSatisfy { $0.image != nil && $0.isEnabled })
    }

    @Test func 菜单项点击后执行对应动作() async throws {
        let menu = StatusMenu(center: make().center, shortcut: { _ in nil })
        defer { menu.remove() }
        let items = try #require(menu.item.menu)
        menu.menuNeedsUpdate(items)
        for title in ["搜索", "管理功能…", "设置…", "退出"] { try items.choose(title) }
        #expect(await eventually { shell.calls == ["search", "plugins", "settings", "quit"] })
    }

    @Test func 只允许一份在运行() {
        let folder = temporaryFolder(), url = folder.appending(path: "a/instance.lock")
        defer { try? FileManager.default.removeItem(at: folder) }
        func canLock() -> Bool { InstanceLock(at: url) != nil }
        do {
            guard let held = InstanceLock(at: url) else { Issue.record("首份应拿到锁"); return }
            #expect(!canLock())
            _ = consume held
        }
        #expect(canLock())                                               // 上一份退出后可以再启动
    }

    @Test func 标准编辑按键有菜单项分发() {
        let items = MainMenu.make().items.flatMap { $0.submenu?.items ?? [] }
        #expect(items.map(\.keyEquivalent) == ["q", "z", "Z", "x", "c", "v", "a", "w"] && items.dropFirst().allSatisfy { $0.target == nil })
    }

    @Test func 设置窗口首次显示就有标题_关闭后可再次打开到指定页() throws {
        let settings = make().makeSettings(autosaveName: "")
        settings.present()
        let window = try #require(settings.window)
        #expect(window.isVisible && window.title == "通用" && settings.model.current?.id == "general")   // 有哪几页、什么次序，见「登记骨架」
        window.close(); #expect(!window.isVisible)
        settings.present("features")
        #expect(settings.window === window && window.isVisible && settings.model.current?.title == "功能")
        window.close()
    }

    @Test func 失败说明都有可读文字() {
        let shot = ComponentManifest(id: "capture.shot", title: "截图", enabledByDefault: true, actions: [ActionDescriptor(id: "capture.shot.region.after5", title: "5 秒后区域截图")])
        let catalog = make([PluginManifest(id: "test", title: "测试", components: [Counted.manifest, shot])]).center.catalog
        #expect(FailureNotice.text(for: .disabled("test.counted"), in: catalog) == "「计数」未开启")
        #expect(FailureNotice.text(for: .busy("test.counted", nil), in: catalog) == "先结束正在进行的「计数」")
        #expect(FailureNotice.text(for: .needsPermission(.screenCapture), in: catalog) == "需要「录屏」权限")
        #expect(FailureNotice.text(for: .stale, in: catalog) == "内容或目标变了")
        #expect(FailureNotice.text(for: .stale, in: catalog, action: "capture.shot.region.after5") == "显示器断开或屏幕已锁定")
        #expect(FailureNotice.text(for: .stale, in: catalog, action: "capture.pin.fromClipboard") == "内容或目标变了")
        #expect(FailureNotice.text(for: .failed(.file, "原因"), in: catalog) == "原因")
        #expect(FailureNotice.text(for: .busy(nil, nil), in: catalog) == "正在忙，稍后再试")
    }

    @Test func 缺所需功能时点名由哪个功能提供() {
        let catalog = make([PluginManifest(id: "test", title: "测试", components: [
            ComponentManifest(id: "test.a", title: "甲", enabledByDefault: true, actions: [], provides: ["test.one", "test.both"]),
            ComponentManifest(id: "test.b", title: "乙", enabledByDefault: true, actions: [], provides: ["test.both"]),
        ])]).center.catalog
        #expect(FailureNotice.text(for: .missing("test.one"), in: catalog) == "要先开启「甲」")
        #expect(FailureNotice.text(for: .missing("test.both"), in: catalog) == "要先开启「甲」或「乙」")
        #expect(FailureNotice.text(for: .missing("test.none"), in: catalog) == "缺少它需要的功能")
    }

    @Test func 失败标题按动作查表_表里没有的是没有完成() {
        let catalog = Composition(shell: shell, defaults: .fresh, permissions: permissions).center.catalog
        func title(_ id: ActionID) -> String { FailureNotice.title(for: id, in: catalog) }
        #expect(title("capture.shot.window") == "没截到图" && title("capture.editor.openClipboard") == "没有打开")
        #expect(title("capture.pin.fromClipboard") == "没有钉住")
        #expect(title("capture.editor.open") == "没有完成" && title("capture.pin.pin") == "没有完成")
    }

    @Test func 失败提示可用Esc和回车关闭_焦点交还_取消不提示() async throws {
        let catalog = make().center.catalog, desk = FakeDesk(), text = "自动测试，会立即消失"
        FailureNotice.show("host.settings", .cancelled, catalog: catalog, permissions: permissions, openPlugins: {}, focus: desk.focus)
        #expect(!desk.focus.isListening)
        FailureNotice.show("host.settings", .failed(.internalError, text), catalog: catalog, permissions: permissions, openPlugins: {}, focus: desk.focus)
        try await answer(text, 36, "\r")
        #expect(await eventually { desk.given == [desk.a] } && !desk.focus.isListening)
        FailureNotice.show("host.settings", .failed(.internalError, text), catalog: catalog, permissions: permissions, openPlugins: {}, focus: desk.focus)
        try await answer(text, 53, "\u{1B}")
        #expect(await eventually { desk.given == [desk.a, desk.a] } && !desk.focus.isListening)
    }

    @Test func 功能没开时是取消和去开启_只有去开启打开功能管理() async throws {
        let catalog = make([PluginManifest(id: "test", title: "测试", components: [Counted.manifest])]).center.catalog, desk = FakeDesk()
        var opens = 0
        func show() { FailureNotice.show("counted.go", .disabled("test.counted"), catalog: catalog, permissions: permissions, openPlugins: { opens += 1 }, focus: desk.focus) }
        show()
        #expect(await eventually { !sheets("「计数」未开启").isEmpty })
        let titles = sheets("「计数」未开启").first?.contentView.map(buttonTitles) ?? []
        #expect(titles.contains("取消") && titles.contains("去开启") && !titles.contains("关闭"))
        try await answer("「计数」未开启", 53, "\u{1B}")
        #expect(await eventually { desk.given == [desk.a] } && opens == 0)
        show()
        try await click("去开启", in: "「计数」未开启")
        #expect(await eventually { opens == 1 })
    }
    func buttonTitles(_ view: NSView) -> [String] { ((view as? NSButton).map { [$0.title] } ?? []) + view.subviews.flatMap(buttonTitles) }

    @Test func 去系统设置时不抢回焦点_选取消才交还() async throws {
        let catalog = make().center.catalog, desk = FakeDesk(), error = ActionError.needsPermission(.screenCapture)
        let text = FailureNotice.text(for: error, in: catalog)
        FailureNotice.show("host.settings", error, catalog: catalog, permissions: permissions, openPlugins: {}, focus: desk.focus)
        try await answer(text, 36, "\r")
        #expect(await eventually { permissions.opened == [.screenCapture] && !desk.focus.isListening } && desk.given.isEmpty)
        FailureNotice.show("host.settings", error, catalog: catalog, permissions: permissions, openPlugins: {}, focus: desk.focus)
        try await answer(text, 53, "\u{1B}")
        #expect(await eventually { desk.given == [desk.a] } && permissions.opened.count == 1)
    }

    @Test func 文件面板收起后焦点交还() async {
        let desk = FakeDesk(), panel = NSSavePanel()
        let task = Task { await Prompt.show(panel, focus: desk.focus) }
        #expect(await eventually { panel.isVisible } && desk.given.isEmpty)
        task.cancel()
        #expect(await task.value == nil && desk.given == [desk.a])
    }

    @Test func 关闭设置后回到最近用过的应用() throws {
        let desk = FakeDesk(), settings = make(focus: desk.focus).makeSettings(autosaveName: "")
        settings.present()
        let window = try #require(settings.window)
        window.close(); #expect(desk.given == [desk.a] && !desk.focus.isListening)

        settings.present()
        desk.activate(desk.b); desk.activate(.current)                    // 中途去过另一个应用
        window.close(); #expect(desk.given == [desk.a, desk.b])

        settings.present(); desk.activate(desk.a)
        window.close(); #expect(desk.given.count == 2)                    // 关闭时用户已在别处，不去打扰
    }

    @Test func 设置窗口还开着时_提示窗结束不交还() async throws {
        let desk = FakeDesk(), settings = make(focus: desk.focus).makeSettings(autosaveName: "")
        settings.present()
        let window = try #require(settings.window)
        let first = desk.focus.hold(); first.end(); #expect(desk.given.isEmpty)
        let second = desk.focus.hold()
        window.close(); #expect(desk.given.isEmpty && desk.focus.isListening)   // 反过来，提示窗还在也不交还
        second.end(); second.end(); #expect(desk.given == [desk.a] && !desk.focus.isListening)
    }
}
