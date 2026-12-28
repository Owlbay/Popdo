import AppKit
import Contracts
import Foundation
import PluginRuntime
@testable import Popdo
import SwiftUI
import Testing
import Words

/// 测试组件共用的行为，按组件编号取。
@MainActor private final class Part {
    static var parts: [ComponentID: Part] = [:]
    static func of(_ id: ComponentID) -> Part { parts[id] ?? { let part = Part(); parts[id] = part; return part }() }
    var created = 0, error: ActionError?
    /// 停下时先等它放行，用来停在「正在停止」。
    var gate: Task<Void, Never>?
    /// 动作执行到一半要做的事。
    var work: () async -> Void = {}
    /// 动作返回之后还在后台做的事。
    var background: ((Owner) -> Void)?
    /// 执行后占着的一份，收尾时放掉；`keepsHold` 时不放，即没停干净。
    var bytes = 0, takesHold = false, keepsHold = false
    private var hold: Hold?

    func start(_ context: ComponentContext) { created += 1; _ = try? context.service(.preferences).load(Int.self) { _, _ in throw ActionError.stale } }
    func perform(_ context: ComponentContext) async throws(ActionError) -> Content {
        if let error { throw error }
        await work()
        background?(context.owner); background = nil
        if takesHold { hold = context.owner.ledger.hold(label: "麦克风", bytes: bytes, for: context.owner) }
        return .empty
    }
    func stop() async { await gate?.value; if !keepsHold { hold?.release(); hold = nil } }
}
@MainActor private protocol Fake: Component { var context: ComponentContext { get } }
extension Fake {
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await Part.of(Self.manifest.id).perform(context) }
    func shutdown() async throws(ActionError) { await Part.of(Self.manifest.id).stop() }
}
/// 像截图：要权限、有设置和数据；有一个只在选区里出现的工具。
@MainActor private final class Shoot: Fake {
    nonisolated static let manifest = ComponentManifest(id: "page.shoot", title: "取景", enabledByDefault: true, actions: [
        ActionDescriptor(id: "page.take", title: "拍一张", aliases: ["快照"], symbol: "camera", permissions: [.screenCapture], suggestedKey: KeyCombo(1, [.control, .command])),
        ActionDescriptor(id: "page.brush", title: "画笔", aliases: ["涂抹"], entries: [.selectionToolbar]),
    ], optional: [Capability.preferences.id, "page.text"], permissions: [.screenCapture: "测试用途"], storedData: ["记录"], symbol: "camera")
    let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context; Part.of("page.shoot").start(context) }
}
@MainActor private final class Board: Fake {
    nonisolated static let manifest = ComponentManifest(id: "page.board", title: "图板", enabledByDefault: true, actions: [
        ActionDescriptor(id: "page.pin", title: "贴上去"), ActionDescriptor(id: "page.unpin", title: "揭下来"),
    ], optional: [Capability.preferences.id])
    let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context; Part.of("page.board").start(context) }
}
/// 单组件功能，另给取景提供可选搭配、给译图提供必需的能力。
@MainActor private final class Reader: Fake {
    nonisolated static let manifest = ComponentManifest(id: "page.reader", title: "OCR", enabledByDefault: true, actions: [ActionDescriptor(id: "page.read", title: "取字")],
                                                         optional: [Capability.preferences.id], provides: ["page.text"], storedData: ["历史"])
    let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context; Part.of("page.reader").start(context) }
}
/// 两个默认都关。
@MainActor private final class Film: Fake {
    nonisolated static let manifest = ComponentManifest(id: "page.film", title: "影片", enabledByDefault: false, actions: [ActionDescriptor(id: "page.film", title: "录影片")])
    let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context }
}
@MainActor private final class Translate: Fake {
    nonisolated static let manifest = ComponentManifest(id: "page.translate", title: "译图", enabledByDefault: false, actions: [ActionDescriptor(id: "page.translate", title: "翻译图片", requires: ["page.text"])])
    let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context }
}
/// 取字的两样搭配名称相同，能力不同。
@MainActor private final class Taker: Fake {
    nonisolated static let manifest = ComponentManifest(id: "mate.taker", title: "取字", enabledByDefault: true, actions: [], optional: ["mate.one", "mate.two"])
    let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context }
}
@MainActor private final class MateA: Fake {
    nonisolated static let manifest = ComponentManifest(id: "mate.a", title: "OCR", enabledByDefault: true, actions: [], provides: ["mate.one"])
    let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context }
}
@MainActor private final class MateB: Fake {
    nonisolated static let manifest = ComponentManifest(id: "mate.b", title: "OCR", enabledByDefault: true, actions: [], provides: ["mate.two"])
    let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context }
}

@MainActor private final class Permissions: PermissionAccess {
    var granted: Set<Permission> = [], asked: Set<Permission> = []
    private(set) var requests = 0, opened: [Permission] = []
    func isGranted(_ permission: Permission) -> Bool { granted.contains(permission) }
    func wasAsked(_ permission: Permission) -> Bool { asked.contains(permission) }
    func request(_ permission: Permission, reason: String) async -> Bool { requests += 1; return false }
    func openSettings(_ permission: Permission) { opened.append(permission) }
}

