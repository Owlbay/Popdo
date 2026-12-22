import AppKit
import Contracts
import Foundation
@testable import MacToolkit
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

@MainActor @Suite(.serialized) struct 空宿主 {
    let shell = RecordingShell(), permissions = NoPermissions()
    func make(_ plugins: [PluginManifest] = []) -> Composition { Composition(shell: shell, permissions: permissions, plugins: plugins) }
    func title(_ menu: NSMenu) -> [String] { menu.items.map { $0.isSeparatorItem ? "-" : $0.title } }

    @Test func 没有插件时仍能搜索_打开设置_退出_且不请求授权() async throws {
        let center = make().center
        #expect(Composition.plugins.isEmpty && center.catalog.conflicts.isEmpty)
        #expect(center.actions(for: .empty, target: nil, from: .menu).map(\.id) == ["host.search", "host.settings", "host.plugins", "host.quit"])
        #expect(center.actions(for: .empty, target: nil, from: .search).map(\.id) == ["host.settings", "host.plugins", "host.quit"])   // 不含再开搜索
        for (action, entry) in [("host.search", EntryID.menu), ("host.settings", .search), ("host.plugins", .search), ("host.quit", .menu)] as [(ActionID, EntryID)] {
            _ = try await center.start(Invocation(action: action, source: entry)).value.get()
        }
        #expect(shell.calls == ["search", "settings", "plugins", "quit"] && permissions.asked == 0)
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
        #expect(app.center.availability(of: "counted.go", kind: .empty, from: .menu) == .disabled("test.counted"))   // T02 之前插件动作不可执行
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
        #expect(button.image?.isTemplate == true && button.accessibilityLabel() == "MacToolkit 菜单")   // 模板图随深浅外观变色
        let items = try #require(menu.item.menu)
        menu.menuNeedsUpdate(items); menu.menuNeedsUpdate(items)
        #expect(title(items) == ["搜索命令", "打开设置", "插件中心", "-", "退出 MacToolkit"])
        #expect(items.items[0].badge?.stringValue == "⌃⌘J" && items.items[1].badge == nil)
        #expect(items.items.filter { !$0.isSeparatorItem }.allSatisfy { $0.image != nil && $0.isEnabled })
    }

    @Test func 菜单项点击后执行对应动作() async throws {
        let menu = StatusMenu(center: make().center, shortcut: { _ in nil })
        defer { menu.remove() }
        let items = try #require(menu.item.menu)
        menu.menuNeedsUpdate(items)
        items.performActionForItem(at: 0)
        items.performActionForItem(at: 4)
        #expect(await eventually { shell.calls == ["search", "quit"] })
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
        var closed = 0
        let settings = SettingsWindow(pages: make().settingsPages { closed += 1 })
        settings.present()
        let window = try #require(settings.window)
        #expect(window.isVisible && window.title == "开始使用" && settings.model.pages.map(\.id) == ["welcome", "plugins"])
        window.close(); #expect(!window.isVisible)
        settings.present("plugins")
        #expect(settings.window === window && window.isVisible && settings.model.page?.title == "插件中心")
        window.close(); #expect(closed == 0)
    }

    @Test func 失败说明都有可读文字() {
        let catalog = make([PluginManifest(id: "test", title: "测试", components: [Counted.manifest])]).center.catalog
        #expect(FailureNotice.text(for: .disabled("test.counted"), in: catalog).contains("「计数」"))
        #expect(FailureNotice.text(for: .busy("test.counted", nil), in: catalog).contains("「计数」"))
        #expect(FailureNotice.text(for: .needsPermission(.screenCapture), in: catalog).contains(Permission.screenCapture.title))
        #expect(FailureNotice.text(for: .failed(.file, "原因"), in: catalog) == "原因")
    }

    /// 其他测试也会弹提示窗，按文字认出自己的那个。
    func sheet(_ text: String) -> NSWindow? {
        func contains(_ view: NSView) -> Bool { (view as? NSTextField)?.stringValue == text || view.subviews.contains(where: contains) }
        return NSApp.windows.first { $0.isVisible && $0.sheetParent != nil && $0.contentView.map(contains) == true }
    }
    /// 测试进程由 xcodebuild 在后台启动，不强制激活就拿不到键盘焦点，按键也就到不了提示窗。
    func answer(_ text: String, _ keyCode: UInt16, _ characters: String) async throws {
        NSApp.activate(ignoringOtherApps: true)
        #expect(await eventually { sheet(text)?.isKeyWindow == true })
        press(keyCode, characters, in: try #require(sheet(text)))
        #expect(await eventually { sheet(text) == nil })
    }

    @Test func 失败提示可用回车关闭_焦点交还_取消不提示() async throws {
        let catalog = make().center.catalog, desk = FakeDesk(), text = "自动测试，会立即消失"
        FailureNotice.show("host.settings", .cancelled, catalog: catalog, permissions: permissions, focus: desk.focus)
        #expect(!desk.focus.isListening)
        FailureNotice.show("host.settings", .failed(.internalError, text), catalog: catalog, permissions: permissions, focus: desk.focus)
        try await answer(text, 36, "\r")
        #expect(await eventually { desk.given == [desk.a] } && !desk.focus.isListening)
    }

    @Test func 去系统设置时不抢回焦点_选取消才交还() async throws {
        let catalog = make().center.catalog, desk = FakeDesk(), error = ActionError.needsPermission(.screenCapture)
        let text = FailureNotice.text(for: error, in: catalog)
        FailureNotice.show("host.settings", error, catalog: catalog, permissions: permissions, focus: desk.focus)
        try await answer(text, 36, "\r")
        #expect(await eventually { permissions.opened == [.screenCapture] && !desk.focus.isListening } && desk.given.isEmpty)
        FailureNotice.show("host.settings", error, catalog: catalog, permissions: permissions, focus: desk.focus)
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
        let desk = FakeDesk(), settings = SettingsWindow(pages: make().settingsPages {}, focus: desk.focus)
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
        let desk = FakeDesk(), settings = SettingsWindow(pages: make().settingsPages {}, focus: desk.focus)
        settings.present()
        let window = try #require(settings.window)
        let first = desk.focus.hold(); first.end(); #expect(desk.given.isEmpty)
        let second = desk.focus.hold()
        window.close(); #expect(desk.given.isEmpty && desk.focus.isListening)   // 反过来，提示窗还在也不交还
        second.end(); second.end(); #expect(desk.given == [desk.a] && !desk.focus.isListening)
    }
}
