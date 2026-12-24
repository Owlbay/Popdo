import AppKit
import Contracts
import Foundation
@testable import MacToolkit
import PluginRuntime
import Testing

/// 收尾时按测试的意思成功或失败。
@MainActor private final class Sticky: Component {
    static var isStuck = false
    nonisolated static let manifest = ComponentManifest(id: "test.sticky", title: "粘住", enabledByDefault: true, actions: [
        ActionDescriptor(id: "sticky.go", title: "开始", permissions: [.screenCapture]), ActionDescriptor(id: "sticky.free", title: "不用授权"),
    ], permissions: [.screenCapture: "测试"])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) { if Self.isStuck { throw .failed(.release, "测试") } }
}
@MainActor private let sticky = Registration(plugin: "test", components: [Sticky.self])
@MainActor private let stickyPlugins = [PluginManifest(id: "test", title: "测试", components: [Sticky.manifest])]

@MainActor @Suite(.serialized, .ownsScreen) struct 分层菜单 {
    let shell = RecordingShell()
    /// 正式的登记表。
    func launch(recovering: Bool = false) -> Composition { Composition(shell: shell, recovering: recovering, defaults: .fresh, permissions: NoPermissions()) }
    /// 只看不点：菜单对象随即放掉。
    func open(_ app: Composition) -> NSMenu {
        let status = StatusMenu(center: app.center, shortcut: app.shortcut, runtime: app.runtime, vault: app.vault), menu = NSMenu()
        defer { status.remove() }
        status.menuNeedsUpdate(menu)
        return menu
    }

    @Test func 首层只放常用项_其余按段进全部工具() throws {
        let app = launch(), status = StatusMenu(center: app.center, shortcut: app.shortcut, runtime: app.runtime, vault: app.vault); defer { status.remove() }
        let menu = try #require(status.item.menu)
        status.menuNeedsUpdate(menu)
        #expect(menu.titles == ["搜索", "区域截图", "-", "全部工具", "设置…", "退出"])
        #expect(menu.tools?.titles == ["搜索", "-", "区域截图", "窗口截图", "全屏截图", "3 秒后区域截图", "5 秒后区域截图", "-",
                                       "编辑剪贴板图片", "打开图片编辑…", "从剪贴板钉住", "-", "管理功能…"])
        menu.update(); menu.tools?.update()                               // 与菜单打开时一样，由系统判断每一项能不能点
        #expect(menu.items.filter { !$0.isSeparatorItem }.allSatisfy { $0.isEnabled && $0.image != nil } && menu.entries.allSatisfy(\.isEnabled))
        if #available(macOS 27, *) { #expect(menu.items.filter { !$0.isSeparatorItem }.allSatisfy { $0.preferredImageVisibility == .visible }) }   // 否则系统会藏起图标
    }

    @Test func 可用的命令都找得到_不可用的不列也不置灰() async throws {
        let app = launch()
        func check() {
            let menu = open(app), available = app.center.actions(for: .empty, target: nil, from: .menu).map(\.title)
            #expect(Set(menu.entries.map(\.title)) == Set(available))
            for titles in [menu.titles, menu.tools?.titles ?? []] {
                #expect(titles.first != "-" && titles.last != "-" && !zip(titles, titles.dropFirst()).contains { $0 == "-" && $1 == "-" })
            }
        }
        check()
        try await app.runtime.disable(["capture.shot"])
        check()
        #expect(open(app).titles == ["搜索", "-", "全部工具", "设置…", "退出"])
        #expect(open(app).tools?.titles == ["搜索", "-", "编辑剪贴板图片", "打开图片编辑…", "从剪贴板钉住", "-", "管理功能…"])
        try await app.runtime.disable(["capture.editor", "capture.pin"])
        check()
        #expect(open(app).titles == ["搜索", "管理功能…", "-", "设置…", "退出"])
    }

    @Test func 恢复模式只剩正常启动_设置_退出() throws {
        var restarted = 0
        let app = launch(recovering: true)
        let status = StatusMenu(center: app.center, shortcut: app.shortcut, runtime: app.runtime, vault: app.vault, restart: { restarted += 1 })
        defer { status.remove() }
        let menu = try #require(status.item.menu)
        status.menuNeedsUpdate(menu)
        #expect(menu.titles == ["恢复模式", "-", "正常启动", "设置…", "退出"])
        menu.update()
        #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.isEnabled) == [false, true, true, true] && menu.items[0].image != nil)
        try menu.choose("正常启动")
        #expect(restarted == 1 && shell.calls.isEmpty)
    }

    @Test func 功能归类_没有映射的也不会漏掉() {
        let catalog = launch().center.catalog
        func category(_ id: ActionID) -> ActionCategory? { .of(id, in: catalog) }
        #expect(category("host.search") == .find && category("host.settings") == .other && category("capture.shot.region") == .image && category("capture.pin.fromClipboard") == .image)
        let app = Composition(shell: shell, defaults: .fresh, permissions: NoPermissions(), registrations: Composition.registrations + [sticky],
                              plugins: Composition.plugins + stickyPlugins)
        #expect(ActionCategory.of("sticky.go", in: app.center.catalog) == nil)
        #expect(open(app).tools?.titles.suffix(5) == ["-", "不用授权", "开始", "-", "管理功能…"])
    }
}