/// 「功能」总页与各功能页共用一个勾选面板的状态。视图不放进窗口，面板因此弹不出来，只看换页后这个状态还在不在。
@MainActor @Suite final class 勾选面板换页 {
    private let folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private struct Pages: View {
        let app: Composition, page: String
        var body: some View {
            switch page {
            case "film": FeaturePage(model: app.pluginCenter, shortcuts: app.shortcuts, id: "film")
            case "features": FeaturesPage(model: app.pluginCenter) {}
            default: Text(page)
            }
        }
    }
    /// 名称相同的两样搭配各占一行。
    @Test func 搭配按能力认_同名的都列出来_关掉哪个变哪行() async throws {
        let registrations = [Registration(plugin: "mate", components: [Taker.self, MateA.self, MateB.self])]
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder,
                              permissions: Permissions(), focus: FakeDesk().focus, registrations: registrations,
                              plugins: Composition.plugins(from: [PluginManifest(id: "mate", title: "搭", components: [])], registrations))
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        #expect(app.pluginCenter.partners(of: Taker.manifest).map(\.id) == ["mate.one", "mate.two"] && app.pluginCenter.partners(of: Taker.manifest).map(\.title) == ["OCR", "OCR"])
        let page = Offstage(FeaturePage(model: app.pluginCenter, shortcuts: app.shortcuts, id: "mate"), width: 636, height: 560)
        func mates() -> [String] { page.texts.filter { $0.hasPrefix("可搭配「OCR」") } }
        #expect(mates() == ["可搭配「OCR」", "可搭配「OCR」"], "\(page.texts)")
        // 编号重复要到画好之后再变才画错。
        await app.pluginCenter.setComponent("mate.b", on: false)
        #expect(app.pluginCenter.partners(of: Taker.manifest).map(\.isOn) == [true, false])
        for _ in 0..<10 { page.view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(5)) }
        #expect(mates() == ["可搭配「OCR」", "可搭配「OCR」，未开启"], "\(page.texts)")
    }
    /// 要设 TEST_RUNNER_POPDO_LANGUAGE=en 才跑。名称放进句子里只大写句首，作标题时每个实词大写。
    @Test(.enabled(if: Words.language == .en)) func 英文里设置读不出来是整句_勾选面板的标题大写() async throws {
        let registrations = [Registration(plugin: "film", components: [Film.self, Translate.self])]
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder,
                              permissions: Permissions(), focus: FakeDesk().focus, registrations: registrations,
                              plugins: Composition.plugins(from: [PluginManifest(id: "film", title: "Record", symbol: "record.circle", components: [])], registrations))
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        #expect(app.pluginCenter.hostItems.map(\.damaged) == ["Feature switches can’t be read", "Couldn’t read shortcut settings", "Service settings can’t be read"])
        #expect(app.pluginCenter.hostItems.map(\.title) == ["Feature Switches", "Shortcut Settings", "Service Settings"])
        await app.pluginCenter.setPlugin("film", on: true)
        let sheet = Offstage(ChooseComponentsView(plugin: try #require(app.pluginCenter.choosing)) { _ in }, width: 420)
        #expect(sheet.texts.contains("Which Features of “Record” Do You Want to Turn On?"), "\(sheet.texts)")
    }
    @Test(arguments: [("film", "features"), ("features", "film"), ("features", "别的页")]) func 面板开着时换页_不带到别的页(from: String, to: String) async throws {
        let registrations = [Registration(plugin: "film", components: [Film.self, Translate.self])]
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder,
                              permissions: Permissions(), focus: FakeDesk().focus, registrations: registrations,
                              plugins: Composition.plugins(from: [PluginManifest(id: "film", title: "录制", symbol: "record.circle", components: [])], registrations))
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        let view = NSHostingView(rootView: Pages(app: app, page: from))
        view.frame = CGRect(x: 0, y: 0, width: 636, height: 560); view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        await app.pluginCenter.setPlugin("film", on: true)
        try #require(app.pluginCenter.choosing?.id == "film")
        view.rootView = Pages(app: app, page: to); view.layoutSubtreeIfNeeded()
        #expect(await eventually { app.pluginCenter.choosing == nil })
        #expect(app.runtime.switches.enabled.isEmpty)
    }
}

