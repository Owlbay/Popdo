import AppKit
import AppWords
import CapabilityAccess
import Contracts
import Foundation
import Hotkeys
import Look
import PluginRuntime
@testable import Popdo
import SwiftUI
import Testing

/// 测试组件共用的记录，按组件编号取。
@MainActor private final class Part {
    static var parts: [ComponentID: Part] = [:]
    static func of(_ id: ComponentID) -> Part { parts[id] ?? { let part = Part(); parts[id] = part; return part }() }
    static var created: Int { parts.values.reduce(0) { $0 + $1.created } }
    var created = 0, resumed = 0, keepsHold = false, sources: [EntryID] = [], error: ActionError?, activities: [Activity] = []
    private var hold: Hold?
    func perform(_ call: Invocation, _ context: ComponentContext) throws(ActionError) -> Content {
        sources.append(call.source)
        if let error { throw error }
        if hold == nil { hold = context.owner.ledger.hold(label: "麦克风", for: context.owner) }
        if call.source == .resume { resumed += 1 }
        return .empty
    }
    func stop() { if !keepsHold { hold?.release(); hold = nil } }
}
@MainActor private protocol Fake: Component { var context: ComponentContext { get } }
extension Fake {
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try Part.of(Self.manifest.id).perform(call, context) }
    func shutdown() async throws(ActionError) { Part.of(Self.manifest.id).stop() }
    var activities: [Activity] { Part.of(Self.manifest.id).activities }
}
/// 公共部分：有动作、有设置、有数据，也会恢复。
@MainActor private final class Common: Fake {
    nonisolated static let manifest = ComponentManifest(id: "mix.common", title: "面板", enabledByDefault: false, actions: [
        ActionDescriptor(id: "mix.show", title: "打开面板", aliases: ["老面板"], permissions: [.screenCapture]), ActionDescriptor(id: "mix.watch", title: "守着", entries: [.resume]),
    ], optional: [Capability.preferences.id], permissions: [.screenCapture: "看屏幕上的字"], isShared: true, resume: "mix.watch", data: [DataDeclaration(kind: .content, title: "译文")])
    let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context; Part.of("mix.common").created += 1 }
}
@MainActor private final class Voice: Fake {
    nonisolated static let manifest = ComponentManifest(id: "mix.voice", title: "收音", enabledByDefault: false, actions: [
        ActionDescriptor(id: "mix.talk", title: "说话", triggers: [.press, .hold], suggestedKey: KeyCombo(46, [.control, .command]), prefersHold: true),
        ActionDescriptor(id: "mix.tap", title: "点一下", entries: [.search, .hotkey, .settings]), ActionDescriptor(id: "mix.listen", title: "听着", entries: [.resume]),
    ], optional: ["test.tool", Capability.preferences.id], permissions: [.microphone: "收你说的话", .accessibility: "把字插进别的应用"], resume: "mix.listen",
    data: [DataDeclaration(kind: .content, title: "录音"), DataDeclaration(kind: .cache, title: "分块"), DataDeclaration(kind: .recovery, title: "没录完的")],
    optionalPermissions: [.accessibility])
    let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context; Part.of("mix.voice").created += 1 }
}
@MainActor private final class Paste: Fake {
    nonisolated static let manifest = ComponentManifest(id: "mix.paste", title: "插入", enabledByDefault: false, actions: [ActionDescriptor(id: "mix.insert", title: "插进去")])
    let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context; Part.of("mix.paste").created += 1 }
}
/// 单组件功能。
@MainActor private final class Solo: Fake {
    nonisolated static let manifest = ComponentManifest(id: "solo.one", title: "独个", enabledByDefault: false, actions: [ActionDescriptor(id: "solo.go", title: "走", entries: [.search, .hotkey, .settings], suggestedKey: KeyCombo(38, [.control, .option, .command]))],
                                                         data: [DataDeclaration(kind: .content, title: "记录", clear: "solo.go")])
    let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context; Part.of("solo.one").created += 1 }
}

/// 单组件功能的公共部分：只会缺权限，没有东西可摆。
@MainActor private final class SoloCommon: Fake {
    nonisolated static let manifest = ComponentManifest(id: "solo.common", title: "底子", enabledByDefault: false, actions: [], permissions: [.screenCapture: "看屏幕"], isShared: true)
    let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context }
}

/// 组件清单里声明过的一样共享能力，凭租约发放。
@MainActor private final class Tool {
    let owner: Owner
    init(_ owner: Owner) { self.owner = owner }
    func use() throws(ActionError) { try owner.checkActive() }
}
extension Capability where Service == Tool { fileprivate static var tool: Self { Self("test.tool") } }

@MainActor private final class Permissions: PermissionAccess {
    var granted: Set<Permission> = [], asked: Set<Permission> = []
    private(set) var requests: [String] = [], opened: [Permission] = []
    func isGranted(_ permission: Permission) -> Bool { granted.contains(permission) }
    func wasAsked(_ permission: Permission) -> Bool { asked.contains(permission) }
    func request(_ permission: Permission, reason: String) async -> Bool { requests.append(reason); asked.insert(permission); return false }
    func openSettings(_ permission: Permission) { opened.append(permission) }
}
/// 内存里的系统注册表，不向系统占任何键。
@MainActor private final class Keys: HotkeyRegistrar {
    let reserved: Set<KeyCombo> = []
    private(set) var combos: Set<KeyCombo> = []
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) { combos.insert(combo) }
    func unregister(_ combo: KeyCombo) { combos.remove(combo) }
}

/// 一块假设置区的模型：像真的那样跟着上下文变化，记下收到的参数。
@MainActor private final class Block {
    let name: String, context: SettingsContext, note: Notes
    var arguments: [String] = [], watching: [Contracts.Subscription] = []
    init(_ name: String, _ context: SettingsContext, _ note: Notes) {
        self.name = name; self.context = context; self.note = note
        note.alive += 1
        watching = [context.changes.observe { [weak self] in
            note.changes += 1
            if let argument = self?.context.takeArgument() { self?.arguments.append(argument) }
        }, context.permissions.changes.observe {}, context.shortcuts.changes.observe {}]
    }
    isolated deinit { note.alive -= 1 }
}
@MainActor private final class Notes {
    var blocks: [Block] = [], frames: [String: CGRect] = [:], anchors: [String: String] = [:], marks: [String: AnyHashable] = [:], alive = 0, changes = 0
    /// 造过几次视图。
    var made = 0
    var controls: AnyView?
}
private struct BlockView: View {
    let block: Block, note: Notes, height: CGFloat
    @Environment(\.revealAnchor) private var anchor
    @Environment(\.searchMark) private var mark
    init(_ name: String, _ context: SettingsContext, _ note: Notes, height: CGFloat = 30) {
        block = Block(name, context, note); self.note = note; self.height = height
        note.blocks.append(block); note.made += 1
    }
    var body: some View {
        let _ = note.anchors[block.name] = anchor, _ = note.marks[block.name] = mark
        Color.clear.frame(width: block.name == "行尾" ? 40 : nil, height: height)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { note.frames[block.name] = $0 }
            .id(block.name)
    }
}