@MainActor @Suite(.serialized, .ownsScreen) final class 菜单栏图标 {
    let shell = RecordingShell(), permissions = NoPermissions(), defaults = UserDefaults.fresh
    init() { Sticky.isStuck = false }
    func launch(recovering: Bool = false) -> Composition {
        Composition(shell: shell, recovering: recovering, defaults: defaults, permissions: permissions, registrations: [sticky], plugins: stickyPlugins)
    }
    func show(_ app: Composition) -> StatusMenu { StatusMenu(center: app.center, shortcut: app.shortcut, runtime: app.runtime, vault: app.vault) }
    func isAlerting(_ menu: StatusMenu) throws -> Bool {
        let button = try #require(menu.item.button), image = try #require(button.image), isAlerting = !image.isTemplate
        #expect(image.size == CGSize(width: 18, height: 18) && button.toolTip == "一下")
        #expect(button.accessibilityLabel() == (isAlerting ? "「一下」菜单，需要处理" : "「一下」菜单"))
        return isAlerting
    }

    @Test func 平时是模板图_只缺权限也一样() throws {
        let app = launch(), menu = show(app); defer { menu.remove() }
        #expect(!permissions.isGranted(.screenCapture))
        #expect(try !isAlerting(menu))
    }

    @Test func 恢复模式要处理() throws {
        let menu = show(launch(recovering: true)); defer { menu.remove() }
        #expect(try isAlerting(menu))
    }

    @Test(arguments: ["host.switches", "host.hotkeys"] as [ComponentID]) func 设置读不出来要处理_重置后重算才回到待命(id: ComponentID) throws {
        defaults.set(Data("坏的".utf8), forKey: "preferences.\(id)")
        let app = launch(), menu = show(app); defer { menu.remove() }
        #expect(try isAlerting(menu))
        app.vault.reset(id)
        #expect(try isAlerting(menu))                                     // 重置不发通知，要自己来重算
        menu.refreshIcon()
        #expect(try !isAlerting(menu))
    }

    @Test(arguments: ["host.switches", "host.hotkeys"] as [ComponentID]) func 重置损坏的设置后图标立刻回到待命(id: ComponentID) async throws {
        defaults.set(Data("坏的".utf8), forKey: "preferences.\(id)")
        let app = launch(), menu = app.makeStatusMenu(); defer { menu.remove() }
        #expect(try isAlerting(menu))
        let item = try #require(app.pluginCenter.hostItems.first { $0.id == id })
        for (button, expected) in [("取消", true), ("重置", false)] {
            let reset = Task { await app.pluginCenter.resetHostPreference(item) }
            try await click(button, in: "重置\(item.title)？"); await reset.value
            #expect(try isAlerting(menu) == expected)
        }
    }

    /// 保存一次后坏数据转成备份，`damaged` 就空了，此后只靠备份知道还没处理。
    @Test(arguments: ["host.switches", "host.hotkeys"] as [ComponentID]) func 读不出来之后又保存过_仍要处理_重启后也是(id: ComponentID) throws {
        defaults.set(Data("坏的".utf8), forKey: "preferences.\(id)")
        let app = launch(), menu = show(app); defer { menu.remove() }
        if id == "host.switches" { app.runtime.persist(app.runtime.switches) } else { app.hotkeys.persist(app.hotkeys.bindings) }
        menu.refreshIcon()
        #expect(try app.vault.damaged.isEmpty && isAlerting(menu))

        let next = launch(), reopened = show(next); defer { reopened.remove() }
        #expect(try next.vault.damaged.isEmpty && isAlerting(reopened))
        next.vault.reset(id); reopened.refreshIcon()
        #expect(try !isAlerting(reopened))
    }

    @Test func 没有停干净时亮起_重试成功后自己灭() async throws {
        let app = launch(), menu = show(app); defer { menu.remove() }
        _ = try await app.center.start(Invocation(action: "sticky.free", source: .menu)).value.get()
        Sticky.isStuck = true
        await #expect(throws: ActionError.self) { try await app.runtime.disable(["test.sticky"]) }
        #expect(try isAlerting(menu))
        Sticky.isStuck = false
        try await app.runtime.release("test.sticky")
        #expect(try !isAlerting(menu))
    }

    @Test func 三角图按所在处的深浅取色() throws {
        let menu = show(launch(recovering: true)); defer { menu.remove() }
        let image = try #require(menu.item.button?.image)
        func colors(_ name: NSAppearance.Name) throws -> (bar: [UInt8], triangle: [UInt8]) {
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB))
            rep.size = image.size
            NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance { image.draw(in: CGRect(origin: .zero, size: image.size)) }
            let result = try #require(rep.cgImage)
            return (pixel(result, 36, 22), pixel(result, 36, 52))
        }
        // 同一张图先后画在浅色、深色里：不能沿用头一次的颜色。
        for (name, bar, triangle) in [(.aqua, [0, 0, 0, 255], [0xC4, 0x6A, 0, 255]), (.darkAqua, [255, 255, 255, 255], [0xF2, 0xB0, 0x4A, 255]),
                                      (.vibrantLight, [0, 0, 0, 255], [0xC4, 0x6A, 0, 255]), (.vibrantDark, [255, 255, 255, 255], [0xF2, 0xB0, 0x4A, 255])] as [(NSAppearance.Name, [UInt8], [UInt8])] {
            let found = try colors(name)
            #expect(found.bar == bar && found.triangle == triangle, "\(name.rawValue)")
        }
    }
}