@MainActor @Suite(.serialized, .ownsScreen) final class 功能页 {
    private let folder = temporaryFolder(), defaults = UserDefaults.fresh, desk = FakeDesk(), permissions = Permissions(), shell = RecordingShell()
    private let shoot: Part, board: Part, reader: Part
    private var restarts = 0
    private var settings: PopdoSettingsWindow?
    init() { Part.parts = [:]; shoot = Part.of("page.shoot"); board = Part.of("page.board"); reader = Part.of("page.reader") }
    isolated deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch(recovering: Bool = false, extra: [PluginManifest] = []) -> Composition {
        let registrations = [Registration(plugin: "image", components: [Shoot.self, Board.self]), Registration(plugin: "text", components: [Reader.self]),
                             Registration(plugin: "film", components: [Film.self, Translate.self])]
        let headers = [PluginManifest(id: "image", title: "图像", symbol: "photo", order: 1, components: []), PluginManifest(id: "text", title: "OCR", symbol: "text.viewfinder", order: 2, components: []),
                       PluginManifest(id: "film", title: "录制", symbol: "record.circle", order: 3, components: [])]
        let app = Composition(shell: shell, recovering: recovering, defaults: defaults, dataFolder: folder, permissions: permissions, focus: desk.focus,
                              registrations: registrations, plugins: Composition.plugins(from: headers, registrations) + extra)
        app.pluginCenter.start(); app.shortcuts.start()
        return app
    }
    private func present(_ app: Composition, _ page: String) throws -> NSWindow {
        let settings = PopdoSettingsWindow(focus: desk.focus, autosaveName: "") { [weak self] in app.pluginCenter.entries(shortcuts: app.shortcuts) { self?.restarts += 1 } }
        self.settings = settings
        app.attachDialogs { [weak settings] in settings?.window }
        settings.present(page)
        // 窗口拿不到键盘时 SwiftUI 不建无障碍树；像旁白那样声明一声就会建，读文字因此不用抢前台。
        NSApp.accessibilitySetValue(true, forAttribute: .enhanced)
        return try #require(settings.window)
    }
    private func close(_ window: NSWindow) { window.close(); NSApp.accessibilitySetValue(false, forAttribute: .enhanced) }
    private func run(_ app: Composition, _ action: ActionID) async throws { _ = try await app.center.start(Invocation(action: action, source: .menu)).value.get() }
    private func enabled(_ app: Composition) -> Set<ComponentID> { app.runtime.switches.enabled }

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
    private func texts(_ window: NSWindow) -> [String] { nodes(window).flatMap(names) }
    private func shows(_ text: String, _ window: NSWindow) async -> Bool { await eventually { self.texts(window).contains(text) } }
    private func hides(_ text: String, _ window: NSWindow) async -> Bool { await eventually { !self.texts(window).contains(text) } }
    private func control(_ name: String, _ role: NSAccessibility.Role, in window: NSWindow) -> [NSObject] {
        nodes(window).filter { read($0, "accessibilityRole", .role) as? String == role.rawValue && names($0).contains(name) }
    }
    private func isEnabled(_ node: NSObject?) -> Bool? { node?.value(forKey: "accessibilityEnabled") as? Bool }
    private func isOn(_ node: NSObject?) -> Bool? { node.flatMap { read($0, "accessibilityValue", .value) as? Int }.map { $0 != 0 } }
    /// 像旁白那样按下按钮或开关。文字先出来、按钮随后才恢复可点，所以等到能点再按。
    private func pressControl(_ name: String, _ role: NSAccessibility.Role = .button, at index: Int = 0, in window: NSWindow) async throws {
        _ = await eventually { let found = self.control(name, role, in: window); return found.indices.contains(index) && self.isEnabled(found[index]) == true }
        let found = control(name, role, in: window)
        try #require(found.indices.contains(index), "\(name)：\(texts(window))")
        let press = Selector(("accessibilityPerformPress"))
        _ = unsafeBitCast(found[index].method(for: press), to: (@convention(c) (NSObject, Selector) -> Bool).self)(found[index], press)
    }
    private func view<V: NSView>(_ type: V.Type, in window: NSWindow) -> V? {
        func find(_ view: NSView) -> V? { view as? V ?? view.subviews.lazy.compactMap(find).first }
        return window.contentView.flatMap(find)
    }

    // MARK: 内容

    @Test func 只列已登记的组件与可绑定的动作() async throws {
        let app = launch(), window = try present(app, "image"); defer { close(window) }
        #expect(await shows("拍一张", window))
        #expect(control("开启取景", .checkBox, in: window).count == 1 && control("开启图板", .checkBox, in: window).count == 1 && control("开启图像", .checkBox, in: window).count == 1)
        let shown = Set(texts(window))
        #expect(shown.isSuperset(of: ["贴上去", "揭下来"]) && shown.isDisjoint(with: ["画笔", "取字", "影片"]))   // 画具与别的功能不在这一页
        #expect(app.pluginCenter.symbol(of: "page.shoot") == "camera" && app.pluginCenter.symbol(of: "page.board") == "photo")   // 没写图标的用功能的
        #expect(shoot.created == 0 && board.created == 0 && permissions.requests == 0)
    }

    @Test func 单组件功能只有一个开关() async throws {
        let app = launch(), window = try present(app, "text"); defer { close(window) }
        #expect(await shows("取字", window))
        #expect(control("开启 OCR", .checkBox, in: window).count == 1 && control("OCR", .image, in: window).isEmpty)
        try await pressControl("开启 OCR", .checkBox, in: window)
        #expect(await eventually { !self.enabled(app).contains("page.reader") && self.isOn(self.control("开启 OCR", .checkBox, in: window).first) == false })
        // 开关只剩页头那个，状态与处理入口仍要有地方放。
        await app.pluginCenter.setPlugin("text", on: true)
        reader.takesHold = true; reader.keepsHold = true
        try await run(app, "page.read")
        await app.pluginCenter.setPlugin("text", on: false)
        #expect(await shows("仍占用：麦克风", window))
        #expect(control("重新停止「OCR」", .button, in: window).count == 1 && control("开启 OCR", .checkBox, in: window).count == 1)
        reader.keepsHold = false
        try await pressControl("重新停止「OCR」", in: window)
        #expect(await hides("仍占用：麦克风", window))
    }

    @Test func 总开关关着时单独打开一个组件_只启用它() async throws {
        let app = launch(), window = try present(app, "image"); defer { close(window) }
        #expect(await shows("开启图像", window))
        try await pressControl("开启图像", .checkBox, in: window)
        #expect(await eventually { self.enabled(app) == ["page.reader"] && self.isOn(self.control("开启图像", .checkBox, in: window).first) == false })
        #expect(isEnabled(control("开启图板", .checkBox, in: window).first) == true)
        try await pressControl("开启图板", .checkBox, in: window)
        #expect(await eventually { self.enabled(app) == ["page.reader", "page.board"] })
        #expect(await eventually { self.isOn(self.control("开启图像", .checkBox, in: window).first) == true && self.isOn(self.control("开启取景", .checkBox, in: window).first) == false })
        #expect(shoot.created == 0 && board.created == 0)
    }

