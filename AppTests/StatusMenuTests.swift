import ActivityLedger
import AppKit
import CommandRouting
import Contracts
import Foundation
import PluginRuntime
@testable import Popdo
import StillCapture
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
/// 开始后一直等着，报告什么由测试给。
@MainActor private final class Closing: Component {
    static var report: (@MainActor (SessionStatus) -> Void)?, controls: [SessionControl] = []
    nonisolated static let manifest = ComponentManifest(id: "test.closing", title: "听写", enabledByDefault: true,
                                                         actions: [ActionDescriptor(id: "closing.go", title: "听写", controls: [.finish])])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        Self.report = call.report
        try? await Task.sleep(for: .seconds(60))
        throw .cancelled
    }
    func control(_ control: SessionControl, session: InvocationID) { Self.controls.append(control) }
    func shutdown() async throws(ActionError) {}
}
/// 每项权限都问过、都没给。
@MainActor private final class Refused: PermissionAccess {
    func isGranted(_ permission: Permission) -> Bool { false }
    func wasAsked(_ permission: Permission) -> Bool { true }
    func request(_ permission: Permission, reason: String) async -> Bool { false }
    func openSettings(_ permission: Permission) {}
}
@MainActor private let sticky = Registration(plugin: "test", components: [Sticky.self])
@MainActor private let stickyPlugins = [PluginManifest(id: "test", title: "测试", components: [Sticky.manifest])]