/// 不显示任何窗口：视图放在 `NSHostingView` 里只排版，提示窗换成记账的替身。
@MainActor @Suite(.serialized) final class 设置区 {
    private let folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk(), permissions = Permissions(), keys = Keys(), notes = Notes()
    /// 弹过的提示：标题与正文。`answer` 是用户按的那个。
    private var asked: [(title: String, text: String)] = [], answer = NSApplication.ModalResponse.alertFirstButtonReturn
    private var confirmed: [ComponentID] = [], refused: Set<ComponentID> = [], maintain: Maintenance.Work = { _ in }, maintainCommon: Maintenance.Work = { _ in }
    /// 开启前确认问到的那一刻。
    private var onConfirm: () -> Void = {}
    init() { Part.parts = [:]; desk.windows = { [] }; desk.isActive = false }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch(sections: [SettingsSection]? = nil, solo: [any Component.Type] = [Solo.self]) throws -> Composition {
        let notes = notes
        func section(_ id: ComponentID, _ slot: SettingsSection.Slot, _ name: String, _ height: CGFloat = 30) -> SettingsSection {
            SettingsSection(component: id, slot: slot) { AnyView(BlockView(name, $0, notes, height: height)) }
        }
        let all: [any Component.Type] = [Common.self, Voice.self, Paste.self]
        var before: [ComponentID: @MainActor (SettingsContext) async -> Bool] = [:]
        for id in ["mix.voice", "mix.paste", "solo.one"] as [ComponentID] {
            before[id] = { [unowned self] context in
                #expect(context.component == id && context.liveInstance() == nil)
                confirmed.append(id); onConfirm()
                return !refused.contains(id)
            }
        }
        let registrations = [Registration.hostDialogs, .hostPermissions, .hostShortcuts, .hostData, .hostSettings,
                             Registration(plugin: "mix", components: all, services: { $0.capabilities.register(.tool) { Tool($0) } }, settings: sections ?? [
                                section("mix.voice", .page(order: 2), "页二", 900), section("mix.voice", .below, "下方"), section("mix.voice", .trailing, "行尾"),
                                section("mix.paste", .page(order: 1), "页一"), section("mix.common", .below, "公共"),
                             ], beforeEnable: before, maintenance: ["mix.voice": { [unowned self] in await maintain($0) }, "mix.common": { [unowned self] in await maintainCommon($0) }]),
                             Registration(plugin: "solo", components: solo, settings: sections == nil ? [section("solo.one", .below, "独个下方", 0)] : [])]
        let headers = [PluginManifest(id: "mix", title: "混合", symbol: "mic", order: 1, components: []), PluginManifest(id: "solo", title: "独个", symbol: "star", order: 2, components: [])]
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"),
                              permissions: permissions, focus: desk.focus, registrar: keys, registrations: registrations, plugins: Composition.plugins(from: headers, registrations))
        app.center.onFailure = { Issue.record("不该弹窗：\($0) \($1)") }
        return app
    }
    /// 与正式的接法一样，只把提示窗换成记账的：正式的会真的弹出来。
    private func center(_ app: Composition) -> PluginCenterModel {
        let model = PluginCenterModel(runtime: app.runtime, center: app.center, ledger: app.ledger, vault: app.vault, data: app.data, permissions: permissions,
                                      hotkeys: app.hotkeys, hostItems: [], ask: { [unowned self] alert in asked.append((alert.messageText, alert.informativeText)); return answer })
        model.wiring = app.pluginCenter.wiring
        model.start()
        return model
    }
    private struct Pages: View {
        let model: PluginCenterModel, shortcuts: ShortcutModel, page: String
        var body: some View {
            Group {
                switch page {
                case "mix", "solo": FeaturePage(model: model, shortcuts: shortcuts, id: PluginID(rawValue: page))
                case "features": FeaturesPage(model: model) {}
                default: Text(page)
                }
            }.id(page).frame(width: 636, height: 560).shortcutControls(shortcuts)
        }
    }
    private func host(_ app: Composition, _ model: PluginCenterModel, _ page: String) async -> NSHostingView<Pages> {
        app.shortcuts.start()
        let view = NSHostingView(rootView: Pages(model: model, shortcuts: app.shortcuts, page: page))
        view.frame = CGRect(x: 0, y: 0, width: 636, height: 560); view.layoutSubtreeIfNeeded()
        return view
    }
    private func show(_ page: String, in view: NSHostingView<Pages>) { view.rootView = Pages(model: view.rootView.model, shortcuts: view.rootView.shortcuts, page: page); view.layoutSubtreeIfNeeded() }
    private func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] { (view as? View).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) } }
    private func run(_ app: Composition, _ action: ActionID) async throws { _ = try await app.center.start(Invocation(action: action, source: .search)).value.get() }
    private func on(_ app: Composition) -> Set<ComponentID> { app.runtime.switches.enabled }

    // MARK: 位置与生命周期

    @Test func 三种位置各在其处_关着也在_不创建实例() async throws {
        let app = try launch(), model = center(app), view = await host(app, model, "mix")
        #expect(await eventually { self.notes.frames.count == 5 }, "\(notes.frames.keys)")
        let f = notes.frames
        #expect(on(app).isEmpty && notes.blocks.allSatisfy { !$0.context.isEnabled })
        // 公共部分的卡在前，再是组件卡，页尾各块照次序，不照登记先后。
        let order = ["公共", "行尾", "下方", "页一", "页二"].map { f[$0]!.minY }
        #expect(order == order.sorted(), "\(f)")
        #expect(f["行尾"]!.maxX > 500 && f["行尾"]!.width == 40)       // 行尾，在开关左边
        #expect(f["下方"]!.minX == 24 && f["下方"]!.width == 588 && f["页一"]!.width == 588)
        #expect(notes.made == 5 && Part.created == 0)
        // 刷新不重造视图，否则每次状态变化都把设置区的初始状态白造一遍。
        await model.open(["mix.voice"]); view.layoutSubtreeIfNeeded()
        #expect(on(app) == ["mix.voice"] && notes.made == 5 && notes.blocks.contains { $0.context.isEnabled })
    }

    @Test func 换页与关页_上下文关掉_不留订阅与占用() async throws {
        let app = try launch(), model = center(app), view = await host(app, model, "mix")
        #expect(await eventually { self.notes.frames.count == 5 })
        let voice = try #require(notes.blocks.first { $0.name == "下方" }).context, tool = try voice.service(.tool)
        try tool.use()
        let hold = app.ledger.hold(label: "设备列表", for: tool.owner); _ = hold
        #expect(tool.owner.component == .host && tool.owner.isActive)
        let pause = voice.shortcuts.pauseGlobalKeys()
        notes.blocks = []
        show("别的页", in: view)
        #expect(await eventually { !tool.owner.isActive && self.notes.alive == 0 }, "还活着 \(notes.alive)")
        #expect(throws: ActionError.disabled(.host)) { try tool.use() }
        hold.release()
        #expect(app.ledger.entries().isEmpty)
        let before = notes.changes
        app.runtime.changes.send(); #expect(notes.changes == before)
        voice.shortcuts.isOwnPaused = true; #expect(!app.hotkeys.isPaused("mix.voice"))   // 关掉以后再改不动
        withExtendedLifetime(pause) {}
        show("mix", in: view); #expect(await eventually { self.notes.alive == 5 } && notes.made == 10)   // 再来一次是新的一段
        #expect(Part.created == 0)
    }

    @Test func 整个设置窗的内容_打开_切换_关闭都不创建实例_关上就关掉上下文() async throws {
        let app = try launch(), settings = app.makeSettings(autosaveName: "").model
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        let view = NSHostingView(rootView: PopdoSettingsView(model: settings) { _ in }.shortcutControls(app.shortcuts))
        let window = UnseenWindow(view, size: CGSize(width: 820, height: 560)); defer { window.contentView = nil }
        for round in 1...3 {
            for page in ["mix", "solo", "hotkeys"] {
                settings.open(page)
                #expect(await eventually { view.layoutSubtreeIfNeeded(); return self.notes.alive == (page == "mix" ? 5 : page == "solo" ? 1 : 0) }, "第 \(round) 次 \(page)：\(notes.alive)")
                notes.blocks = []
            }
            settings.open("mix"); #expect(await eventually { view.layoutSubtreeIfNeeded(); return self.notes.alive == 5 })
            let tool = try #require(notes.blocks.first { $0.name == "下方" }).context.service(.tool)
            notes.blocks = []
            settings.close()
            #expect(await eventually { view.layoutSubtreeIfNeeded(); return self.notes.alive == 0 && !tool.owner.isActive })
        }
        #expect(notes.made == 33 && Part.created == 0 && app.ledger.entries().isEmpty)
    }

    @Test func 停在同一页再来一次_送新参数与锚点_不重建视图() async throws {
        let app = try launch(), model = center(app)
        model.landing = SettingsLanding(page: "mix", anchor: "页一", argument: "先来的")
        let view = await host(app, model, "mix"), window = UnseenWindow(view, size: view.frame.size); defer { window.contentView = nil }
        #expect(await eventually { self.notes.frames.count == 5 })
        let page = try #require(notes.blocks.first { $0.name == "页一" })
        #expect(await eventually { page.arguments == ["先来的"] && self.notes.anchors["页一"] == "页一" } && model.landing == nil)
        let made = notes.made
        model.landing = SettingsLanding(page: "mix", anchor: "页二", argument: "后来的")
        #expect(await eventually { page.arguments == ["先来的", "后来的"] && self.notes.anchors["页一"] == "页二" })
        #expect(notes.made == made && page.context.takeArgument() == nil)
        // 页二高过一屏，要滚过去才看得到。
        let scroll = try #require(views(NSScrollView.self, in: view).first)
        #expect(await eventually { scroll.contentView.bounds.minY > 100 }, "\(scroll.contentView.bounds)")
        model.landing = SettingsLanding(page: "solo", argument: "别页的"); try await Task.sleep(for: .milliseconds(30))
        #expect(model.landing != nil && page.arguments.count == 2)     // 不是这一页的不取
    }

    /// 建窗时会先画一遍。页面若在那时就出现，还没有大小，滚不过去，之后也不会再滚。
    @Test func 设置窗第一次打开就去某一块_滚得过去_焦点在列表() async throws {
        let app = try launch(), settings = app.makeSettings(autosaveName: "")
        for time in ["第一次", "关掉再开"] {
            app.pluginCenter.landing = SettingsLanding(page: "mix", anchor: "页二")
            let window = settings.prepare("mix"), content = try #require(window.contentView); settings.model.focusList()
            func top() -> CGFloat? { views(NSScrollView.self, in: content).first { !($0.documentView is NSTableView) }?.contentView.bounds.minY }
            #expect(await eventually { (top() ?? 0) > 100 }, "\(time) \(String(describing: top()))")      // 页二高过一屏，要滚过去才看得到
            #expect(await eventually { window.firstResponder is NSTableView && window.title == "混合" }, "\(time) \(String(describing: window.firstResponder)) \(window.title)")
            #expect(app.pluginCenter.landing == nil && !window.isVisible)
            settings.windowWillClose(Notification(name: NSWindow.willCloseNotification)); #expect(!settings.model.isPresented)   // 没显示过的窗口，叫它关也不会来通知
            try #require(await eventually { self.notes.blocks = []; return self.notes.alive == 0 && top() == nil }, "\(time)")   // 旧页拆掉了，下一次读到的才是新的
        }
        settings.window?.contentView = nil
    }

    @Test func 定位之后再查找_标的是新命中的() async throws {
        let app = try launch(), settings = app.makeSettings(autosaveName: "").model
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        let window = UnseenWindow(NSHostingView(rootView: PopdoSettingsView(model: settings) { _ in }.shortcutControls(app.shortcuts)), size: CGSize(width: 820, height: 560)); defer { window.contentView = nil }
        app.pluginCenter.landing = SettingsLanding(page: "mix", component: "mix.voice", anchor: "页一"); settings.open("mix")
        #expect(await eventually { self.notes.marks["页一"] == AnyHashable(ComponentID("mix.voice")) && self.notes.anchors["页一"] == "页一" })
        settings.query = "插进去"
        settings.select(try #require(settings.rows.first { $0.title == "插进去" }).id)
        #expect(await eventually { self.notes.marks["页一"] == AnyHashable(ActionID("mix.insert")) && self.notes.anchors["页一"] == nil }, "\(notes.marks) \(notes.anchors)")
        // 再定位回来，标的又是定位的。
        app.pluginCenter.landing = SettingsLanding(page: "mix", component: "mix.voice"); settings.open("mix")
        #expect(await eventually { self.notes.marks["页一"] == AnyHashable(ComponentID("mix.voice")) })
        settings.close()
    }

    @Test func 在设置区里录键_页面不滚走() async throws {
        let app = try launch(sections: [SettingsSection(component: "mix.voice", slot: .page(order: 0)) { _ in AnyView(VStack { Color.clear.frame(height: 1200); ShortcutCap(action: "mix.talk") }) }])
        let model = center(app), view = await host(app, model, "mix"), window = UnseenWindow(view, size: view.frame.size)
        window.hasKeyboard = true; defer { window.contentView = nil }           // 有键盘就不会去抢前台
        let scroll = try #require(views(NSScrollView.self, in: view).first), clip = scroll.contentView
        #expect(await eventually { view.layoutSubtreeIfNeeded(); return (scroll.documentView?.frame.height ?? 0) > 1200 })
        let bottom = scroll.documentView!.frame.height - clip.bounds.height
        clip.scroll(to: CGPoint(x: 0, y: bottom)); scroll.reflectScrolledClipView(clip)
        try await Task.sleep(for: .milliseconds(50)); #expect(abs(clip.bounds.minY - bottom) < 1)
        app.shortcuts.begin("mix.talk")
        for _ in 0..<20 { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(10)) }
        #expect(abs(clip.bounds.minY - bottom) < 1 && app.shortcuts.recording == "mix.talk", "\(clip.bounds)")
        // 定位到别的行照样滚过去，录入也随之取消。
        model.landing = SettingsLanding(page: "mix", component: "mix.voice")
        #expect(await eventually { view.layoutSubtreeIfNeeded(); return clip.bounds.minY < 200 } && app.shortcuts.recording == nil, "\(clip.bounds)")
    }

    @Test func 单组件页_什么都没显示的设置区不多出一条线() async throws {
        let app = try launch(), model = center(app), view = await host(app, model, "solo")
        #expect(await eventually { self.notes.frames["独个下方"]?.height == 0 })
        let empty = try #require(bitmap(view))
        let plain = try launch(sections: []), bare = await host(plain, center(plain), "solo")
        try await Task.sleep(for: .milliseconds(50))
        #expect(try #require(bitmap(bare)) == empty)
    }
    private func bitmap(_ view: NSView) -> Data? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: 自己摆键帽、放在动作行之后

    private func block(_ id: ComponentID, _ slot: SettingsSection.Slot, _ name: String, _ height: CGFloat = 30, actions: [ActionID] = []) -> SettingsSection {
        SettingsSection(component: id, slot: slot, actions: actions) { [notes] in AnyView(BlockView(name, $0, notes, height: height)) }
    }
    /// 「下方」与「之后」两块之间排着几行动作：每行 34，每组末尾留 6 点。
    private var rowsBetween: CGFloat { (notes.frames["之后"]!.minY - notes.frames["下方"]!.maxY - (notes.frames["之后"]!.minY - notes.frames["下方"]!.maxY > 6 ? 12 : 6)) / 34 }

    @Test func 动作行之后也能放设置区_每组末尾留6点_没内容的不留() async throws {
        var sections = [block("mix.voice", .below, "下方"), block("mix.voice", .afterActions, "之后"), block("mix.paste", .below, "下一个")]
        let app = try launch(sections: sections), view = await host(app, center(app), "mix")
        #expect(await eventually { self.notes.frames.count == 3 } && rowsBetween == 2, "\(notes.frames)")
        let next = notes.frames["下一个"]!.minY - notes.frames["之后"]!.maxY
        #expect(notes.frames["之后"]!.width == 588)
        // 两块都不显示时，动作行还是紧跟组件行，末尾一样是 6 点。
        notes.frames = [:]; sections[0] = block("mix.voice", .below, "下方", 0); sections[1] = block("mix.voice", .afterActions, "之后", 0)
        let bare = try launch(sections: sections), other = await host(bare, center(bare), "mix")
        #expect(await eventually { self.notes.frames.count == 3 })
        #expect(notes.frames["之后"]!.minY - notes.frames["下方"]!.minY == 34 * 2 + 6 && notes.frames["下一个"]!.minY - notes.frames["之后"]!.minY == next - 6)
        withExtendedLifetime((view, other)) {}
    }

    /// 画板 MicSettings：一张卡两行，中间一条线。
    @Test func 单组件页_动作行之后的设置区与动作同一张卡_没内容时不多一条线() async throws {
        let app = try launch(sections: [block("solo.one", .afterActions, "之后", 44), block("solo.one", .page(order: 0), "页")]), view = await host(app, center(app), "solo")
        #expect(await eventually { self.notes.frames.count == 2 })
        let after = notes.frames["之后"]!, top: CGFloat = notes.frames["页"]!.minY
        #expect(after.width == 588 && top - after.maxY == cardGroupSpacing, "\(notes.frames)")
        notes.frames = [:]
        let empty = try launch(sections: [block("solo.one", .below, "上", 0), block("solo.one", .afterActions, "之后", 0)]), blank = await host(empty, center(empty), "solo")
        #expect(await eventually { self.notes.frames.count == 2 })
        let plain = try launch(sections: []), bare = await host(plain, center(plain), "solo")
        try await Task.sleep(for: .milliseconds(50))
        #expect(try #require(bitmap(blank)) == bitmap(bare))
        withExtendedLifetime(view) {}
    }

    @Test func 自己摆键帽的动作不再成行_设置区没出来时照旧() async throws {
        let sections = [block("mix.voice", .below, "下方"), block("mix.voice", .afterActions, "之后"), block("mix.voice", .page(order: 0), "键帽", actions: ["mix.talk"])]
        let app = try launch(sections: sections), view = await host(app, center(app), "mix")
        #expect(await eventually { self.notes.frames.count == 3 } && rowsBetween == 1, "\(notes.frames)")
        // 造不出上下文的那块不显示，它摆的动作回到自己的行上；从别处定位来也停在那一行。
        notes.frames = [:]; notes.anchors = [:]
        let broken = try launch(sections: sections), model = center(broken), context = model.wiring.context
        var made = 0
        model.wiring.context = { made += 1; return made == 3 ? nil : context($0) }
        model.landing = SettingsLanding(page: "mix", anchor: "mix.talk")
        let other = await host(broken, model, "mix")
        #expect(await eventually { self.notes.frames.count == 2 } && rowsBetween == 2, "\(notes.frames)")
        #expect(notes.marks["下方"] == AnyHashable(ActionID("mix.talk")) && notes.anchors["下方"] == nil)
        withExtendedLifetime((view, other)) {}
    }

    /// 画板 WinSetLayout：唯一的组件把键帽全摆在自己的格子里，页面上没有动作行，格子就从最上面开始。
    @Test func 动作全由设置区摆_不留空卡() async throws {
        let app = try launch(sections: [block("solo.one", .page(order: 0), "格子", actions: ["solo.go"])]), view = await host(app, center(app), "solo")
        #expect(await eventually { self.notes.frames.count == 1 })
        let top = notes.frames["格子"]!.minY
        notes.frames = [:]
        let plain = try launch(sections: [block("solo.one", .page(order: 0), "格子")]), bare = await host(plain, center(plain), "solo")
        #expect(await eventually { self.notes.frames.count == 1 })
        #expect(notes.frames["格子"]!.minY == top + 38 + cardGroupSpacing, "\(top) \(notes.frames)")
        // 行尾有设置时只剩组件行，高 44，下面不多一条线；另有一块什么都没显示时也一样。
        for extra in [[], [block("solo.one", .below, "下方", 0), block("solo.one", .afterActions, "之后", 0)]] {
            notes.frames = [:]
            let app = try launch(sections: [block("solo.one", .page(order: 0), "格子", actions: ["solo.go"]), block("solo.one", .trailing, "行尾")] + extra), view = await host(app, center(app), "solo")
            #expect(await eventually { self.notes.frames.count == 2 + extra.count })
            #expect(notes.frames["格子"]!.minY == top + 44 + cardGroupSpacing, "\(top) \(notes.frames)")
            withExtendedLifetime(view) {}
        }
        withExtendedLifetime((view, bare)) {}
    }

    @Test func 动作全由设置区摆_公共部分只缺权限_只多出警告条() async throws {
        let app = try launch(sections: [block("solo.one", .page(order: 0), "格子", actions: ["solo.go"])], solo: [SoloCommon.self, Solo.self]), model = center(app), view = await host(app, model, "solo")
        await model.open(["solo.one"])
        #expect(await eventually { self.notes.frames.count == 1 } && model.plugins.contains { $0.isSingle && $0.shared.count == 1 })
        let top = notes.frames["格子"]!.minY
        permissions.asked = [.screenCapture]; model.permissionsChanged()
        #expect(model.row("solo.common").map(model.deniedPermissions) == [.screenCapture])
        #expect(await eventually { view.layoutSubtreeIfNeeded(); return self.notes.frames["格子"]!.minY == top + 48 + cardGroupSpacing }, "\(top) \(notes.frames)")
        try await app.runtime.disable(["solo.one"])
    }

    @Test func 查找与定位快捷键_都停到摆它的那一块并送动作编号() async throws {
        let app = try launch(sections: [block("mix.voice", .page(order: 0), "垫高", 1500), block("mix.voice", .page(order: 1), "键帽", 300, actions: ["mix.talk"])])
        let settings = app.makeSettings(autosaveName: "").model
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        let view = NSHostingView(rootView: PopdoSettingsView(model: settings) { _ in }.shortcutControls(app.shortcuts))
        let window = UnseenWindow(view, size: CGSize(width: 820, height: 560)); defer { window.contentView = nil }
        /// 那一块整个露在页面里。
        func isShown() -> Bool { view.layoutSubtreeIfNeeded(); return notes.frames["键帽"].map { $0.minY >= 0 && $0.maxY <= window.frame.height } == true }   // 全局坐标从标题栏算起
        settings.open("mix")
        #expect(await eventually { self.notes.frames.count == 2 } && !isShown(), "\(view.bounds) \(notes.frames)")
        // 侧栏里查找
        settings.query = "说话"; settings.select(try #require(settings.rows.first { $0.title == "说话" }).id)
        #expect(await eventually { self.notes.anchors["键帽"] == "mix.talk" && isShown() }, "\(notes.anchors) \(notes.frames)")
        // 查别的、清掉查找词，锚点都跟着撤。
        settings.query = "点一下"; settings.select(try #require(settings.rows.first { $0.title == "点一下" }).id)
        #expect(await eventually { self.notes.anchors["键帽"] == nil && !isShown() }, "\(notes.anchors) \(notes.frames)")
        // 从别处叫 `.reveal(.shortcut)`
        let door = try #require(app.capabilities.service(.reveal, for: app.ledger.host))
        shell.onCall = { settings.open(app.pluginCenter.landing?.page) }
        door.reveal(.shortcut("mix.talk"))
        #expect(shell.calls.last == "settings:mix" && app.shortcuts.revealed == nil)
        #expect(await eventually { self.notes.anchors["键帽"] == "mix.talk" && isShown() }, "\(notes.anchors) \(notes.frames)")
        // 没有设置区摆它的照旧去快捷键页。
        shell.onCall = {}; door.reveal(.shortcut("mix.tap"))
        #expect(shell.calls.last == "settings:hotkeys" && app.shortcuts.revealed == "mix.tap")
        settings.close()
    }

    // MARK: 上下文里的几样

    @Test func 按组件的几样是被设置组件的_不是宿主的() async throws {
        let app = try launch(), voice = try #require(app.settingsContext("mix.voice")), paste = try #require(app.settingsContext("mix.paste"))
        try voice.preferences.save(7)
        #expect(try app.vault.preferences("mix.voice", version: 1).load(Int.self) { _, _ in 0 } == 7 && !app.vault.hasSaved(.host) && !app.vault.hasSaved("mix.paste"))
        #expect(voice.folder(.cache) == nil)
        let cache = try app.data.directory(for: "mix.voice", kind: .cache); #expect(voice.folder(.cache)?.path == cache.path && paste.folder(.cache) == nil)
        #expect(try await voice.permissions.request(.microphone) == false && permissions.requests == ["收你说的话"])
        await #expect(throws: ActionError.notAccepted) { try await paste.permissions.request(.microphone) }
        await #expect(throws: ActionError.notAccepted) { try await voice.permissions.request(.screenCapture) }
        voice.shortcuts.isOwnPaused = true
        #expect(app.hotkeys.isPaused("mix.voice") && !app.hotkeys.isPaused(.host) && !paste.shortcuts.isOwnPaused)
        #expect(throws: ActionError.self) { try paste.service(.tool) }        // 清单里没写
        #expect(throws: ActionError.missing(Capability.preferences.id)) { try voice.service(.preferences) }
        voice.close(); voice.close(); paste.close()
        #expect(app.settingsContext("没有这个") == nil && Part.created == 0 && app.ledger.entries().isEmpty)
    }

    @Test func 从设置发起动作_入口是设置_失败抛回不弹窗() async throws {
        let app = try launch(), voice = try #require(app.settingsContext("mix.voice")); defer { voice.close() }
        await #expect(throws: ActionError.disabled("mix.voice")) { try await voice.perform("mix.tap") }
        try app.runtime.enable(["mix.voice"])
        try await voice.perform("mix.tap")
        Part.of("mix.voice").error = .failed(.file, "写不进去")
        await #expect(throws: ActionError.failed(.file, "写不进去")) { try await voice.perform("mix.tap") }   // `onFailure` 被叫到会记一条失败
        await #expect(throws: ActionError.notAccepted) { try await voice.perform("mix.insert") }
        #expect(Part.of("mix.voice").sources == [.settings, .settings] && voice.liveInstance() != nil)
        try await app.runtime.disable(plugin: "mix")
    }

    // MARK: 唯一的开启入口

    @Test func 五条路都先问开启前确认() async throws {
        let app = try launch(), model = center(app), view = await host(app, model, "solo")
        func reset() async throws { confirmed = []; try await app.runtime.disable(["solo.one", "mix.voice"]); #expect(on(app).isEmpty) }
        // 组件开关
        await model.setComponent("solo.one", on: true); #expect(confirmed == ["solo.one"] && on(app) == ["solo.one"])
        try await reset()
        // 功能页页头的整功能开关，点真的那一颗
        try #require(views(HeaderSwitch.Switch.self, in: view).first).performClick(nil)
        #expect(await eventually { self.on(app) == ["solo.one"] } && confirmed == ["solo.one"])
        try await reset()
        // 功能总页那一行的开关
        show("features", in: view)
        #expect(await eventually { self.views(NSSwitch.self, in: view).count == 2 })
        views(NSSwitch.self, in: view)[1].performClick(nil)
        #expect(await eventually { self.on(app) == ["solo.one"] } && confirmed == ["solo.one"])
        try await reset()
        // 首次打开窗点了「开始」
        app.finishFirstRun(.started(["solo.go": HotkeyBinding(KeyCombo(38, [.control, .option, .command])), "mix.talk": nil]))
        #expect(await eventually { app.hotkeys.bindings["solo.go"] != nil } && confirmed == ["solo.one"] && on(app) == ["solo.one"])
        try await reset()
        // 搜索里的「去开启」、勾选窗
        #expect(await model.open(["solo.one", "mix.voice"]) && confirmed == ["mix.voice", "solo.one"])
        #expect(await model.open(["solo.one"]) && confirmed.count == 2)       // 已经开着的不再问
        #expect(asked.isEmpty)
    }

    /// 应用忙不过来时，两下会赶在页面刷新之前先后送到。按页面上还没更新的样子算，第二下就白按了。
    @Test func 页头开关连点两下_页面没来得及更新也都算数() async throws {
        let app = try launch(), model = center(app), view = await host(app, model, "solo")
        var seen = [on(app)]
        let watching = app.runtime.changes.observe { if self.on(app) != seen.last { seen.append(self.on(app)) } }; defer { watching.cancel() }
        let button = try #require(views(HeaderSwitch.Switch.self, in: view).first)
        button.performClick(nil); button.performClick(nil)
        #expect(await eventually { seen == [[], ["solo.one"], []] }, "\(seen)")
        #expect(confirmed == ["solo.one"] && asked.isEmpty && button.state == .off)
    }

    /// 组件行与总页的小开关是 SwiftUI 的，同样不能照页面上的旧样子算。
    @Test func 小开关连点两下_组件行与总页_原来开着关着都算数() async throws {
        let app = try launch(), model = center(app), view = await host(app, model, "mix")
        var seen = [on(app)]
        let watching = app.runtime.changes.observe { if self.on(app) != seen.last { seen.append(self.on(app)) } }; defer { watching.cancel() }
        func small() -> [NSSwitch] { views(NSSwitch.self, in: view).filter { !($0 is HeaderSwitch.Switch) } }
        func twice(_ place: String, _ index: Int, _ id: ComponentID) async throws {
            for isOn in [false, true] {
                if isOn { await model.setComponent(id, on: true) }
                #expect(await eventually { small().count == 2 && small()[index].state == (isOn ? .on : .off) }, "\(place)")
                let button = small()[index], before = on(app); seen = [before]
                button.performClick(nil); button.performClick(nil)
                #expect(await eventually { seen == [before, before.symmetricDifference([id]), before] }, "\(place)，原来\(isOn ? "开" : "关")着：\(seen)")
            }
            try await app.runtime.disable([id])
        }
        try await twice("组件行", 0, "mix.voice")
        show("features", in: view)
        try await twice("总页", 1, "solo.one")
        #expect(asked.isEmpty)
    }

    @Test func 没答应的那个不开也不写开关_其余照开() async throws {
        let app = try launch(), model = center(app)
        refused = ["mix.voice"]
        #expect(await model.open(["mix.voice", "mix.paste", "solo.one"]) == false)
        #expect(on(app) == ["mix.paste", "solo.one"] && confirmed == ["mix.paste", "mix.voice", "solo.one"] && asked.isEmpty)
        #expect(await model.open(["mix.voice"]) == false && on(app) == ["mix.paste", "solo.one"])
        // 整个关掉再打开：记着的选择仍在，没答应也不丢。
        await model.setPlugin("mix", on: false); refused = ["mix.paste"]
        await model.setPlugin("mix", on: true); #expect(on(app) == ["solo.one"] && app.runtime.switches.remembered["mix"] == ["mix.paste"])
        refused = []; await model.setPlugin("mix", on: true); #expect(on(app) == ["mix.paste", "solo.one"])
    }

    @Test func 首次打开窗_没答应的不替它占着键_关着的不勾() async throws {
        let app = try launch()
        try app.runtime.enable(["mix.voice", "solo.one"])
        let first = FirstRunModel(center: app.center, hotkeys: app.hotkeys, isEnabled: app.runtime.isOn)
        #expect(first.purposes == [.custom] && first.rows.map(\.id).contains("mix.talk"))   // 没有默认开着的，就没有「推荐」
        try await app.runtime.disable(["mix.voice", "solo.one"])      // 窗开着时在别处关掉
        #expect(first.rows.map(\.id) == ["host.search"] && first.choice == FirstRunChoice() && first.chosen.keys.sorted() == ["host.search"])   // 默认关着、也没勾的不列
        await first.choose("mix.voice", on: true); await first.choose("solo.one", on: true)
        #expect(first.isOn("mix.talk") && first.chosen["mix.talk"]??.hold == true)
        refused = ["mix.voice"]
        app.finishFirstRun(.started(first.chosen, FirstRunChoice(components: first.choice.components)))   // 没问过的，开的时候照问
        #expect(await eventually { app.hotkeys.bindings["solo.go"] != nil })
        #expect(on(app) == ["solo.one"] && app.hotkeys.bindings["mix.talk"] == nil && app.hotkeys.bindings["host.search"] != nil)
        first.recorder.begin("mix.talk", ""); first.recorder.press(KeyCombo(5, [.control, .option, .command])); first.recorder.release()
        #expect(first.drafts["mix.talk"] == HotkeyBinding(KeyCombo(5, [.control, .option, .command]), hold: true))   // 按住说话的，录了新键仍是按住
    }

    @Test func 首次打开窗_问开启前确认时前台还没交还_开着的键已经设好() async throws {
        let app = try launch(), old = KeyCombo(38, [.control, .option, .command]), new = KeyCombo(5, [.control, .option, .command]), j = KeyCombo(38, [.control, .command])
        try app.hotkeys.bind("solo.go", to: HotkeyBinding(old)); try app.hotkeys.bind("mix.tap", to: HotkeyBinding(new))
        desk.isActive = true
        var seen: [(given: Int, search: KeyCombo?, tap: KeyCombo?, talk: KeyCombo?)] = []
        onConfirm = { [unowned self, weak app] in
            let keys = app?.hotkeys.bindings ?? [:]
            seen.append((desk.given.count, keys["host.search"]?.combo, keys["mix.tap"]?.combo, keys["mix.talk"]?.combo))
        }
        func start(_ changes: [ActionID: HotkeyBinding?]) {
            let hold = desk.focus.hold(); app.finishFirstRun(.started(changes)); hold.end()      // 与窗里点「开始」的次序相同
        }
        // 解除不必等功能开启。
        start(["host.search": HotkeyBinding(j), "mix.tap": nil, "mix.talk": HotkeyBinding(new, hold: true)])
        #expect(app.hotkeys.bindings["host.search"]?.combo == j && app.hotkeys.bindings["mix.tap"] == nil && confirmed.isEmpty && desk.given.isEmpty)
        #expect(await eventually { self.desk.given == [self.desk.a] })
        #expect(seen.count == 1 && seen[0] == (0, j, nil, nil) && app.hotkeys.bindings["mix.talk"]?.combo == new && !desk.focus.isListening)
        // 搜索要用的键得等「走」让出来：一起设，不误报「在用」。
        try await app.runtime.disable(plugin: "mix")
        let free = KeyCombo(40, [.control, .option, .command])
        start(["host.search": HotkeyBinding(old), "solo.go": HotkeyBinding(free)])
        #expect(await eventually { self.desk.given.count == 2 })
        #expect(seen.count == 2 && seen[1].given == 1 && app.hotkeys.bindings["host.search"]?.combo == old && app.hotkeys.bindings["solo.go"]?.combo == free)
        try await app.runtime.disable(["solo.one"])
    }

    @Test func 维护收不住时这次不开_提示一句() async throws {
        let app = try launch(), model = center(app)
        var settled: [Set<ComponentID>] = [], held = 0
        model.wiring.settle = { settled.append($0); #expect(held == 1); return false }
        model.wiring.hold = { _ in held += 1; return Contracts.Subscription { held -= 1 } }
        #expect(await model.open(["mix.voice"]) == false)
        #expect(on(app).isEmpty && confirmed.isEmpty && settled == [["mix.voice", "mix.common"]] && held == 0)
        #expect(asked.map(\.title) == ["没有开启「收音」"] && asked[0].text == "正在清理到期内容，稍后再开启")
        await model.clearCache("mix.voice"); #expect(asked.last?.title == "没有清除「收音」的缓存")
        #expect(model.row("mix.voice")?.isBusy == false)
    }

    @Test func 开启时先等维护退出() async throws {
        let app = try launch(), model = center(app)
        _ = try app.data.directory(for: "mix.voice", kind: .content)
        var isOut = false, begun = false
        maintain = { _ in begun = true; while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }; isOut = true }
        app.launch(); #expect(await eventually { begun })
        #expect(await model.open(["mix.voice"]) && isOut)
        try await app.runtime.disable(plugin: "mix")
    }

    @Test func 开启时公共部分的维护也先退出() async throws {
        let app = try launch(), model = center(app)
        _ = try app.data.directory(for: "mix.common", kind: .content)
        var isOut = false, begun = false
        maintainCommon = { _ in begun = true; while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }; isOut = true }
        app.launch(); #expect(await eventually { begun })
        #expect(await model.open(["mix.paste"]) && isOut && app.runtime.isOn("mix.common") && confirmed == ["mix.paste"])
        try await app.runtime.disable(plugin: "mix")
    }

    // MARK: 清除与重置

    @Test func 清缓存只停实例_开关不动_随后接着干活() async throws {
        let app = try launch(), model = center(app), part = Part.of("mix.voice")
        app.launch(); await model.open(["mix.voice"])
        #expect(await eventually { part.resumed == 1 })
        let cache = try app.data.directory(for: "mix.voice", kind: .cache), content = try app.data.directory(for: "mix.voice", kind: .content)
        for place in [cache, content] { try Data(count: 9).write(to: place.appending(path: "x")) }
        await model.clearCache("mix.voice")
        #expect(await eventually { part.resumed == 2 } && part.created == 2 && on(app) == ["mix.voice"])
        #expect(app.data.existingDirectory(for: "mix.voice", kind: .cache) == nil && app.data.existingDirectory(for: "mix.voice", kind: .content) != nil && asked.isEmpty)
        // 重置偏好也一样。
        try app.vault.preferences("mix.voice", version: 1).save(3)
        await model.resetPreferences("mix.voice")
        #expect(await eventually { part.resumed == 3 } && !app.vault.hasSaved("mix.voice") && on(app) == ["mix.voice"])
        try await app.runtime.disable(plugin: "mix")
    }

    @Test func 清内容后保持关闭_没录完的不动也不算进大小() async throws {
        let app = try launch(), model = center(app)
        await model.open(["mix.voice"])
        for (kind, count) in [(DataClass.content, 1000), (.cache, 2000), (.recovery, 40000)] { try Data(count: count).write(to: app.data.directory(for: "mix.voice", kind: kind).appending(path: "x")) }
        await model.eraseData("mix.voice")
        #expect(on(app).isEmpty && app.data.existingDirectory(for: "mix.voice", kind: .content) == nil && app.data.existingDirectory(for: "mix.voice", kind: .recovery) != nil)
        #expect(asked.map(\.text) == ["录音、分块，共 \(Words.size(3000))。会先关闭收音。"])
    }

    @Test func 公共部分也能重置与清数据_开关不动() async throws {
        let app = try launch(), model = center(app), part = Part.of("mix.common")
        app.launch(); await model.open(["mix.paste"])
        #expect(await eventually { part.resumed == 1 })
        try app.vault.preferences("mix.common", version: 1).save(3)
        await model.resetPreferences("mix.common")
        #expect(await eventually { part.resumed == 2 } && !app.vault.hasSaved("mix.common"))
        try Data(count: 1000).write(to: app.data.directory(for: "mix.common", kind: .content).appending(path: "x"))
        await model.eraseData("mix.common")
        #expect(await eventually { part.resumed == 3 } && app.data.existingDirectory(for: "mix.common", kind: .content) == nil && on(app) == ["mix.paste"])
        #expect(asked.last?.text == "译文，共 \(Words.size(1000))。")   // 不说会关闭：它没有开关
        try await app.runtime.disable(plugin: "mix")
    }

    @Test func 自己写了清除动作的_开着时由它来问() async throws {
        let app = try launch(), model = center(app), part = Part.of("solo.one")
        await model.eraseData("solo.one"); #expect(asked.count == 1 && part.sources.isEmpty)   // 关着时走原来的流程
        await model.open(["solo.one"]); await model.eraseData("solo.one")
        #expect(asked.count == 1 && part.sources == [.settings] && on(app) == ["solo.one"])
        part.error = .failed(.file, "删不掉"); await model.eraseData("solo.one")
        #expect(asked.count == 2 && asked[1].title == "没有清除「独个」的数据" && asked[1].text == "删不掉")
        part.error = .cancelled; await model.eraseData("solo.one"); #expect(asked.count == 2)
        try await app.runtime.disable(["solo.one"])
    }

    // MARK: 公共部分

    @Test func 公共部分不算组件_动作查得到_没放干净时页头说原因() async throws {
        let app = try launch(), model = center(app), part = Part.of("mix.common")
        app.launch()
        var plugin: PluginRow { model.plugins[0] }
        #expect(plugin.components.map(\.id) == ["mix.voice", "mix.paste"] && plugin.shared.map(\.id) == ["mix.common"] && !plugin.isSingle && model.plugins[1].isSingle)
        await model.setPlugin("mix", on: true); #expect(model.choosing?.components.count == 2 && on(app).isEmpty); model.choosing = nil
        let side = SidebarModel { [app] in model.entries(shortcuts: app.shortcuts) {} }
        side.query = "老面板"; #expect(side.rows.map(\.title) == ["混合", "打开面板"])    // 没有「面板」那一行可以停
        side.query = "面板"; #expect(side.rows.map(\.title) == ["混合", "打开面板"])

        await model.setComponent("mix.paste", on: true)
        #expect(await eventually { part.resumed == 1 } && model.row("mix.common")?.isOn == true)
        part.keepsHold = true
        await model.resetPreferences("mix.common")
        #expect(asked.last?.text == "仍占用：麦克风。数据和设置没有改动。先点「重试」，再试一次。")
        let fault = try #require(plugin.shared[0].state == .releaseFailed("仍占用：麦克风") ? model.fault(of: plugin.shared[0]) : nil)
        #expect(fault.text == "仍占用：麦克风" && fault.button == "重试" && plugin.shared.contains(where: model.needsAttention))
        let view = await host(app, model, "mix"); defer { withExtendedLifetime(view) {} }
        part.keepsHold = false; part.stop()
        fault.run()
        #expect(await eventually { part.resumed == 2 } && model.fault(of: plugin.shared[0]) == nil)     // 放干净后接着干活
        try await app.runtime.disable(plugin: "mix")
    }

    // MARK: 需要处理

    @Test func 公共部分缺权限_页面有警告条_与侧栏一致() async throws {
        let app = try launch(), model = center(app), view = await host(app, model, "mix")
        await model.open(["mix.paste"])
        #expect(await eventually { self.notes.frames.count == 5 })
        var isMarked: Bool { model.entries(shortcuts: app.shortcuts) {}.first { $0.id == "mix" }?.needsAttention == true }
        let top = notes.frames["公共"]!.minY
        #expect(!isMarked)
        permissions.asked = [.screenCapture]; model.permissionsChanged()
        #expect(isMarked && model.row("mix.common").map(model.deniedPermissions) == [.screenCapture])
        // 警告条高 48，把下面的都推下去。
        #expect(await eventually { view.layoutSubtreeIfNeeded(); return self.notes.frames["公共"]!.minY == top + 48 + cardGroupSpacing }, "\(top) \(notes.frames["公共"]!)")
        permissions.granted = [.screenCapture]; model.permissionsChanged()
        #expect(await eventually { view.layoutSubtreeIfNeeded(); return self.notes.frames["公共"]!.minY == top } && !isMarked)
        try await app.runtime.disable(plugin: "mix")
    }

    /// 「插入」自己不要权限，缺录屏的是它用到的公共部分：没有开关，一样要处理。
    @Test(arguments: [("mix.paste", Permission.screenCapture), ("mix.voice", .microphone), ("mix.voice", .accessibility)] as [(ComponentID, Permission)])
    func 缺权限_侧栏与权限页同一个结论_菜单栏图标不亮(_ id: ComponentID, _ permission: Permission) async throws {
        let app = try launch(), model = center(app)
        let menu = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime, vault: app.vault)
        let page = PermissionsDataModel(center: model, commands: app.center, permissions: permissions)
        /// 侧栏与权限页一致时是那个结论，不一致、或菜单栏图标跟着亮了是 nil。
        func verdict() -> Bool? {
            model.permissionsChanged(); page.readPermissions()
            let side = model.entries(shortcuts: app.shortcuts) {}.contains(where: \.needsAttention)
            return !menu.needsAttention && side == page.needsAttention ? side : nil
        }
        permissions.granted = Set(Permission.allCases).subtracting([permission])
        permissions.asked = [permission]; #expect(verdict() == false)          // 功能都关着
        try app.runtime.enable([id])
        permissions.asked = []; #expect(verdict() == false)                    // 没问过，用到时会问
        permissions.asked = [permission]; #expect(verdict() == (permission != .accessibility))   // 辅助功能只当作可选用到
        permissions.granted.insert(permission); #expect(verdict() == false)
        permissions.granted.remove(permission); try await app.runtime.disable([id]); #expect(verdict() == false)
    }

    @Test func 需要处理_动作权限加上清单里不是可选的() throws {
        let app = try launch(), model = center(app), page = PermissionsDataModel(center: model, commands: app.center, permissions: permissions)
        permissions.asked = [.microphone, .accessibility]
        try app.runtime.enable(["mix.voice"]); page.readPermissions()
        model.permissionsChanged()
        #expect(model.deniedPermissions(of: try #require(model.row("mix.voice"))) == [.microphone] && page.needsAttention)
        permissions.granted = [.microphone]; page.readPermissions(); model.permissionsChanged()
        // 辅助功能问过没给，但只当作可选用到。
        #expect(page.permissionRows.map(\.access) == [.whenUsed, .denied, .allowed] && !page.needsAttention && model.row("mix.voice").map(model.needsAttention) == false)
        let both = ComponentManifest(id: "x", title: "", enabledByDefault: true, actions: [ActionDescriptor(id: "x.go", title: "", permissions: [.accessibility])],
                                     permissions: [.accessibility: ""], optionalPermissions: [.accessibility])
        #expect(both.requiredPermissions == [.accessibility])                 // 既必需又可选，按必需
        #expect(Composition.plugins.first { $0.id == "capture" }?.components.map(\.requiredPermissions).filter { !$0.isEmpty } == [[.screenCapture], [.screenCapture]])   // 截图与长截图
    }

    /// 目录离线、无权访问这类：侧栏与筛选都算，菜单栏图标不跟着亮，也不算权限出了问题。
    @Test(arguments: ["mix.voice", "mix.common"] as [ComponentID]) func 组件自己报了问题_侧栏与筛选跟着变_菜单栏图标不变(_ id: ComponentID) async throws {
        let app = try launch(), model = center(app), part = Part.of(id)
        let menu = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime, vault: app.vault), page = PermissionsDataModel(center: model, commands: app.center, permissions: permissions)
        permissions.granted = Set(Permission.allCases); model.permissionsChanged()
        let side = SidebarModel { model.entries(shortcuts: app.shortcuts) {} }
        func marked() -> [String] { #expect(!menu.needsAttention && !page.needsAttention); side.filter = .attention; defer { side.filter = .all }; return side.rows.map(\.title) }
        func report(_ states: Activity.State...) { part.activities = states.enumerated().map { Activity(id: "\($0)", title: "资料", symbol: "folder", state: $1) }; app.center.changes.send() }
        await model.open([id == "mix.common" ? "mix.paste" : id])
        try await run(app, id == "mix.common" ? "mix.show" : "mix.tap")          // 有了实例才问得到
        #expect(marked().isEmpty)
        report(.running, .paused, .listening, .deferred(.memory)); #expect(marked().isEmpty)   // 在忙、在等都不是问题
        report(.running, .attention("磁盘未连接"))
        #expect(marked() == ["混合"] && model.row(id).map(model.needsAttention) == true && model.row("mix.paste").map(model.needsAttention) == false && model.row("solo.one").map(model.needsAttention) == false)
        report(.running); #expect(marked().isEmpty)
        report(.attention("无权访问")); #expect(marked() == ["混合"])
        try await app.runtime.disable(plugin: "mix"); #expect(marked().isEmpty)     // 关着的不催
        part.activities = []
    }

    // MARK: 键帽与按键方式

    @Test func 设置区里的键帽与按键方式_改的是快捷键页那一份() async throws {
        let app = try launch(sections: [SettingsSection(component: "mix.voice", slot: .page(order: 0)) { _ in
            AnyView(VStack { TriggerPicker(action: "mix.talk", hold: "按住说话", press: "点按开始和停止"); TriggerPicker(action: "mix.tap"); ShortcutCap(action: "mix.talk") })
        }]), model = center(app), view = await host(app, model, "mix")
        var pickers: [NSSegmentedControl] { views(NSSegmentedControl.self, in: view) }
        #expect(await eventually { pickers.count == 1 })                       // 只支持一种的不显示
        let picker = try #require(pickers.first)
        #expect((0..<picker.segmentCount).map { picker.label(forSegment: $0) } == ["按住说话", "点按开始和停止"])
        #expect(picker.selectedSegment == 0 && !picker.isEnabled)              // 没绑键：停在绑上之后会用的那一种，点不了
        try app.hotkeys.bind("mix.talk", to: HotkeyBinding(KeyCombo(46, [.control, .command]), hold: true))
        #expect(await eventually { picker.isEnabled && picker.selectedSegment == 0 })
        picker.selectedSegment = 1; picker.sendAction(picker.action, to: picker.target)
        #expect(await eventually { app.hotkeys.bindings["mix.talk"]?.hold == false })
        let row = try #require(app.shortcuts.row("mix.talk"))
        let commands: [KeyCommand] = app.shortcuts.menu(for: row).flatMap { $0 }, ticked: [String] = commands.filter { $0.isOn == true }.map(\.title)
        #expect(ticked == ["按一下"])
        app.shortcuts.setHold("mix.talk", true); #expect(await eventually { picker.selectedSegment == 0 })
    }
}