    @Test(arguments: ["film", "features"]) func 默认都关的功能先勾选(page: String) async throws {
        let app = launch(), window = try present(app, page); defer { close(window) }
        #expect(await shows("开启录制", window))
        try await pressControl("开启录制", .checkBox, in: window)
        #expect(await eventually { window.attachedSheet != nil } && app.pluginCenter.choosing?.id == "film" && enabled(app).isDisjoint(with: ["page.film", "page.translate"]))
        #expect(isOn(control("开启录制", .checkBox, in: window).first) == false)   // 还没选，不能停在打开的样子
        await app.pluginCenter.open(["page.film"])
        #expect(await eventually { window.attachedSheet == nil && self.isOn(self.control("开启录制", .checkBox, in: window).first) == true })
    }

    @Test func 勾选面板开着时去总页_再回来_都不再弹出() async throws {
        let app = launch(), window = try present(app, "film"); defer { close(window) }
        await app.pluginCenter.setPlugin("film", on: true)
        try #require(await eventually { window.attachedSheet != nil })
        for page in ["features", "film"] {                                    // 菜单里的「管理功能…」
            settings?.present(page)
            #expect(await eventually { window.attachedSheet == nil && app.pluginCenter.choosing == nil }, "\(page)")
            try await Task.sleep(for: .milliseconds(300))
            #expect(window.attachedSheet == nil && app.pluginCenter.choosing == nil, "\(page)")
        }
    }

    @Test func 键帽与快捷键页是同一份绑定() async throws {
        let app = launch(), window = try present(app, "image"); defer { close(window) }
        let free = KeyCombo(5, [.control, .option, .command])
        #expect(await shows("「拍一张」的快捷键", window))
        try await pressControl("「拍一张」的快捷键", in: window)                    // 点「+」就地录入
        #expect(app.shortcuts.recording == "page.take" && app.hotkeys.isRecording)
        #expect(await shows("正在录入", window))
        app.shortcuts.recorder.press(free); app.shortcuts.recorder.release()
        #expect(app.hotkeys.bindings["page.take"]?.combo == free && app.shortcuts.recording == nil && app.shortcuts.row("page.take")?.binding?.combo == free)
        #expect(await shows(free.spokenText, window))
        app.shortcuts.clear("page.take"); #expect(await hides(free.spokenText, window))
        // 换页即结束录入，否则全部全局键一直停着。
        app.shortcuts.begin("page.pin"); settings?.present("text")
        #expect(await eventually { app.shortcuts.recording == nil && !app.hotkeys.isRecording })
        #expect(app.shortcuts.isWatching && app.pluginCenter.isWatching)      // 页面不启停共用的模型
    }

    @Test func 缺搭配的动作写明需要谁_点去开启就开() async throws {
        let app = launch(), window = try present(app, "film"); defer { close(window) }
        await app.pluginCenter.open(["page.translate"])
        #expect(await shows("翻译图片", window)); #expect(!texts(window).contains("需要 OCR"))
        await app.pluginCenter.setPlugin("text", on: false)
        #expect(await shows("需要 OCR", window))
        try await pressControl("需要 OCR，去开启", in: window)
        #expect(await eventually { self.enabled(app).contains("page.reader") }); #expect(await hides("需要 OCR", window))
        await app.pluginCenter.setComponent("page.translate", on: false)
        #expect(await eventually { app.shortcuts.row("page.translate")?.status == .paused("译图未开启", enable: "page.translate") })
        #expect(!texts(window).contains("译图未开启"))                        // 自己的开关就在上面，不再说
    }

    @Test func 可选搭配写在组件行下() async throws {
        let app = launch(), window = try present(app, "image"); defer { close(window) }
        #expect(await shows("可搭配「OCR」", window))
        await app.pluginCenter.setPlugin("text", on: false)
        #expect(await shows("可搭配「OCR」，未开启", window))
    }
    @Test func 恢复模式下不把开着的搭配说成未开启() async throws {
        let app = launch(recovering: true), window = try present(app, "image"); defer { close(window) }
        #expect(await shows("拍一张", window)); #expect(enabled(app).contains("page.reader"))
        #expect(texts(window).filter { $0.contains("可搭配") } == ["可搭配「OCR」"])
    }

    // MARK: 状态

    @Test func 正在停止时转圈_开关拨不动() async throws {
        let app = launch(), window = try present(app, "image"); defer { close(window) }
        try await run(app, "page.pin")
        let (stream, open) = AsyncStream<Void>.makeStream()
        board.gate = Task { for await _ in stream { break } }
        let stop = Task { await app.pluginCenter.setComponent("page.board", on: false) }
        #expect(await shows("正在停止", window))
        #expect(isEnabled(control("开启图板", .checkBox, in: window).first) == false && isEnabled(control("开启图像", .checkBox, in: window).first) == false)
        open.yield(); await stop.value
        #expect(await hides("正在停止", window)); #expect(isEnabled(control("开启图板", .checkBox, in: window).first) == true)
    }

    @Test func 没有停干净_写原因_给重试() async throws {
        let app = launch(), window = try present(app, "image"); defer { close(window) }
        board.takesHold = true; board.keepsHold = true
        try await run(app, "page.pin")
        await app.pluginCenter.setComponent("page.board", on: false)
        #expect(await shows("仍占用：麦克风", window))
        #expect(control("开启图板", .checkBox, in: window).isEmpty)           // 放干净之前不能再开
        #expect(settings?.model.entries.first { $0.id == "image" }?.needsAttention == true)
        board.keepsHold = false
        try await pressControl("重新停止「图板」", in: window)
        #expect(await hides("仍占用：麦克风", window)); #expect(await shows("开启图板", window))
        #expect(await eventually { app.pluginCenter.row("page.board")?.state == .off && self.settings?.model.entries.first { $0.id == "image" }?.needsAttention == false })
    }