/// 只造菜单内容，不往菜单栏放图标，也不弹出菜单。
@MainActor @Suite(.serialized) final class 分层菜单 {
    let shell = RecordingShell(), desk = FakeDesk(), folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }
    /// 默认是正式的登记表。
    func launch(recovering: Bool = false, registrations: [Registration] = Composition.registrations, plugins: [PluginManifest] = Composition.plugins) -> Composition {
        Composition(shell: shell, recovering: recovering, defaults: UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)!, dataFolder: folder,
                    permissions: NoPermissions(), focus: desk.focus, registrations: registrations, plugins: plugins)
    }
    /// 只看不点：菜单内容随即放掉。
    func open(_ app: Composition) -> NSMenu {
        let menu = NSMenu()
        MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime).menuNeedsUpdate(menu)
        return menu
    }

    @Test func 首层只放常用项_其余按段进全部工具() throws {
        let app = launch(), content = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime), menu = NSMenu()
        content.menuNeedsUpdate(menu)
        #expect(menu.titles == ["搜索", "区域截图", "截图 OCR", "文字翻译", "-", "全部工具", "设置…", "退出"])
        #expect(menu.tools?.titles == ["搜索", "新建短语…", "全部快捷键", "-", "区域截图", "窗口截图", "全屏截图", "3 秒后区域截图", "5 秒后区域截图", "-",
                                       "编辑剪贴板图片", "打开图片编辑…", "从剪贴板钉住", "-", "截图 OCR", "框选取字并复制", "框选公式转 LaTeX", "识别剪贴板图片", "文字翻译", "截图翻译", "-", "管理功能…"])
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
        #expect(open(app).titles == ["搜索", "截图 OCR", "文字翻译", "-", "全部工具", "设置…", "退出"])
        #expect(open(app).tools?.titles == ["搜索", "新建短语…", "全部快捷键", "-", "编辑剪贴板图片", "打开图片编辑…", "从剪贴板钉住", "-", "截图 OCR", "框选取字并复制", "框选公式转 LaTeX", "识别剪贴板图片", "文字翻译", "截图翻译", "-", "管理功能…"])
        // 翻译窗是公共部分，随最后一个开着的引擎一起停，不能单独关。
        try await app.runtime.disable(["capture.editor", "capture.pin", "shortcuts.map", "ocr.text", "translate.system", "phrases.list"])
        check()
        #expect(open(app).titles == ["搜索", "管理功能…", "-", "设置…", "退出"])
    }

    /// 只进搜索、不进菜单的，规格 B06 逐个写着。别的动作漏写菜单入口会在这里露出来。
    private static let searchOnly: Set<ActionID> = ["host.welcome", "search.apps.refresh", "search.apps.aliases", "search.files.addFolder", "search.files.pauseIndex", "search.files.resumeIndex", "record.video.recover",
                                                  "host.appearance.dark", "host.appearance.light", "host.appearance.system", "host.appearance.theme", "host.updates.check", "host.about"]
    @Test func 搜索里能直接执行的_菜单里也有_例外都写明() throws {
        let app = launch(), catalog = app.center.catalog
        try app.runtime.enable(Set(catalog.components.map(\.id)))
        func ids(_ entry: EntryID) -> Set<ActionID> { Set(app.center.actions(for: .empty, from: entry).map(\.id)) }
        #expect(ids(.search).subtracting(ids(.menu)).isSubset(of: Self.searchOnly))
        // 要有实例才能用的此刻没列出来，照清单再看一遍；名单也不能多写。
        let declared = catalog.actions.filter { action in
            if case .control = action.role { return false }
            return action.scope == .global && action.accepts.contains(.empty) && action.entries.contains(.search) && !action.entries.contains(.menu)
        }
        #expect(Set(declared.map(\.id)) == Self.searchOnly, "\(declared.map(\.id))")
    }

    @Test func 恢复模式只剩正常启动_设置_退出() throws {
        var restarted = 0
        let app = launch(recovering: true)
        let content = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime, restart: { restarted += 1 }), menu = NSMenu()
        content.menuNeedsUpdate(menu)
        #expect(menu.titles == ["恢复模式", "-", "正常启动", "设置…", "退出"])
        menu.update()
        #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.isEnabled) == [false, true, true, true] && menu.items[0].image != nil)
        try menu.choose("正常启动")
        #expect(restarted == 1 && shell.calls.isEmpty)
    }

    /// 图标的样子在「菜单栏图标」里测，这里只看该不该亮。
    @Test func 图标只为三件事亮_只缺权限时仍是待命() async throws {
        Sticky.isStuck = false; defer { Sticky.isStuck = false }
        func launch(recovering: Bool = false, broken: ComponentID? = nil) throws -> (Composition, MenuContent) {
            let defaults = try #require(UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path))
            if let broken { defaults.set(Data("坏的".utf8), forKey: "preferences.\(broken)") }
            let app = Composition(shell: shell, recovering: recovering, defaults: defaults, dataFolder: folder, permissions: Refused(), focus: desk.focus,
                                  registrations: [sticky], plugins: stickyPlugins)
            return (app, MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime, vault: app.vault))
        }
        let (app, menu) = try launch()
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        #expect(app.pluginCenter.row("test.sticky").map(app.pluginCenter.needsAttention) == true)   // 侧栏与功能页照算
        #expect(!menu.needsAttention)
        #expect(try launch(recovering: true).1.needsAttention)
        for id in ["host.switches", "host.hotkeys"] as [ComponentID] { #expect(try launch(broken: id).1.needsAttention, "\(id)") }
        _ = try await app.center.start(Invocation(action: "sticky.free", source: .menu)).value.get()
        Sticky.isStuck = true
        await #expect(throws: ActionError.self) { try await app.runtime.disable(["test.sticky"]) }
        #expect(menu.needsAttention)
        Sticky.isStuck = false; try await app.runtime.release("test.sticky")
        #expect(!menu.needsAttention)
    }

    /// 从浮条停、到了上限、锁屏：停是组件自己停的。
    @Test func 组件报告收尾后_菜单不再给停止_正在运行也说正在收尾() async throws {
        let app = launch(registrations: Composition.registrations + [Registration(plugin: "test", components: [Closing.self])],
                         plugins: Composition.plugins + [PluginManifest(id: "test", title: "测试", components: [Closing.manifest])])
        Closing.controls = []; Closing.report = nil
        let content = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime), menu = NSMenu()
        let task = try app.center.start(Invocation(action: "closing.go", source: .menu))
        #expect(await eventually { Closing.report != nil })
        Closing.report?(SessionStatus("00:08"))
        content.menuNeedsUpdate(menu); #expect(menu.titles.prefix(3) == ["听写 00:08", "停止听写", "-"])
        let session = try #require(app.center.sessions.first).id
        Closing.report?(SessionStatus("00:08", isFinishing: true))
        content.menuNeedsUpdate(menu); #expect(menu.titles.prefix(3) == ["听写 正在收尾", "取消听写", "-"])
        let row = try #require(ActivitySnapshot.rows(sessions: app.center.sessions, catalog: app.center.catalog) { _ in "" }.first)
        #expect(row.title == "听写" && row.detail == "正在收尾" && row.mark == .spinner && row.buttons.isEmpty)
        app.center.control(.finish, session: session); #expect(Closing.controls.isEmpty)
        try menu.choose("取消听写")
        await #expect(throws: ActionError.cancelled) { try await task.value.get() }
        #expect(app.center.sessions.isEmpty)
    }

    @Test func 功能归类_没有映射的也不会漏掉() {
        let catalog = launch().center.catalog
        func category(_ id: ActionID) -> ActionCategory? { .of(id, in: catalog) }
        #expect(category("host.search") == .find && category("host.settings") == .other && category("capture.shot.region") == .image && category("capture.pin.fromClipboard") == .image)
        let app = launch(registrations: Composition.registrations + [sticky], plugins: Composition.plugins + stickyPlugins)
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
        #expect(image.size == CGSize(width: 18, height: 18) && button.toolTip == "Popdo")
        #expect(button.accessibilityLabel() == (isAlerting ? "Popdo 菜单，需要处理" : "Popdo 菜单"))
        return isAlerting
    }

    @Test func 平时是模板图_没问过的权限不算() throws {
        let app = launch(), menu = show(app); defer { menu.remove() }
        #expect(!permissions.isGranted(.screenCapture))
        #expect(try !isAlerting(menu))
    }

    @Test func 只缺权限时仍是待命() throws {
        let app = Composition(shell: shell, defaults: defaults, permissions: Refused(), registrations: [sticky, .hostPermissions], plugins: stickyPlugins)
        let menu = app.makeStatusMenu(), signal = try #require(app.capabilities.service(.permissionCenter, for: app.ledger.host)).changes; defer { menu.remove() }
        #expect(try !isAlerting(menu))
        signal.send(); menu.refreshIcon(); #expect(try !isAlerting(menu))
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

    @Test func 录制时多出时长_宽度跟着内容_结束后还原() async throws {
        let app = Composition(shell: shell, defaults: defaults, permissions: permissions, registrations: [Registration(plugin: "test", components: [Closing.self])],
                              plugins: [PluginManifest(id: "test", title: "测试", components: [Closing.manifest])])
        let menu = app.makeStatusMenu(), button = try #require(menu.item.button); defer { menu.remove() }
        Closing.report = nil
        let call = Invocation(action: "closing.go", source: .menu)
        try app.center.start(call)
        #expect(await eventually { Closing.report != nil })
        Closing.report?(SessionStatus("正在听", clock: SessionClock(elapsed: .seconds(8), runningSince: .now)))
        #expect(button.title == "00:08" && button.image?.isTemplate == false && menu.item.length == NSStatusItem.variableLength && button.accessibilityLabel() == "正在听写，8 秒")
        app.center.cancel(call.id)
        #expect(await eventually { app.center.sessions.isEmpty })
        #expect(try !isAlerting(menu) && button.title.isEmpty && menu.item.length == NSStatusItem.squareLength)
    }

    @Test func 三角图按所在处的深浅取色() throws {
        let menu = show(launch(recovering: true)); defer { menu.remove() }
        let image = try #require(menu.item.button?.image)
        func colors(_ name: NSAppearance.Name) throws -> (letter: [UInt8], triangle: [UInt8]) {
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB))
            rep.size = image.size
            NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance { image.draw(in: CGRect(origin: .zero, size: image.size)) }
            let result = try #require(rep.cgImage)
            return (pixel(result, 20, 51), pixel(result, 55, 61))   // p 的竖、右下角的三角各取一点
        }
        // 同一张图先后画在浅色、深色里：不能沿用头一次的颜色。
        for (name, letter, triangle) in [(.aqua, [0, 0, 0, 255], [0xC4, 0x6A, 0, 255]), (.darkAqua, [255, 255, 255, 255], [0xF2, 0xB0, 0x4A, 255]),
                                      (.vibrantLight, [0, 0, 0, 255], [0xC4, 0x6A, 0, 255]), (.vibrantDark, [255, 255, 255, 255], [0xF2, 0xB0, 0x4A, 255])] as [(NSAppearance.Name, [UInt8], [UInt8])] {
            let found = try colors(name)
            #expect(found.letter == letter && found.triangle == triangle, "\(name.rawValue)")
        }
    }
}