/// `.reveal` 的每一种目标。不显示窗口：外壳是记账的替身。
@MainActor @Suite(.serialized) final class 设置定位 {
    private let folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk(), permissions = Permissions()
    init() { Part.parts = [:] }
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func launch() throws -> (Composition, any Revealing) {
        let registrations = [Registration.hostPermissions, .hostDialogs, .hostSettings, Registration(plugin: "mix", components: [Common.self, Voice.self, Paste.self])]
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, permissions: permissions,
                              focus: desk.focus, registrar: Keys(), registrations: registrations, plugins: Composition.plugins(from: [PluginManifest(id: "mix", title: "混合", components: [])], registrations))
        return (app, try #require(app.capabilities.service(.reveal, for: app.ledger.host)))
    }

    @Test func 每种目标到哪一页() throws {
        let (app, door) = try launch(), center = app.pluginCenter
        for (target, page, landing) in [
            (.feature("mix", anchor: "a", argument: "b"), "mix", SettingsLanding(page: "mix", anchor: "a", argument: "b")), (.feature("mix"), "mix", SettingsLanding(page: "mix")),
            (.component("mix.voice"), "mix", SettingsLanding(page: "mix", component: "mix.voice")), (.component("mix.common"), "mix", SettingsLanding(page: "mix")),
            (.shortcuts, "hotkeys", nil), (.services(purpose: "ocr"), "services", SettingsLanding(page: "services", anchor: "ocr")), (.services(), "services", nil),
            (.addService(purpose: "translate", kinds: ["deepl", "youdao"]), "services", SettingsLanding(page: "services", anchor: "translate", adding: ["deepl", "youdao"])),
            (.addService(purpose: "ocr"), "services", SettingsLanding(page: "services", anchor: "ocr", adding: [])),
            (.running, "running", nil), (.general, "general", nil),
        ] as [(RevealTarget, String, SettingsLanding?)] {
            door.reveal(target)
            #expect(shell.calls.last == "settings:\(page)" && center.landing == landing, "\(target)")
        }
        door.reveal(.component("没有这个")); #expect(shell.calls.last == "settings" && center.landing == nil)
        #expect(app.runtime.switches.enabled.isEmpty && Part.created == 0)    // 只定位，不替用户开
    }