    @Test func 设置读不出来_给重置() async throws {
        defaults.set(Data("坏的".utf8), forKey: "preferences.page.board")
        let app = launch(), window = try present(app, "image"); defer { close(window) }
        #expect(await shows("贴上去", window)); #expect(!texts(window).contains("设置读不出来"))   // 没建实例之前不知道坏了
        try await run(app, "page.pin")
        #expect(await shows("设置读不出来", window))
        #expect(control("开启图板", .checkBox, in: window).count == 1)
        try await pressControl("重置「图板」的设置…", in: window)
        try await click("重置", in: "重置「图板」的设置？")
        #expect(await hides("设置读不出来", window)); #expect(defaults.data(forKey: "preferences.page.board") == nil && enabled(app).contains("page.board"))
    }

    @Test func 最近一次没完成_写原因_点知道了收起() async throws {
        let app = launch(), window = try present(app, "image"); defer { close(window) }
        app.pluginCenter.record("page.pin", .failed(.file, "自动测试写不进去"))
        #expect(await shows("自动测试写不进去", window))
        #expect(settings?.model.entries.first { $0.id == "image" }?.needsAttention == true)
        try await pressControl("知道了", in: window)
        #expect(await hides("自动测试写不进去", window)); #expect(app.pluginCenter.row("page.board")?.issues == [])
        app.pluginCenter.record("page.pin", .stale)                         // 不算故障的原因也说，但不标三角
        #expect(await shows("内容或目标变了", window)); #expect(settings?.model.entries.first { $0.id == "image" }?.needsAttention == false)
    }

    // MARK: 权限

    @Test func 问过仍没给_有警告条和三角_点了打开系统设置() async throws {
        permissions.asked = [.screenCapture]
        let app = launch(), window = try present(app, "image"); defer { close(window) }
        #expect(await shows("图像需要「录屏」权限", window))
        #expect(texts(window).filter { $0 == "缺录屏权限" }.count == 1 && isEnabled(control("开启取景", .checkBox, in: window).first) == true)
        #expect(control("去允许「录屏」", .button, in: window).count == 2 && settings?.model.entries.first { $0.id == "image" }?.needsAttention == true)
        for index in 0..<2 { try await pressControl("去允许「录屏」", at: index, in: window) }
        #expect(permissions.opened == [.screenCapture, .screenCapture] && permissions.requests == 0)
        app.pluginCenter.record("page.take", .needsPermission(.screenCapture))   // 上面已经说了，不再重复一行
        #expect(app.pluginCenter.failureReason(of: "page.shoot") == nil)
        permissions.granted = [.screenCapture]
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #expect(await hides("图像需要「录屏」权限", window)); #expect(await hides("缺录屏权限", window))
    }

    @Test func 没问过_没有警告条也没有三角_问完被拒才出现() async throws {
        let app = launch(), window = try present(app, "image"); defer { close(window) }
        #expect(await shows("拍一张", window))
        #expect(!texts(window).contains { $0.contains("权限") || $0.hasPrefix("去允许") } && settings?.model.entries.first { $0.id == "image" }?.needsAttention == false)
        #expect(permissions.requests == 0 && permissions.opened.isEmpty)
        permissions.asked = [.screenCapture]; app.pluginCenter.record("page.take", .needsPermission(.screenCapture))
        #expect(await shows("图像需要「录屏」权限", window))
        await app.pluginCenter.setComponent("page.shoot", on: false)        // 关着的组件用不到
        #expect(await hides("图像需要「录屏」权限", window))
    }

    // MARK: 运行中

    @Test func 运行中_看任务和占着的资源_不看有没有实例() async throws {
        let app = launch(), center = app.pluginCenter
        func isRunning() -> Bool? { center.entries(shortcuts: app.shortcuts) {}.first { $0.id == "image" }?.isRunning }
        board.takesHold = true; board.bytes = 192                           // 像钉着一张贴图：只占内存
        var during: Bool?
        board.work = { during = isRunning() }
        try await run(app, "page.pin")
        #expect(during == true && isRunning() == false && center.row("page.board")?.state == .live)
        board.bytes = 0; board.work = {}                                    // 像占着麦克风
        try await run(app, "page.pin")
        #expect(isRunning() == true)
        await center.setPlugin("image", on: false); #expect(isRunning() == false)
    }
    /// 账本放掉占用时不通知，后台工作结束又不经过会话，得自己回头看。
    @Test func 后台工作自己结束_运行中随之消失() async throws {
        let app = launch(), center = app.pluginCenter, (stream, open) = AsyncStream<Void>.makeStream()
        func isRunning() -> Bool? { center.entries(shortcuts: app.shortcuts) {}.first { $0.id == "image" }?.isRunning }
        var work: Task<Void, Never>?
        board.background = { owner in work = Task { _ = try? await owner.run("保存图片", work: { for await _ in stream { break } }, commit: { $0 }) } }
        try await run(app, "page.pin")
        try #require(await eventually { !app.ledger.entries(of: "page.board").isEmpty })
        try await run(app, "page.unpin")                                    // 期间别的动作触发一次刷新
        #expect(isRunning() == true)
        open.yield(); await work?.value
        #expect(await eventually { isRunning() == false })
    }

    // MARK: 重置入口

