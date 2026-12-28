import AppKit
import Combine
import Contracts
@_spi(Appearance) import Look
import PluginRuntime
@testable import Popdo
import SwiftUI
import Testing

/// 从不上屏的窗口：是否可见由测试说了算，按键照常分发。
@MainActor private final class Stage: NSWindow {
    var isShown = false
    /// 自己的外观被设过几次。
    private(set) var changes = 0
    /// - Parameter isDeferred: 等上屏才真的建窗口。只有这样的不会自己跟着应用换外观（实测），应用里的窗口大多是这种。
    init(_ content: NSView = NSView(), size: CGSize = CGSize(width: 100, height: 60), isDeferred: Bool = false) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: isDeferred)
        isReleasedWhenClosed = false
        contentView = content
    }
    override var appearance: NSAppearance? { didSet { changes += 1 } }
    override var isVisible: Bool { isShown }
    override var canBecomeKey: Bool { true }
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}
    override func order(_ place: NSWindow.OrderingMode, relativeTo other: Int) {}

    enum Key: UInt16 { case left = 123, right = 124 }
    func press(_ key: Key, _ modifiers: NSEvent.ModifierFlags = []) {
        let characters = key == .left ? "\u{F702}" : "\u{F703}"
        sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers.union([.function, .numericPad]), timestamp: 0, windowNumber: windowNumber, context: nil,
                                   characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: key.rawValue)!)
    }

    /// 左上角那一点的颜色，0xRRGGBB。
    var corner: Int { color(at: CGPoint(x: 2, y: 2)) }
    /// 点以内容左上角为原点。
    func color(at point: CGPoint) -> Int {
        let view = contentView!, image = picture(of: view), scale = CGFloat(image.width) / view.bounds.width
        let rgba = pixel(image, Int(point.x * scale), Int(point.y * scale))
        return Int(rgba[0]) << 16 | Int(rgba[1]) << 8 | Int(rgba[2])
    }
}
@MainActor private func picture(of view: NSView) -> CGImage {
    view.layoutSubtreeIfNeeded()
    let size = view.bounds.size
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
    rep.size = size
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep.cgImage!
}
/// 当前样子与应用的外观全应用各只有一份，别的套件同时在跑：改到还原之间不许挂起。
@MainActor private func restoring<T>(_ body: @MainActor () throws -> T) rethrows -> T {
    let look = LookState.current, appearance = NSApp.appearance
    defer { NSApp.appearance = appearance; LookState.apply(look) }
    return try body()
}
/// 整个应用与系统开关的替身。
@MainActor private final class Desk {
    var isDark = false, contrast = false, solid = false, windows: [NSWindow] = []
    /// 每次设给应用的外观；空写成「跟随」。
    private(set) var set: [String] = [], now: NSAppearance?
    let notifications = NotificationCenter(), flips = PassthroughSubject<Void, Never>()
    var system: AppearanceSystem {
        AppearanceSystem(windows: { [unowned self] in windows }, setAppearance: { [unowned self] in now = $0; set.append($0?.name.rawValue ?? "跟随") },
                         appearance: { [unowned self] in now ?? NSAppearance(named: isDark ? .darkAqua : .aqua)! }, appearanceChanges: { [flips] in flips.eraseToAnyPublisher() },
                         increasesContrast: { [unowned self] in contrast }, reducesTransparency: { [unowned self] in solid }, notifications: notifications)
    }
    func toggled() { notifications.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil) }
}
@MainActor private let anywhere = AppearanceOrigin(view: NSView(), point: .zero)
private let light = NSAppearance.Name.aqua.rawValue, dark = NSAppearance.Name.darkAqua.rawValue

@MainActor @Suite final class 外观设置 {
    private let folder = temporaryFolder(), desk = Desk()
    private lazy var defaults = UserDefaults(suiteName: folder.appending(path: "defaults").path)!
    private lazy var vault = PreferenceVault(defaults: defaults)
    isolated deinit { try? FileManager.default.removeItem(at: folder) }
    /// 再造一次等于重启。
    private func make(_ system: AppearanceSystem? = nil) -> AppearanceCenter {
        AppearanceCenter(preferences: vault.preferences("host.appearance", version: 1), system: system ?? desk.system)
    }
    private var warm: Theme { Theme.all.first { $0.id == "warm" }! }

