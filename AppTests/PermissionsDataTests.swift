import AppKit
import AppWords
import Contracts
import Foundation
@testable import Popdo
import Testing

/// 测试插件：一个组件要两项权限、存数据，另一个什么都没有。
@MainActor private final class Keeper: Component {
    nonisolated static let manifest = ComponentManifest(id: "data.keeper", title: "存档", enabledByDefault: true, actions: [
        ActionDescriptor(id: "data.keep", title: "存一条"),
    ], permissions: [.screenCapture: "截取你选择的屏幕内容", .accessibility: "移动窗口"], storedData: ["记录"])
    /// 动作执行到一半要做的事。
    static var work: () -> Void = {}
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { Self.work(); return .empty }
    func shutdown() async throws(ActionError) {}
}
@MainActor private final class Viewer: Component {
    nonisolated static let manifest = ComponentManifest(id: "data.viewer", title: "看图", enabledByDefault: true, actions: [
        ActionDescriptor(id: "data.view", title: "看一张"),
    ], permissions: [.screenCapture: "取屏幕上的文字"])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

@MainActor private final class Permissions: PermissionAccess {
    var granted: Set<Permission> = [], asked: Set<Permission> = []
    private(set) var requests = 0, opened: [Permission] = []
    func isGranted(_ permission: Permission) -> Bool { granted.contains(permission) }
    func wasAsked(_ permission: Permission) -> Bool { asked.contains(permission) }
    func request(_ permission: Permission, reason: String) async -> Bool { requests += 1; return false }
    func openSettings(_ permission: Permission) { opened.append(permission) }
}

/// 只看模型、不开窗，平时就能跑到。
@MainActor @Suite struct 权限行的名称 {
    @Test func 名称跟系统版本走_用到它的功能照旧() {
        let folder = temporaryFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let registrations = [Registration(plugin: "data", components: [Keeper.self, Viewer.self])], permissions = Permissions()
        let app = Composition(shell: RecordingShell(), defaults: UserDefaults.fresh, dataFolder: folder, permissions: permissions, focus: FakeDesk().focus,
                              registrations: registrations, plugins: Composition.plugins(from: [PluginManifest(id: "data", title: "资料", symbol: "camera", components: [])], registrations))
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        let model = PermissionsDataModel(center: app.pluginCenter, commands: app.center, permissions: permissions)
        model.readPermissions()
        #expect(model.permissionRows.map(\.title) == ["录屏", Permission.accessibility.shortName] && model.permissionRows.map(\.users) == ["资料", "资料"])
    }
}

@MainActor @Suite(.serialized, .ownsScreen) final class 权限与数据 {
    private let folder = temporaryFolder(), desk = FakeDesk(), permissions = Permissions(), shell = RecordingShell()
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch(_ types: [any Component.Type] = [Keeper.self, Viewer.self]) -> (Composition, PermissionsDataModel, PopdoSettingsWindow) {
        Keeper.work = {}
        let registrations = [Registration(plugin: "data", components: types)]
        let headers = [PluginManifest(id: "data", title: "资料", symbol: "camera", components: [])]
        let app = Composition(shell: shell, defaults: UserDefaults.fresh, dataFolder: folder, permissions: permissions, focus: desk.focus,
                              registrations: registrations, plugins: Composition.plugins(from: headers, registrations))
        app.pluginCenter.start()
        let model = PermissionsDataModel(center: app.pluginCenter, commands: app.center, permissions: permissions)
        let settings = PopdoSettingsWindow(focus: desk.focus, autosaveName: "") {
            [SidebarEntry("data", "权限与数据", symbol: "lock", section: .general) { PermissionsDataPage(model: model) }]
        }
        app.attachDialogs { [weak settings] in settings?.window }
        return (app, model, settings)
    }
    private func write(_ count: Int, _ app: Composition) throws {
        try Data(count: count).write(to: app.data.directory(for: "data.keeper").appending(path: "x"))
    }
    /// 执行一次组件动作，动作里把数据写成这么大。
    private func keep(_ count: Int?, _ app: Composition) async throws {
        let file = try app.data.directory(for: "data.keeper").appending(path: "x")
        Keeper.work = { if let count { try? Data(count: count).write(to: file) } }
        _ = try await app.center.start(Invocation(action: "data.keep", source: .menu)).value.get()
    }