    @Test func 更多和右键菜单都能重置() async throws {
        let app = launch(), window = try present(app, "image"); defer { close(window) }
        try app.vault.preferences("page.board", version: 1).save(7)
        try await run(app, "page.pin")
        #expect(await eventually { self.view(MoreButton.Button.self, in: window) != nil })
        let more = NSMenu(try #require(view(MoreButton.Button.self, in: window)).sections, title: "")
        #expect(more.items.map(\.title) == ["重置「取景」的设置…", "重置「图板」的设置…"])
        more.performActionForItem(at: 1)
        try await click("重置", in: "重置「图板」的设置？")
        #expect(await eventually { !app.vault.hasSaved("page.board") && app.pluginCenter.row("page.board")?.isBusy == false })

        try app.vault.preferences("page.shoot", version: 1).save(7)
        #expect(rightClick("取景", in: window) == ["重置设置…", "清除数据…"])
        #expect(rightClick("图板", in: window) == ["重置设置…"])
        #expect(rightClick("取景", choose: "重置设置…", in: window) != nil)
        try await click("重置", in: "重置「取景」的设置？")
        #expect(await eventually { !app.vault.hasSaved("page.shoot") })
    }
    @Test func 单组件功能在页头上右键() async throws {
        let app = launch(), window = try present(app, "text"); defer { close(window) }
        #expect(await shows("取字", window))
        #expect(rightClick("OCR", in: window) == ["重置设置…", "清除数据…"])
        #expect(view(MoreButton.Button.self, in: window)?.sections.flatMap { $0 }.map(\.title) == ["重置设置…"])
        _ = app
    }
    @Test func 没有设置可存的组件_不给重置() async throws {
        let app = launch(), window = try present(app, "film"); defer { close(window) }
        #expect(await shows("录影片", window))
        #expect(view(MoreButton.Button.self, in: window) == nil && rightClick("影片", in: window) == nil)
        _ = app
    }
    /// 在这段文字上按右键，返回弹出菜单里的各项；没有菜单为 nil。
    private func rightClick(_ text: String, choose: String? = nil, in window: NSWindow) -> [String]? {
        let node = nodes(window).last { ["AXStaticText", "AXHeading"].contains(read($0, "accessibilityRole", .role) as? String) && names($0).contains(text) }
        guard let frame = (node?.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue else { return nil }
        let watcher = MenuWatcher(choose: choose)
        NotificationCenter.default.addObserver(watcher, selector: #selector(MenuWatcher.began), name: NSMenu.didBeginTrackingNotification, object: nil)
        for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
            NSApp.sendEvent(NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY)), modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        return watcher.titles
    }

    // MARK: 键盘

    @Test func 只用键盘_换行_开关_录入_处理_打开菜单() async throws {
        let app = launch(), window = try present(app, "image"); defer { close(window) }
        try #require(await eventually { window.isKeyWindow && window.firstResponder is NSTableView })
        // 真实按键一次一个；同一轮里连着发，选中还没落下。
        func down() async { press(125, "\u{F701}", in: window); try? await Task.sleep(for: .milliseconds(60)) }
        func tab(until condition: () -> Bool) async -> Bool {
            for _ in 0..<8 { press(48, "\t", in: window); try? await Task.sleep(for: .milliseconds(60)); if condition() { return true } }
            return false
        }
        // 页头的两样不靠系统的「键盘导航」也到得了。
        #expect(await tab { window.firstResponder is MoreButton.Button })
        let watcher = MenuWatcher(choose: nil)
        NotificationCenter.default.addObserver(watcher, selector: #selector(MenuWatcher.began), name: NSMenu.didBeginTrackingNotification, object: nil)
        press(49, " ", in: window); #expect(watcher.titles == ["重置「取景」的设置…", "重置「图板」的设置…"])
        #expect(await tab { window.firstResponder is HeaderSwitch.Switch })
        press(49, " ", in: window); #expect(await eventually { self.enabled(app) == ["page.reader"] })
        press(49, " ", in: window); #expect(await eventually { self.enabled(app).count == 3 })
        press(48, "\t", in: window); try await Task.sleep(for: .milliseconds(100))

        await down(); press(49, " ", in: window)                            // 第一行：取景
        #expect(await eventually { !self.enabled(app).contains("page.shoot") })
        press(49, " ", in: window); #expect(await eventually { self.enabled(app).contains("page.shoot") })
        press(36, "\r", .control, in: window); #expect(watcher.titles == ["重置设置…", "清除数据…"])
        await down(); press(36, "\r", in: window)                           // 拍一张
        #expect(await eventually { app.shortcuts.recording == "page.take" })
        app.shortcuts.recorder.press(KeyCombo(5, [.control, .option, .command])); app.shortcuts.recorder.release()
        #expect(app.hotkeys.bindings["page.take"] != nil)
        press(51, "\u{7F}", in: window); #expect(await eventually { app.hotkeys.bindings["page.take"] == nil })
        app.shortcuts.begin("page.take")
        app.shortcuts.recorder.press(KeyCombo(0)); app.shortcuts.recorder.release()   // 少了修饰键，红框
        #expect(app.shortcuts.recorder.failure != nil)
        app.shortcuts.recorder.end()
        await down(); #expect(await eventually { app.shortcuts.recorder.failure == nil })   // 换行就收起
        app.pluginCenter.record("page.pin", .failed(.file, "自动测试写不进去"))
        #expect(await shows("自动测试写不进去", window))
        await down(); press(36, "\r", in: window); #expect(await eventually { app.pluginCenter.failureReason(of: "page.board") == nil })
    }

    /// 失败小行自己停得住：单组件功能没有组件行可停；多组件时组件行的回车可能先归「去允许」。
    @Test(arguments: [("text", "page.read"), ("image", "page.take")] as [(String, ActionID)]) func 只用键盘收起最近一次没完成(page: String, action: ActionID) async throws {
        permissions.asked = [.screenCapture]
        let app = launch(), window = try present(app, page); defer { close(window) }
        try #require(await eventually { window.isKeyWindow && window.firstResponder is NSTableView })
        let component = try #require(app.pluginCenter.catalog.owner(of: action))
        app.pluginCenter.record(action, .failed(.file, "自动测试写不进去"))
        #expect(await shows("自动测试写不进去", window))
        #expect(window.makeFirstResponder(view(HeaderSwitch.Switch.self, in: window)))
        press(48, "\t", in: window); try await Task.sleep(for: .milliseconds(100))
        for _ in 0..<(page == "image" ? 2 : 1) { press(125, "\u{F701}", in: window); try await Task.sleep(for: .milliseconds(60)) }
        press(36, "\r", in: window)
        #expect(await eventually { app.pluginCenter.failureReason(of: component) == nil })
        #expect(permissions.opened.isEmpty && app.shortcuts.recording == nil)
        try await Task.sleep(for: .milliseconds(60))
        press(36, "\r", in: window); #expect(await eventually { app.shortcuts.recording == action })   // 收起后停在补上来的那一行
        app.shortcuts.recorder.cancel()
    }

    /// 停用的控件会被 AppKit 收走焦点。关得慢时开关要停用一阵，焦点得一直在它上面。
    @Test func 用键盘关总开关_停得慢也不丢焦点() async throws {
        let app = launch(), window = try present(app, "image"); defer { close(window) }
        try #require(await eventually { window.isKeyWindow && window.firstResponder is NSTableView })
        try await run(app, "page.pin")
        let (stream, open) = AsyncStream<Void>.makeStream()
        board.gate = Task { for await _ in stream { break } }
        let button = try #require(view(HeaderSwitch.Switch.self, in: window))
        #expect(window.makeFirstResponder(button))
        press(49, " ", in: window)
        #expect(await eventually { !button.isEnabled }); #expect(window.firstResponder === button)
        press(49, " ", in: window); #expect(app.pluginCenter.row("page.board")?.state == .stopping)   // 停着时按了不算
        open.yield()
        #expect(await eventually { button.isEnabled }); #expect(window.firstResponder === button)
        press(49, " ", in: window); #expect(await eventually { self.enabled(app).count == 3 })
    }

    @Test func 总页只用键盘也能关掉一个功能() async throws {
        let app = launch(recovering: true), window = try present(app, "features"); defer { close(window) }
        try #require(await eventually { window.isKeyWindow && window.firstResponder is NSTableView })
        for _ in 0..<8 where !enabled(app).isDisjoint(with: ["page.reader"]) {
            press(48, "\t", in: window); try await Task.sleep(for: .milliseconds(60))
            guard !(window.firstResponder is NSTableView), !(window.firstResponder is NSButton), !(window.firstResponder is NSTextView) else { continue }
            // 第一行是「正常启动」那条，往下才是各功能。
            for (code, key) in [(125, "\u{F701}"), (125, "\u{F701}"), (125, "\u{F701}"), (49, " ")] as [(UInt16, String)] { press(code, key, in: window); try await Task.sleep(for: .milliseconds(60)) }
        }
        #expect(enabled(app) == ["page.shoot", "page.board"])
    }

    @Test func 总页只用键盘也能正常启动和重置() async throws {
        defaults.set(Data("坏的".utf8), forKey: "preferences.host.switches")
        let app = launch(recovering: true), window = try present(app, "features"); defer { close(window) }
        try #require(await eventually { window.isKeyWindow && window.firstResponder is NSTableView })
        press(36, "\r", in: window); #expect(restarts == 0)                   // 停在侧栏上按回车，不能误触重启
        for _ in 0..<8 {
            press(48, "\t", in: window); try await Task.sleep(for: .milliseconds(60))
            if !(window.firstResponder is NSTableView), !(window.firstResponder is NSButton), !(window.firstResponder is NSTextView) { break }
        }
        press(125, "\u{F701}", in: window); try await Task.sleep(for: .milliseconds(60))
        press(36, "\r", in: window); #expect(await eventually { self.restarts == 1 })
        press(125, "\u{F701}", in: window); try await Task.sleep(for: .milliseconds(60))
        press(36, "\r", in: window)
        try await click("重置", in: try #require(app.pluginCenter.hostItems.first).title)
        #expect(await eventually { app.pluginCenter.damagedHostItems.isEmpty }); #expect(restarts == 1)
    }

    // MARK: 总页

    @Test func 平时不列总页_恢复模式_冲突_开关损坏时各自出现() async throws {
        func isListed(_ app: Composition) -> Bool? { app.pluginCenter.entries(shortcuts: app.shortcuts) {}.first { $0.id == "features" }?.isListed }
        #expect(isListed(launch()) == false)
        #expect(isListed(launch(recovering: true)) == true)
        #expect(isListed(launch(extra: [PluginManifest(id: "text", title: "另一个 OCR", symbol: "text.viewfinder", components: [])])) == true)
        defaults.set(Data("坏的".utf8), forKey: "preferences.host.hotkeys"); #expect(isListed(launch()) == false)
        defaults.set(Data("坏的".utf8), forKey: "preferences.host.switches"); #expect(isListed(launch()) == true)
    }

    @Test func 恢复模式_能关掉功能_点正常启动_不建实例() async throws {
        defaults.set(Data("坏的".utf8), forKey: "preferences-backup.page.board")   // 恢复模式不建实例，只认得已经另存过的
        let app = launch(recovering: true), window = try present(app, "features"); defer { close(window) }
        #expect(await shows("恢复模式，功能都没有运行", window))
        #expect(["开启图像", "开启 OCR", "开启录制"].allSatisfy { control($0, .checkBox, in: window).count == 1 })
        #expect(texts(window).contains("设置读不出来"))
        try await pressControl("开启 OCR", .checkBox, in: window)
        #expect(await eventually { !self.enabled(app).contains("page.reader") && self.isOn(self.control("开启 OCR", .checkBox, in: window).first) == false })
        try await pressControl("重置「图板」的设置…", in: window)
        try await click("重置", in: "重置「图板」的设置？"); #expect(await hides("设置读不出来", window))
        try await pressControl("正常启动", in: window); #expect(restarts == 1)
        #expect(shoot.created == 0 && board.created == 0 && reader.created == 0 && permissions.requests == 0)
    }

    @Test func 冲突项写原因和来源() async throws {
        let extra = [PluginManifest(id: "other", title: "另一套", symbol: "star", order: 9, components: [
            ComponentManifest(id: "other.part", title: "别的", enabledByDefault: true, actions: [ActionDescriptor(id: "page.pin", title: "重名"), ActionDescriptor(id: "other.go", title: "照常")]),
        ]), PluginManifest(id: "old", title: "旧版本", symbol: "star", contract: 0, components: [])]
        let app = launch(extra: extra), window = try present(app, "features"); defer { close(window) }
        #expect(await shows("冲突", window))
        let shown = texts(window).joined(separator: "\n")
        for text in ["动作重复登记，已关闭", "image/page.board、other/other.part", "版本不兼容，已关闭", "旧版本"] { #expect(shown.contains(text), "\(text)：\(shown)") }
        #expect(app.center.catalog.action("other.go") != nil && app.shortcuts.row("page.pin") == nil)
        #expect(!texts(window).contains("恢复模式，功能都没有运行"))
    }

    @Test func 开关设置损坏_提示能重置() async throws {
        defaults.set(Data("坏的".utf8), forKey: "preferences.host.switches")
        let app = launch(), window = try present(app, "features"); defer { close(window) }
        let title = try #require(app.pluginCenter.hostItems.first).title
        #expect(await shows("\(title)读不出来", window))
        try await pressControl("重置\(title)…", in: window)
        try await click("重置", in: title)
        #expect(await hides("\(title)读不出来", window)); #expect(app.pluginCenter.damagedHostItems.isEmpty && enabled(app).contains("page.shoot"))
    }

    // MARK: 查找

    @Test func 查找命中的块在页面上都有() async throws {
        let app = launch(), window = try present(app, "text"); defer { close(window) }
        window.appearance = NSAppearance(named: .aqua)
        let model = try #require(settings).model
        for (query, expected) in [("涂抹", ["图像", "取景"]), ("快照", ["图像", "取景", "拍一张"]), ("贴上", ["图像", "贴上去"])] {   // 画具没有自己的行，算在组件上
            model.query = query; #expect(model.rows.map(\.title) == expected, "\(query)")
        }
        /// 描边用的是强调色；看这一块最上面一条线上有没有它。
        func isMarked(_ text: String, above: CGFloat) -> Bool {
            let node = nodes(window).last { ["AXStaticText", "AXHeading"].contains(read($0, "accessibilityRole", .role) as? String) && names($0).contains(text) }
            guard let frame = (node?.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue, let view = window.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
            view.cacheDisplay(in: view.bounds, to: image)
            let point = window.convertPoint(fromScreen: CGPoint(x: frame.maxX + 40, y: frame.midY)), scale = CGFloat(image.pixelsWide) / view.bounds.width
            return stride(from: above - 3, through: above + 1, by: 0.5).contains { offset in
                guard let color = image.colorAt(x: Int(point.x * scale), y: Int((view.bounds.height - point.y - offset) * scale))?.usingColorSpace(.sRGB) else { return false }
                return max(color.redComponent, color.greenComponent, color.blueComponent) - min(color.redComponent, color.greenComponent, color.blueComponent) > 0.2
            }
        }
        model.query = "贴上"; model.select(model.rows[1].id)
        #expect(await eventually { isMarked("贴上去", above: 17) }); #expect(!isMarked("取景", above: 22))
        model.query = "涂抹"; model.select(model.rows[1].id)
        #expect(await eventually { isMarked("取景", above: 22) }); #expect(!isMarked("贴上去", above: 17))
    }
}
extension NSAccessibility.Attribute { fileprivate static let enhanced = Self(rawValue: "AXEnhancedUserInterface") }
/// 记下打开的菜单、选一项（或不选）并马上收起：它开着时测试停在那里不走。
@MainActor private final class MenuWatcher: NSObject {
    private let choice: String?
    private(set) var titles: [String]?
    init(choose: String?) { choice = choose }
    @objc func began(_ note: Notification) {
        guard let menu = note.object as? NSMenu else { return }
        titles = menu.items.map(\.title)
        menu.perform(#selector(NSMenu.cancelTracking), with: nil, afterDelay: 0, inModes: [.eventTracking])
        if let choice, let index = menu.items.firstIndex(where: { $0.title == choice }) { menu.performActionForItem(at: index) }
    }
}