    @Test func 没有偏好时跟随系统加默认主题_启动不存东西() {
        let center = make()
        restoring { center.start(); #expect(LookState.current.theme == Theme.all[0]) }
        #expect(center.mode == .system && center.theme.id == "default" && desk.set == ["跟随"] && !vault.hasSaved("host.appearance"))
    }

    @Test func 两样各选各的_重启后还在_启动时就应用() {
        let center = make()
        restoring { center.choose(warm, from: anywhere); #expect(LookState.current.theme == warm) }
        #expect(center.mode == .system && center.theme == warm)
        restoring { center.choose(.dark, from: anywhere); #expect(LookState.current.theme == warm) }
        #expect(center.mode == .dark && center.theme == warm && desk.set == ["跟随", dark])
        let next = make()
        #expect(next.mode == .dark && next.theme == warm && desk.set.count == 2)                      // 造出来还没应用
        restoring { next.start(); #expect(LookState.current.theme == warm) }
        #expect(desk.set == ["跟随", dark, dark])
    }

    @Test func 读不出来时用默认值_不算要处理_再选时覆盖并留底() throws {
        defaults.set(Data("坏的".utf8), forKey: "preferences.host.appearance")
        let app = Composition(shell: RecordingShell(), defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: FakeDesk().focus, registrations: [], plugins: [])
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        #expect(app.appearance.mode == .system && app.appearance.theme.id == "default" && app.vault.damaged == ["host.appearance"])
        let center = AppearanceCenter(preferences: app.vault.preferences("host.appearance", version: 1), system: desk.system)
        restoring { center.choose(.light, from: anywhere) }
        #expect(make().mode == .light && app.vault.damaged.isEmpty && app.vault.hasBackup("host.appearance"))
        #expect(app.pluginCenter.damagedHostItems.isEmpty && !app.pluginCenter.showsOverview)
    }

    /// 宿主组件在场的应用。搜索里换的那一下交给用替身系统的这一份，不动真的应用。
    /// 不走 `launch()`：那会让一份真的外观管理在挂起期间盯着整个应用，别的用例跟着受影响；接线在「接在启动里」看。
    private func host() throws -> (app: Composition, shell: RecordingShell, center: AppearanceCenter, commands: CommandSource) {
        let shell = RecordingShell(), center = make()
        shell.appearance = center
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: FakeDesk().focus,
                              registrations: [.hostAppearance], plugins: [])
        _ = try app.runtime.activate(.host)
        return (app, shell, center, try #require(app.makeSearchSources().first as? CommandSource))
    }
    private func run(_ action: ActionID, in app: Composition) async throws {
        _ = try await app.center.start(Invocation(action: action, source: .search)).value.get()
    }

    @Test(arguments: [(AppearanceMode.dark, "深色"), (.light, "浅色"), (.system, "外观跟随系统")])
    func 搜索里换外观_当场换并存下_重开仍是它_之后不再列(_ mode: AppearanceMode, _ title: String) async throws {
        let (app, _, center, commands) = try host()
        if mode == .system { restoring { center.choose(.dark) } }
        #expect(commands.rows(title).contains { $0.title == title })
        try await run(ActionID("host.appearance.\(mode.rawValue)"), in: app)
        #expect(center.mode == mode && desk.set.last == (mode == .system ? "跟随" : mode == .dark ? dark : light))
        #expect(make().mode == mode)                                                                  // 重开应用
        #expect(!commands.rows(title).contains { $0.title == title })
        #expect(app.center.availability(of: ActionID("host.appearance.\(mode.rawValue)"), from: .search) == .notAccepted)
    }

    @Test func 搜索里更换主题_打开通用页() async throws {
        let (app, shell, _, _) = try host()
        try await run("host.appearance.theme", in: app)
        #expect(shell.calls == ["settings:general"])
    }

    @Test func 外观命令的叫法_选着深色时搜深色只有更换主题() throws {
        let (app, _, center, commands) = try host()
        func titles(_ query: String) -> [String] { commands.rows(query).map(\.title) }
        #expect(titles("") == ["设置…", "管理功能…", "首次设置…", "深色", "浅色", "更换主题…", "检查更新", "关于 Popdo", "退出"] && titles("tc") == ["退出"])   // 新命令不挤掉「退出」的末位，也不撞它的首字母
        for query in ["深色", "夜间", "暗色", "dark"] { #expect(titles(query) == ["深色", "更换主题…"], "\(query)") }
        for query in ["浅色", "日间", "亮色", "light"] { #expect(titles(query) == ["浅色", "更换主题…"], "\(query)") }
        for query in ["主题", "皮肤", "配色"] { #expect(titles(query) == ["更换主题…"], "\(query)") }
        #expect(titles("外观") == ["更换主题…"])                                                           // 已经跟随系统，不列它
        restoring { center.choose(.dark) }
        for query in ["深色", "夜间", "暗色", "dark"] { #expect(titles(query) == ["更换主题…"], "\(query)") }
        #expect(titles("外观") == ["更换主题…", "外观跟随系统"])
        for entry in [EntryID.menu, .hotkey] { #expect(app.center.actions(for: .empty, from: entry).allSatisfy { !$0.id.rawValue.hasPrefix("host.appearance") }) }
        #expect(!app.favorites.canPin("host.appearance.light") && app.hotkeys.bindings.isEmpty)
    }

    @Test func 套件在后台放掉_窗口留到主线程才拆() {
        #expect(isReleasedOnMain {
            let suite = 外观设置(), window = Stage(NSHostingView(rootView: Fill()))
            suite.desk.windows = [window]
            return (suite, window)
        })
    }

    @Test func 主题不认识时显示默认_外观照旧() throws {
        struct Old: Encodable { let mode = "dark", theme = "gone" }
        try vault.preferences("host.appearance", version: 1).save(Old())
        let center = make()
        #expect(center.mode == .dark && center.theme.id == "default" && vault.damaged.isEmpty)
        restoring { center.start(); #expect(LookState.current.theme.id == "default") }
        #expect(desk.set == [dark])
    }

    @Test func 看起来不变也要设给应用() {
        desk.isDark = true
        let center = make()
        restoring { center.choose(.dark, from: anywhere) }; #expect(desk.set == [dark])               // 不是空，天亮后不会变回浅色
        restoring { center.choose(.system, from: anywhere) }; #expect(desk.set == [dark, "跟随"])
        restoring { center.choose(.system, from: anywhere) }; #expect(desk.set.count == 3)
    }

    /// 用真的应用外观，只交给它这里的四扇窗。
    @Test func 没显示过的窗口也换_自己设了外观的和正显示着的不碰() {
        let hidden = Stage(NSHostingView(rootView: Fill()), isDeferred: true), own = Stage(NSHostingView(rootView: Fill()), isDeferred: true), shown = Stage(isDeferred: true), panel = Stage(isDeferred: true)
        own.appearance = NSAppearance(named: .aqua); shown.isShown = true
        defer { shown.isShown = false }                                    // 不收回，别的套件会以为它还开着
        for window in [hidden, own, shown, panel] { window.contentView?.layoutSubtreeIfNeeded() }
        let before = [hidden, own, shown].map(\.changes)
        var system = AppearanceSystem(); system.windows = { [hidden, own, shown, panel] }
        let center = make(system)
        restoring {
            for (mode, name) in [(AppearanceMode.dark, dark), (.light, light), (.dark, dark)] {
                center.choose(mode, from: anywhere)
                #expect(NSApp.effectiveAppearance.name.rawValue == name && hidden.effectiveAppearance.name.rawValue == name && panel.effectiveAppearance.name.rawValue == name)
                #expect(hidden.corner == (mode == .dark ? 0x1F1F21 : 0xFFFFFF) && own.corner == 0xFFFFFF)
                #expect(hidden.appearance == nil && own.appearance?.name == .aqua)
            }
            center.choose(warm, from: anywhere)
            #expect(hidden.corner == 0x231F1A && own.corner == 0xFFFBF2)
        }
        #expect(hidden.changes > before[0] && own.changes == before[1] && shown.changes == before[2])
    }

    @Test func 系统自己换深浅_跟随系统时窗口跟上_选定了不理() {
        let window = Stage(isDeferred: true); var system = AppearanceSystem(); system.windows = { [window] }
        let center = make(system)
        restoring {
            center.choose(.light, from: anywhere); center.start()
            var count = window.changes
            NSApp.appearance = NSAppearance(named: .darkAqua); #expect(window.changes == count)
            center.choose(.system, from: anywhere)
            for name in [NSAppearance.Name.aqua, .darkAqua, .aqua] {                                  // 拿应用的外观当作系统换了
                count = window.changes
                NSApp.appearance = NSAppearance(named: name)
                #expect(window.effectiveAppearance.name == name && window.appearance == nil)
            }
            #expect(window.changes == count + 2)                                                      // 设一次、清一次
        }
    }

    @Test func 辅助功能开关变了_当前样子跟着变_窗口重画() {
        let center = make(), label = Repainted(), window = Stage(label); desk.windows = [window]; window.isShown = true
        defer { window.isShown = false }
        restoring {
            center.choose(warm, from: anywhere); center.start()
            #expect(!LookState.current.increasesContrast && !LookState.current.reducesTransparency)
            func repaints(_ body: () -> Void) -> Bool { label.count = 0; body(); return label.count > 0 }
            #expect(repaints { desk.contrast = true; desk.toggled() } && LookState.current == LookState(theme: warm, increasesContrast: true, reducesTransparency: false))
            #expect(repaints { desk.contrast = false; desk.solid = true; desk.toggled() } && LookState.current == LookState(theme: warm, increasesContrast: false, reducesTransparency: true))
            #expect(!repaints { desk.toggled() })                                                     // 别的开关也发这个通知
            #expect(repaints { center.choose(Theme.all[0], from: anywhere) } && LookState.current.reducesTransparency)
        }
        #expect(desk.set.count == 3)                                                                  // 开关变了不动应用的外观
    }

    @Test func 换的时候两种动画都关着_当场就是新颜色() {
        var stills: [Bool] = [], system = desk.system
        let set = system.setAppearance
        system.setAppearance = { stills.append(CATransaction.disableActions()); set($0) }
        let center = make(system), seen = Seen(), window = Stage(NSHostingView(rootView: Fill(seen: seen)))
        window.appearance = NSAppearance(named: .aqua); desk.windows = [window]
        restoring {
            LookState.apply(LookState(theme: Theme.all[0], increasesContrast: false, reducesTransparency: false))
            #expect(window.corner == 0xFFFFFF)
            seen.stills = []
            center.choose(warm, from: anywhere)
            #expect(window.corner == 0xFFFBF2 && !seen.stills.isEmpty && seen.stills.allSatisfy { $0 })
        }
        #expect(stills == [true] && !CATransaction.disableActions())
    }

    @Test func 接在启动里() throws {
        let shell = RecordingShell()
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: FakeDesk().focus,
                              registrations: [.hostAppearance], plugins: [])
        restoring {
            LookState.apply(LookState(theme: warm, increasesContrast: false, reducesTransparency: false))
            app.launch()
            #expect(LookState.current.theme.id == "default" && NSApp.appearance == nil)
        }
        #expect(app.runtime.liveInstance(of: .host) != nil)                                           // 搜索第一次打开就分得出哪种不列
        #expect(app.registered[0].pages(app).map(\.id) == ["general"])
    }
}
private final class Repainted: NSView {
    var count = 0
    override var needsDisplay: Bool { didSet { if needsDisplay { count += 1 } } }
}
@MainActor private final class Seen { var stills: [Bool] = [] }
private struct Fill: View {
    var seen: Seen?
    var body: some View { Rectangle().fill(.page).transaction { seen?.stills.append($0.disablesAnimations) } }
}

@MainActor @Suite final class 通用页 {
    private let folder = temporaryFolder(), desk = Desk()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func make(themes: [Theme] = Theme.all) throws -> AppearanceCenter {
        let vault = PreferenceVault(defaults: try #require(UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)))
        return AppearanceCenter(preferences: vault.preferences("host.appearance", version: 1), themes: themes, system: desk.system)
    }
    /// 换外观时只换这扇窗，不动真的应用。
    private func show(_ center: AppearanceCenter) -> Stage { show(GeneralPage(appearance: center).background(.page), size: CGSize(width: 636, height: 260)) }
    private func show(_ content: some View, size: CGSize) -> Stage {
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))   // 没有旁白在用时 SwiftUI 不建无障碍树
        let window = Stage(NSHostingView(rootView: content), size: size)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }
    private struct Node { let object: NSObject, role: String, label: String, value: Any?, frame: CGRect }
    private func nodes(_ window: Stage) -> [Node] {
        func read(_ node: NSObject, _ name: String) -> Any? { node.responds(to: Selector(name)) ? node.perform(Selector(name))?.takeUnretainedValue() : nil }
        func walk(_ node: NSObject, _ depth: Int) -> [Node] {
            let screen = node.responds(to: Selector(("accessibilityFrame"))) ? (node.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .null : .null, local = window.convertFromScreen(screen)
            let one = Node(object: node, role: read(node, "accessibilityRole") as? String ?? "", label: read(node, "accessibilityLabel") as? String ?? "", value: read(node, "accessibilityValue"),
                           frame: CGRect(x: local.minX, y: window.frame.height - local.maxY, width: local.width, height: local.height))
            return depth > 30 ? [] : [one] + (read(node, "accessibilityChildren") as? [NSObject] ?? []).flatMap { walk($0, depth + 1) }
        }
        return walk(window.contentView!, 0)
    }
    private func radio(_ name: String, _ window: Stage) throws -> Node { try #require(nodes(window).first { $0.role == "AXRadioButton" && $0.label == name }) }
    private func chosen(_ window: Stage) -> [String] { nodes(window).filter { $0.role == "AXRadioButton" && $0.value as? Int == 1 }.map(\.label) }

    @Test func 文字只有这些() throws {
        let texts = nodes(show(try make())).flatMap { [$0.label, $0.value as? String ?? ""] }.filter { !$0.isEmpty }
        #expect(Set(texts) == Set(["通用", "外观", "跟随系统", "浅色", "深色", "主题"] + Theme.all.map(\.name)))
    }

    @Test func 分段三段等宽_两行高44与76_小样60乘36() throws {
        let window = show(try make()), segments = try AppearanceMode.allCases.map { try radio($0.title, window).frame }
        #expect(Set(segments.map(\.width)).count == 1)
        let swatches = try Theme.all.map { try radio($0.name, window).frame }
        #expect(swatches.allSatisfy { $0.size == CGSize(width: 60, height: 54) } && zip(swatches, swatches.dropFirst()).allSatisfy { $1.minX - $0.maxX == 10 })
        #expect(swatches.last?.maxX == segments.last?.maxX && segments.last?.maxX == 636 - 24 - 14)
        #expect(segments[0].midY == 64 + 22 && abs(swatches[0].midY - (64 + 44 + 1 + 38)) <= 1)
    }

    @Test func 小样随外观换成浅或深那份() async throws {
        let center = try make(), window = show(center)
        func colors() throws -> [Int] { try Theme.all.map { theme in let frame = try radio(theme.name, window).frame; return window.color(at: CGPoint(x: frame.minX + 20, y: frame.minY + 18)) } }
        func sides() throws -> [Int] { try Theme.all.map { theme in let frame = try radio(theme.name, window).frame; return window.color(at: CGPoint(x: frame.minX + 9, y: frame.minY + 18)) } }
        #expect(try colors() == [0xFFFFFF, 0xFFFBF2, 0xFAFCFF] && sides() == [0xF2F2F0, 0xF3EBDD, 0xE8EEF6])
        window.appearance = NSAppearance(named: .darkAqua)
        #expect(await eventually { (try? colors()) == [0x1F1F21, 0x231F1A, 0x191E26] })
        #expect(try sides() == [0x29292B, 0x2D2822, 0x222934])
    }

    @Test func 只用Tab与左右键能换两样_到头停住_有焦点框() async throws {
        let center = try make(), isDrawn = !NSApp.isFullKeyboardAccessEnabled                          // 开了由系统画
        let model = SidebarModel { [GeneralPage.entry(center)] }
        model.open(nil); defer { model.close() }
        let window = show(PopdoSettingsView(model: model) { _ in }, size: CGSize(width: 820, height: 560))
        func focus() -> String { (window.firstResponder as? NSControl)?.accessibilityLabel() ?? "" }
        func ringed() -> String { func find(_ view: NSView) -> NSView? { view is FocusRing ? view.superview : view.subviews.lazy.compactMap(find).first }
            return (find(window.contentView!) as? NSControl)?.accessibilityLabel() ?? "" }
        window.recalculateKeyViewLoop()
        func list(_ view: NSView) -> NSView? { view is NSTableView ? view : view.subviews.lazy.compactMap(list).first }
        try #require(await eventually { window.contentView!.layoutSubtreeIfNeeded(); return list(window.contentView!) != nil })
        window.makeFirstResponder(list(window.contentView!))
        window.selectNextKeyView(nil); #expect(focus() == "外观" && ringed() == (isDrawn ? "外观" : ""))
        for (key, mode) in [(.right, .light), (.right, .dark), (.right, .dark), (.left, .light), (.left, .system), (.left, .system)] as [(Stage.Key, AppearanceMode)] {
            restoring { window.press(key) }; #expect(center.mode == mode)
        }
        restoring { window.press(.right) }
        #expect(await eventually { self.chosen(window).first == "浅色" } && desk.now?.name == .aqua && focus() == "外观")
        window.selectNextKeyView(nil); #expect(focus() == "主题" && ringed() == (isDrawn ? "主题" : ""))
        for (key, theme) in [(.left, "default"), (.right, "warm"), (.right, "cool"), (.right, "cool"), (.left, "warm")] as [(Stage.Key, String)] {
            restoring { window.press(key) }; #expect(center.theme.id == theme)
        }
        restoring { window.press(.left, .command) }; #expect(center.theme.id == "warm")                 // 带修饰键的交还系统
        #expect(await eventually { self.chosen(window) == ["浅色", "暖色"] } && center.mode == .light)
        window.selectNextKeyView(nil); #expect(focus() != "主题" && ringed() == "")                       // 整组只停一次
    }

    @Test func 点小样与名称一样_旁白也能选() async throws {
        let center = try make(), window = show(center)
        func click(_ point: CGPoint) {
            // 没上屏的窗口不分发鼠标，直接交给那一点上的视图。
            let place = CGPoint(x: point.x, y: window.frame.height - point.y), view = window.contentView!.hitTest(place)
            for (type, send) in [(.leftMouseDown, view?.mouseDown), (.leftMouseUp, view?.mouseUp)] as [(NSEvent.EventType, ((NSEvent) -> Void)?)] {
                send?(NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
        }
        let cool = try radio("冷色", window).frame, warm = try radio("暖色", window).frame
        restoring { click(CGPoint(x: cool.midX, y: cool.minY + 18)) }; #expect(center.theme.id == "cool")
        restoring { click(CGPoint(x: warm.midX, y: warm.maxY - 5)) }; #expect(center.theme.id == "warm")
        restoring { click(CGPoint(x: warm.maxX + 5, y: warm.midY)) }; #expect(center.theme.id == "warm")   // 两张之间
        func press(_ name: String) throws {
            let node = try radio(name, window).object, press = Selector(("accessibilityPerformPress"))
            _ = restoring { unsafeBitCast(node.method(for: press), to: (@convention(c) (NSObject, Selector) -> Bool).self)(node, press) }
        }
        try press("默认"); #expect(center.theme.id == "default")
        try press("深色"); #expect(center.mode == .dark)
        #expect(await eventually { self.chosen(window) == ["深色", "默认"] })
        let theme = try #require(nodes(window).first { $0.role == "AXRadioGroup" && $0.label == "主题" })
        #expect(theme.value as? String == "默认")
    }

    @Test func 旁白里每一格都是可用的_按位置能查到那张小样() throws {
        let window = show(try make())
        func find(_ x: CGFloat, _ y: CGFloat) -> NSObject? { window.accessibilityHitTest(window.convertPoint(toScreen: CGPoint(x: x, y: window.frame.height - y))) as? NSObject }
        for name in AppearanceMode.allCases.map(\.title) + Theme.all.map(\.name) {
            #expect(try radio(name, window).object.value(forKey: "accessibilityEnabled") as? Bool == true, "\(name)")
        }
        for name in Theme.all.map(\.name) {
            let node = try radio(name, window)
            #expect(find(node.frame.midX, node.frame.minY + 18) === node.object && find(node.frame.midX, node.frame.maxY - 5) === node.object, "\(name)")
        }
        let group = try #require(nodes(window).first { $0.role == "AXRadioGroup" && $0.label == "主题" }), warm = try radio("暖色", window).frame
        #expect(find(warm.maxX + 5, warm.midY) === group.object)                                       // 两张之间
    }

    @Test func 查找能到这两行() throws {
        let center = try make(), model = SidebarModel { [GeneralPage.entry(center)] }
        model.open(nil); #expect(model.current?.id == "general" && model.current?.title == "通用")
        for (query, row) in [("外观", "外观"), ("深色", "外观"), ("浅色", "外观"), ("主题", "主题")] {
            model.query = query
            #expect(model.rows.map(\.title) == ["通用", row] && model.mark != nil, "\(query)")
        }
    }

    @Test func 只有一套主题时没有主题这一行() throws {
        let center = try make(themes: [Theme.all[0]]), labels = nodes(show(center)).flatMap { [$0.label, $0.value as? String ?? ""] }
        #expect(labels.contains("外观") && !labels.contains("主题") && !labels.contains("默认"))
        #expect(GeneralPage.entry(center).components.map(\.title) == ["外观"])
    }
}

/// 要真的菜单栏与真的键盘，只在用户离开时跑。
@MainActor @Suite(.serialized, .ownsScreen) struct 外观上屏 {
    @Test func 外观读不出来时菜单栏图标不亮三角() throws {
        let defaults = UserDefaults.fresh
        defaults.set(Data("坏的".utf8), forKey: "preferences.host.appearance")
        let app = Composition(shell: RecordingShell(), defaults: defaults, permissions: NoPermissions(), registrations: [], plugins: [])
        #expect(app.appearance.mode == .system && app.vault.damaged == ["host.appearance"])
        let menu = app.makeStatusMenu(); defer { menu.remove() }
        #expect(menu.item.button?.image?.isTemplate == true)
    }

    /// 应用的外观用替身，不真的换。
    @Test func 设置窗里从侧栏按Tab走到两行_左右键换选() async throws {
        let desk = Desk(), center = AppearanceCenter(preferences: PreferenceVault(defaults: .fresh).preferences("host.appearance", version: 1), system: desk.system)
        let settings = PopdoSettingsWindow(focus: FakeDesk().focus, autosaveName: "") { [GeneralPage.entry(center)] }
        settings.present()
        let window = try #require(settings.window); defer { window.close() }
        try #require(await eventually { window.isKeyWindow && window.firstResponder is NSTableView })
        #expect((window.firstResponder as? NSView)?.nextValidKeyView?.accessibilityLabel() == "外观")   // 窗口一出来次序就在，紧接着按的第一下也有反应
        func focus() -> String { (window.firstResponder as? NSControl)?.accessibilityLabel() ?? "" }
        press(48, "\t", in: window); #expect(await eventually { focus() == "外观" })
        restoring { press(124, "\u{F703}", [.function, .numericPad], in: window) }; #expect(center.mode == .light)
        // 铺开途中与铺完以后，焦点都留在这一行，接着按仍然有用。
        let container = try #require(window.contentView as? RevealContainer)
        container.conditions.reducesMotion = { false }; container.conditions.now = { 0 }       // 不看这台电脑的设置与快慢
        restoring { press(124, "\u{F703}", [.function, .numericPad], in: window) }
        #expect(center.mode == .dark && container.cover != nil && focus() == "外观")
        restoring { press(123, "\u{F702}", [.function, .numericPad], in: window) }
        #expect(center.mode == .light && container.cover != nil && focus() == "外观")
        #expect(await eventually { container.cover == nil } && focus() == "外观")
        press(48, "\t", in: window); #expect(await eventually { focus() == "主题" })
        restoring { press(124, "\u{F703}", [.function, .numericPad], in: window) }; #expect(center.theme.id == "warm")
        #expect(container.cover != nil && focus() == "主题")
        #expect(await eventually { container.cover == nil } && focus() == "主题")
    }
}