    /// 走真实装配的失败出口，只把弹窗换成替用户点「去开启」。
    @Test func 失败提示点去开启_定位到那个组件_指不出的到总页() async throws {
        let (app, _) = try launch()
        app.dialogs.present = { alert, _ in NSApplication.ModalResponse(rawValue: alert.buttons.first { $0.title == "去开启" }?.tag ?? 0) }
        #expect(throws: ActionError.disabled("mix.voice")) { _ = try app.center.start(Invocation(action: "mix.tap", source: .search)) }
        #expect(await eventually { !self.shell.calls.isEmpty } && shell.calls == ["settings:mix"] && app.pluginCenter.landing == SettingsLanding(page: "mix", component: "mix.voice"), "\(shell.calls)")
        app.center.onFailure("mix.tap", .disabled("没有这个"))
        #expect(await eventually { self.shell.calls.count == 2 } && shell.calls.last == "plugins", "\(shell.calls)")
        #expect(app.runtime.switches.enabled.isEmpty)                         // 只带过去，不替用户开
    }

    @Test func 没交付的页只打开设置窗() throws {
        let (app, _) = try launch(), model = app.makeSettings(autosaveName: "").model
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        model.open("hotkeys"); #expect(model.current?.title == "快捷键")
        model.open("services"); #expect(model.isPresented && model.current?.id == "hotkeys")
        model.close()
    }