/// 一个组件报什么、列什么都由测试说了算。
@MainActor private final class Declared: Component {
    static var holdings: [Holding] = [], activities: [Activity] = [], refused: Set<ActionID> = []
    /// 收到的调用；`decl.fail` 照 `failure` 失败。
    static var calls: [Invocation] = [], failure = ActionError.stale
    nonisolated static let manifest = ComponentManifest(id: "test.declared", title: "剪贴板历史", enabledByDefault: true, actions: [
        ActionDescriptor(id: "decl.open", title: "打开历史", placement: .init(.more, 1)),
        ActionDescriptor(id: "decl.pause", title: "暂停记录", symbol: "pause", placement: .init(.more, 2)),
        ActionDescriptor(id: "decl.clear", title: "清空…", symbol: "trash", placement: .init(.more, 3, section: 1)),
        ActionDescriptor(id: "decl.fail", title: "失败", placement: .init(.more, 4), failureTitle: "没有识别"),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    var holdings: [Holding] { Self.holdings }
    var activities: [Activity] { Self.activities }
    func availability(of action: ActionID) -> ActionError? { Self.refused.contains(action) ? .stale : nil }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        Self.calls.append(call)
        if call.action == "decl.fail" { throw Self.failure }
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}
/// 动作刚好多到要收起来，次序号故意与分段交错。
@MainActor private final class Layouts: Component {
    static var activities: [Activity] = [], targets: [ActionID: ScreenTarget?] = [:], refused: Set<ActionID> = []
    nonisolated static let manifest = ComponentManifest(id: "test.layouts", title: "窗口布局", enabledByDefault: true, actions: (0..<8).map {
        ActionDescriptor(id: ActionID(rawValue: "tile.\($0)"), title: "布局\($0)", usesTarget: true, placement: .init(.more, $0, $0 == 7 ? .markup : .other, section: $0 % 2))
    } + [ActionDescriptor(id: "tile.snap", title: "拖动吸附", placement: .init(.more, 50, section: 6), isToggle: true)], symbol: "rectangle.split.2x1")
    init(context: ComponentContext) throws(ActionError) {}
    var activities: [Activity] { Self.activities }
    func availability(of action: ActionID) -> ActionError? { Self.refused.contains(action) ? .stale : nil }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { Self.targets[call.action] = call.target; return .empty }
    func shutdown() async throws(ActionError) {}
}
/// 能进菜单的正好八个，另有四个各因一条进不了菜单。
@MainActor private final class Brim: Component {
    nonisolated static let manifest = ComponentManifest(id: "test.brim", title: "正好八个", enabledByDefault: true, actions: (0..<8).map {
        ActionDescriptor(id: ActionID(rawValue: "brim.\($0)"), title: "动作\($0)", placement: .init(.more, $0))
    } + [
        ActionDescriptor(id: "brim.stop", title: "停止", role: .control(.finish)), ActionDescriptor(id: "brim.key", title: "只有快捷键", entries: [.hotkey]),
        ActionDescriptor(id: "brim.image", title: "要图片", accepts: [.image]), ActionDescriptor(id: "brim.local", title: "界面内", scope: "test.brim"),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}
/// 首层后两项的替身，编号与正式的相同。
@MainActor private final class Words: Component {
    static var refused: Set<ActionID> = []
    nonisolated static let manifest = ComponentManifest(id: "test.words", title: "文字", enabledByDefault: true, actions: [
        ActionDescriptor(id: "translate.text", title: "文字翻译", placement: .init(.primary, 1)), ActionDescriptor(id: "ocr.text.region", title: "截图 OCR", placement: .init(.primary, 2)),
        ActionDescriptor(id: "capture.shot.region", title: "区域截图", placement: .init(.primary, 3)),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    func availability(of action: ActionID) -> ActionError? { Self.refused.contains(action) ? .stale : nil }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 同上，动作、保持项与活动由替身给。
@MainActor @Suite(.serialized) final class 菜单按声明生成 {
    private let folder = temporaryFolder(), desk = FakeDesk(), app: Composition
    private var front: ScreenTarget?, asked = 0, keys: [ActionID: KeyCombo] = [:]
    private lazy var content = MenuContent(center: app.center, shortcut: { [unowned self] in keys[$0] }, runtime: app.runtime,
                                           front: { [unowned self] in asked += 1; return front })
    init() throws {
        desk.windows = { [] }; desk.isActive = false   // 不看真实的窗口：动作的占用结束时会替别的套件开着的窗口接着占用
        Declared.holdings = []; Declared.activities = []; Declared.refused = []; Declared.calls = []
        Layouts.activities = []; Layouts.targets = [:]; Layouts.refused = []; Words.refused = []
        // 三个组件分在三个功能里，前两个借用正式的编号来归类。
        let registrations = [Registration(plugin: "clipboard", components: [Declared.self]), Registration(plugin: "windows", components: [Layouts.self]),
                             Registration(plugin: "ocr", components: [Words.self])]
        app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder,
                          permissions: NoPermissions(), focus: desk.focus, registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func open() -> NSMenu { let menu = NSMenu(); content.menuNeedsUpdate(menu); return menu }
    /// 让组件有实例：没有实例时菜单不会去问它。
    private func wake(_ action: ActionID) async throws { _ = try await app.center.start(Invocation(action: action, source: .menu)).value.get() }
    private func row(_ title: String, in menu: NSMenu?) throws -> NSMenuItem { try #require(menu?.items.first { $0.title == title }, "\(title)") }

    @Test func 首层四项次序固定_不可用的不列() async throws {
        #expect(open().titles == ["搜索", "区域截图", "截图 OCR", "文字翻译", "-", "全部工具", "设置…", "退出"])   // 与组件自己排的次序无关
        try await wake("translate.text")
        Words.refused = ["ocr.text.region"]
        #expect(open().titles == ["搜索", "区域截图", "文字翻译", "-", "全部工具", "设置…", "退出"])
        #expect(open().tools?.titles.contains("截图 OCR") == false)
        try await app.runtime.disable(["test.words"])
        #expect(open().titles == ["搜索", "-", "全部工具", "设置…", "退出"])
    }

    @Test func 超过八个的收进子菜单_按section分段_不超过的照旧() async throws {
        let tools = open().tools
        #expect(tools?.titles == ["搜索", "打开历史", "暂停记录", "清空…", "失败", "-", "文字翻译", "截图 OCR", "区域截图", "-", "窗口布局", "-", "管理功能…"])   // 没收起的不看 section
        let row = try row("窗口布局", in: tools)
        #expect(row.image != nil && row.badge == nil)
        // 次序号交错也只在换段处画线；`group` 不同不算换段。
        #expect(row.submenu?.titles == ["布局0", "布局2", "布局4", "布局6", "-", "布局1", "布局3", "布局5", "布局7", "-", "拖动吸附"])
        tools?.update(); row.submenu?.update()
        #expect(row.isEnabled && row.submenu?.items.filter { !$0.isSeparatorItem }.allSatisfy { $0.isEnabled } == true)

        // 前台是被排除的应用时布局动作都不可用，仍是一行子菜单，里面只剩可用的。
        try await wake("tile.0")
        Layouts.refused = Set((0..<7).map { ActionID(rawValue: "tile.\($0)") })
        #expect(open().tools?.titles == tools?.titles)
        #expect(try self.row("窗口布局", in: open().tools).submenu?.titles == ["布局7", "-", "拖动吸附"])
        Layouts.refused.formUnion(["tile.7", "tile.snap"])                // 一个都不剩才不列
        #expect(open().tools?.titles.suffix(3) == ["区域截图", "-", "管理功能…"])
    }

    @Test func 清单里正好八个的平铺_进不了菜单的不算数() throws {
        let registrations = [Registration(plugin: "windows", components: [Brim.self])]
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "brim").path)), dataFolder: folder,
                              permissions: NoPermissions(), focus: desk.focus, registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        content = MenuContent(center: app.center, shortcut: { _ in nil }, runtime: app.runtime)
        #expect(open().tools?.titles == ["搜索", "-"] + (0..<8).map { "动作\($0)" } + ["-", "管理功能…"])
    }

    @Test func 带状态文字的保持项_一行只读的状态加动作_数量为零不画徽章() async throws {
        Declared.holdings = [Holding(title: "显示隐藏的", symbol: "eye.slash", count: 3, action: "decl.open"),
                             Holding(title: "剪贴板历史", symbol: "doc.on.clipboard", count: 0, action: "decl.pause", detail: "正在记录", more: ["decl.clear"])]
        #expect(open().titles.first == "搜索")                            // 没有实例就不问
        try await wake("decl.open")
        let menu = open()
        #expect(menu.titles.prefix(7) == ["剪贴板历史 正在记录", "暂停记录", "清空…", "-", "显示隐藏的", "-", "搜索"])
        menu.update()
        #expect(menu.items[0].badge == nil && !menu.items[0].isEnabled && menu.items[0].image != nil && menu.items[1].isEnabled && menu.items[1].image != nil)
        #expect(menu.items[4].badge?.itemCount == 3 && menu.items[4].isEnabled)
        #expect(menu.tools?.titles.prefix(3) == ["搜索", "失败", "-"])      // 已在活动行里的不再列
        Declared.calls = []
        try menu.choose("暂停记录"); try menu.choose("清空…"); try menu.choose("显示隐藏的")
        #expect(await eventually { Declared.calls.map(\.action) == ["decl.pause", "decl.clear", "decl.open"] })

        Declared.holdings[1].detail = "已暂停"; Declared.holdings[1].count = 2
        Declared.refused = ["decl.clear"]                                 // 此刻点不了的不列
        #expect(open().titles.prefix(3) == ["剪贴板历史 已暂停", "暂停记录", "-"] && open().items[0].badge?.itemCount == 2)
        Declared.refused = ["decl.pause"]                                 // 动作点不了，这一项整个不列
        #expect(open().titles.first == "显示隐藏的")
        // 没有状态文字的，其他动作也跟在它后面。
        Declared.refused = []; Declared.holdings = [Holding(title: "显示隐藏的", symbol: "eye.slash", count: 1, action: "decl.open", more: ["decl.clear"])]
        #expect(open().titles.prefix(4) == ["显示隐藏的", "清空…", "-", "搜索"])
    }

    @Test func 保持项给菜单另写的_照它列_空的不列() async throws {
        try await wake("decl.open")
        let row = Holding(title: "显示隐藏的", symbol: "eye.slash", count: 2, action: "decl.open")
        Declared.holdings = [Holding(title: "3 张", symbol: "pin", count: 0, action: "decl.open", detail: "2 张隐藏", more: ["decl.clear"], menu: [row])]
        let menu = open()
        #expect(menu.titles.prefix(3) == ["显示隐藏的", "-", "搜索"] && menu.items[0].badge?.itemCount == 2)
        #expect(menu.tools?.titles.contains("清空…") == true)             // 没写进菜单这几行的，全部工具里照列
        Declared.holdings[0].menu = []
        #expect(open().titles.first == "搜索" && open().tools?.titles.contains("打开历史") == true)
    }

    @Test func 只有声明了是开关的才打勾_而且要是自己的活动() async throws {
        func snap() throws -> NSMenuItem { try row("拖动吸附", in: row("窗口布局", in: open().tools).submenu) }
        func activity(_ control: ActionID, _ state: Activity.State = .listening) -> Activity { Activity(id: control.rawValue, title: "", symbol: "", state: state, control: control) }
        #expect(try snap().state == .off)
        try await wake("tile.0"); try await wake("decl.open")
        Declared.activities = [activity("tile.snap"), activity("decl.pause", .running)]   // 别的组件报的不算
        #expect(try snap().state == .off && row("暂停记录", in: open().tools).state == .off)
        Layouts.activities = [activity("tile.snap")]
        #expect(try snap().state == .on && snap().badge == nil)
        #expect(try row("窗口布局", in: open().tools).submenu?.items.filter { $0.state == .on }.count == 1)
    }

    @Test func 被系统暂缓时行尾写原因_占用快捷键的位置_用户按的暂停不写() async throws {
        keys = ["decl.pause": KeyCombo(38, [.control, .command])]
        try await wake("decl.open")
        func badge() throws -> String? { try row("暂停记录", in: open().tools).badge?.stringValue }
        #expect(try badge() == "⌃⌘J")
        Declared.activities = [Activity(id: "a", title: "", symbol: "", state: .running, control: "decl.pause"),
                               Activity(id: "b", title: "", symbol: "", state: .deferred(.recording), control: "decl.pause")]
        #expect(try badge() == "录屏结束后继续")
        #expect(try row("暂停记录", in: open().tools).state == .off)
        Declared.activities[1].state = .paused
        #expect(try badge() == "⌃⌘J")
    }

    @Test func 打开时取一次前台窗口_只交给要目标的动作() async throws {
        let window = ScreenTarget.window(.init(number: 5, processID: 7))
        // 这扇窗并不存在，所以换一个总说目标还在的路由；其余照旧。
        let center = CommandRouter(catalog: app.center.catalog, capabilities: app.capabilities, host: app.runtime, permissions: NoPermissions(), isTargetCurrent: { $0 == window })
        content = MenuContent(center: center, shortcut: { _ in nil }, front: { [unowned self] in asked += 1; return front })
        front = window
        let list = try row("窗口布局", in: open().tools).submenu
        #expect(asked == 1)
        front = nil                                                       // 菜单开着时前台变了，仍用打开时的那扇
        for title in ["布局0", "拖动吸附"] { try list?.choose(title) }
        #expect(await eventually { Layouts.targets.count == 2 })
        #expect(Layouts.targets == ["tile.0": window, "tile.snap": nil] && asked == 1)
        try open().choose("布局1")
        #expect(await eventually { Layouts.targets["tile.1"] == .some(nil) } && asked == 2)   // 取不到就不带，由组件说明
    }
    /// 用假窗口的用例都换了核对，正式接的是哪一个要另外看住。
    @Test func 正式的路由照真实的屏幕核对目标() async throws {
        var failures: [ActionError] = []
        app.center.onFailure = { failures.append($1) }
        let gone = ScreenTarget.window(.init(number: .max - 7, processID: 7)), display = ScreenTarget.display(try #require(ScreenTargets.displays().first))
        #expect(throws: ActionError.stale) { try app.center.start(Invocation(action: "tile.0", source: .menu, target: gone)) }
        _ = try await app.center.start(Invocation(action: "tile.1", source: .menu, target: display)).value.get()
        #expect(Layouts.targets == ["tile.1": display] && failures == [.stale])
    }

    @Test func 失败标题先读清单_再查旧表() {
        let catalog = app.center.catalog
        #expect(FailureNotice.title(for: "decl.fail", in: catalog) == "没有识别" && FailureNotice.title(for: "decl.open", in: catalog) == "没有完成")
        #expect(FailureNotice.title(for: "capture.shot.region", in: catalog) == "没截到图" && FailureNotice.title(for: "没有这个", in: catalog) == "没有完成")
    }

    @Test func 组件交代过的失败不弹窗_功能页照记() async throws {
        Declared.failure = .failed(.told, "没有麦克风权限")
        let result = try await app.center.start(Invocation(action: "decl.fail", source: .menu)).value
        #expect(throws: Declared.failure) { try result.get() }
        #expect(!desk.focus.isListening)                                  // 弹窗会当场占住焦点，直到有人点它
        #expect(app.pluginCenter.lastFailure(of: "test.declared")?.error == Declared.failure)
    }
}