    /// 占用空间组里写的大小；没有这一行就是 0。
    private func bytes(_ model: PermissionsDataModel) -> Int { model.storage.rows.first?.bytes ?? 0 }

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
    private func texts(_ window: NSWindow) -> [String] {
        nodes(window).flatMap { node in
            [read(node, "accessibilityLabel", .description), read(node, "accessibilityTitle", .title), read(node, "accessibilityValue", .value),
             read(node, "accessibilityHelp", .help)].compactMap { $0 as? String }.filter { !$0.isEmpty }
        }
    }
    private func shows(_ text: String, _ window: NSWindow) async -> Bool { await eventually { self.texts(window).contains(text) } }
    private func pressButton(_ name: String, in window: NSWindow) throws {
        let button = try #require(nodes(window).first { node in
            read(node, "accessibilityRole", .role) as? String == NSAccessibility.Role.button.rawValue &&
                [read(node, "accessibilityLabel", .description), read(node, "accessibilityTitle", .title)].contains { $0 as? String == name }
        })
        let press = Selector(("accessibilityPerformPress"))
        _ = unsafeBitCast(button.method(for: press), to: (@convention(c) (NSObject, Selector) -> Bool).self)(button, press)
    }
    /// 模型先变，界面下一帧才画；灰着的时候按了没有反应。
    private func canPress(_ name: String, _ window: NSWindow) async -> Bool { await eventually { self.isEnabled(name, in: window) == true } }
    private func isEnabled(_ name: String, in window: NSWindow) -> Bool? {
        nodes(window).first { read($0, "accessibilityLabel", .description) as? String == name }?.value(forKey: "accessibilityEnabled") as? Bool
    }

    // MARK: 权限

    @Test func 没问过显示用到时询问_不算需要处理() async throws {
        let (_, model, settings) = launch()
        settings.present(); let window = try #require(settings.window); defer { window.close() }
        #expect(await shows("用到时询问", window))
        #expect(model.permissionRows.map(\.id) == [.screenCapture, .accessibility])
        #expect(model.permissionRows.map(\.title) == ["录屏", Permission.accessibility.shortName] && model.permissionRows.map(\.users) == ["资料", "资料"])
        #expect(model.permissionRows.map(\.access) == [.whenUsed, .whenUsed] && !model.needsAttention)
        #expect(!texts(window).contains { $0.hasPrefix("去允许") } && !texts(window).contains("已允许"))
        // 用途全文：各组件清单里的说明，悬停提示与旁白同一份。
        #expect(await shows("截取你选择的屏幕内容\n取屏幕上的文字", window))
        #expect(permissions.requests == 0 && permissions.opened.isEmpty)
    }

    @Test func 问过没给显示去允许_点了打开系统设置_回到应用后跟着变() async throws {
        permissions.asked = [.accessibility]; permissions.granted = [.screenCapture]
        let (_, model, settings) = launch()
        settings.present(); let window = try #require(settings.window); defer { window.close() }
        // 旁白名带上权限名，几项都没给时按钮才分得清。
        #expect(await shows("去允许「\(Permission.accessibility.shortName)」", window))
        #expect(await shows("已允许", window))
        #expect(model.permissionRows.map(\.access) == [.allowed, .denied] && model.needsAttention)
        try pressButton("去允许「\(Permission.accessibility.shortName)」", in: window)
        #expect(permissions.opened == [.accessibility] && permissions.requests == 0)
        permissions.granted.insert(.accessibility)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #expect(await eventually { model.permissionRows.map(\.access) == [.allowed, .allowed] && !self.texts(window).contains { $0.hasPrefix("去允许") } })
    }

    // MARK: 占用空间

    @Test func 没有存储数据时不显示占用空间组() async throws {
        let (_, model, settings) = launch([Viewer.self])
        settings.present(); let window = try #require(settings.window); defer { window.close() }
        #expect(await shows("权限", window))
        #expect(model.storage.rows.isEmpty && !texts(window).contains("占用空间"))
    }

    @Test func 按组件显示大小_清除走询问_清完重读() async throws {
        let (app, model, settings) = launch()
        try write(10, app)
        await app.pluginCenter.setComponent("data.keeper", on: false)        // 关着的也列；清完开关状态不变，仍要重读
        settings.present(); let window = try #require(settings.window); defer { window.close() }
        #expect(await shows("占用空间", window))
        #expect(model.storage.rows.map(\.title) == ["存档"] && model.storage.rows[0].symbol == "camera")
        #expect(await eventually { self.bytes(model) == 10 })
        #expect(await shows(Words.size(10), window))
        #expect(await canPress("清除「存档」…", window))
        try pressButton("清除「存档」…", in: window)
        try await click("取消", in: "清除「存档」")
        #expect(await eventually { model.storage.acting.isEmpty } && self.bytes(model) == 10)
        #expect(await canPress("清除「存档」…", window))
        try pressButton("清除「存档」…", in: window)
        try await click("清除", in: "清除「存档」")
        #expect(await eventually { self.bytes(model) == 0 })
        #expect(await app.data.bytes(of: "data.keeper") == 0 && permissions.requests == 0)
    }

    @Test func 连按两次清除_只问一次() async throws {
        let (app, model, settings) = launch()
        try write(10, app)
        await app.pluginCenter.setComponent("data.keeper", on: false)
        settings.present(); let window = try #require(settings.window); defer { window.close() }
        #expect(await eventually { self.bytes(model) == 10 })
        #expect(await canPress("清除「存档」…", window))
        // 询问窗要等大小算完才出来，这之前按钮还能按到。
        try pressButton("清除「存档」…", in: window)
        try pressButton("清除「存档」…", in: window)
        #expect(await eventually { !sheets("清除「存档」").isEmpty })
        try await Task.sleep(for: .milliseconds(300))
        #expect(sheets("清除「存档」").count == 1 && isEnabled("清除「存档」…", in: window) == false)
        try await click("清除", in: "清除「存档」")
        #expect(await eventually { self.bytes(model) == 0 })
        try await Task.sleep(for: .milliseconds(300))
        #expect(sheets("清除「存档」").isEmpty)
    }

    @Test func 页面开着时组件写入数据_动作结束就重读() async throws {
        let (app, model, settings) = launch()
        settings.present(); let window = try #require(settings.window); defer { window.close() }
        let clear = "清除「存档」…"
        #expect(await shows("权限", window) && !texts(window).contains("占用空间"))
        // 第一次会创建实例，状态也跟着变；之后的动作前后状态都一样，只能靠动作结束。
        try await keep(nil, app)
        try await Task.sleep(for: .milliseconds(300))
        try await keep(77, app)
        #expect(await eventually { self.bytes(model) == 77 && self.isEnabled(clear, in: window) == true })
        for count in [20, 30, 40] { try await keep(count, app) }          // 接连结束，中间不给界面任何机会
        #expect(await eventually { self.bytes(model) == 40 })
        try write(50, app); app.center.changes.send()                     // 只是进度之类的刷新
        try await Task.sleep(for: .milliseconds(300))
        #expect(self.bytes(model) == 40)
    }

    @Test func 关窗后不再读占用() async throws {
        let (app, model, settings) = launch()
        try write(10, app)
        settings.present(); let window = try #require(settings.window); defer { window.close() }
        #expect(await eventually { self.bytes(model) == 10 })
        // 开着时状态一变就重读。
        try write(20, app)
        await app.pluginCenter.setComponent("data.keeper", on: false)
        #expect(await eventually { self.bytes(model) == 20 })
        window.close()
        try await Task.sleep(for: .milliseconds(200))
        try write(30, app)
        await app.pluginCenter.setComponent("data.keeper", on: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(self.bytes(model) == 20)
        try await keep(30, app)                                           // 关着时动作结束也不读
        try await Task.sleep(for: .milliseconds(300))
        #expect(self.bytes(model) == 20)
        settings.present()
        #expect(await eventually { self.bytes(model) == 30 })
    }
}