    @Test func 快捷键那一行与预设() throws {
        let (app, door) = try launch()
        shell.onCall = { if !app.shortcuts.isWatching { app.shortcuts.start() } }   // 开窗时模型才开始
        door.reveal(.shortcut("mix.talk"))
        #expect(shell.calls == ["settings:hotkeys"] && app.shortcuts.revealed == "mix.talk")
        door.reveal(.keyPreset("mix.voice")); #expect(app.shortcuts.batch?.items.map(\.id) == ["mix.talk"])
        app.shortcuts.stop()
    }

    @Test func 权限_没问过先说明再请求_问过去系统设置_给了看那一行() async throws {
        let (app, door) = try launch()
        door.reveal(.permission(.microphone))
        #expect(await eventually { self.permissions.requests == ["收你说的话"] } && shell.calls.isEmpty && permissions.opened.isEmpty)
        door.reveal(.permission(.microphone)); #expect(permissions.opened == [.microphone] && permissions.requests.count == 1)
        permissions.granted = [.microphone]
        door.reveal(.permission(.microphone))
        #expect(shell.calls == ["settings:permissions"] && app.pluginCenter.landing == SettingsLanding(page: "permissions", anchor: "microphone"))
    }

    @Test func 设置区关掉以后不能再叫出设置窗() throws {
        let (app, _) = try launch(), context = try #require(app.settingsContext("mix.voice"))
        context.reveal.reveal(.general); context.close(); context.reveal.reveal(.running)
        #expect(shell.calls == ["settings:general"])
    }
}
