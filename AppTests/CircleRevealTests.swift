import AppKit
import Combine
import Contracts
@_spi(Appearance) import Look
import PluginRuntime
@testable import Popdo
import SwiftUI
import Testing

/// 当前样子全应用只有一份，别的套件同时在跑：改到还原之间不许挂起。
@MainActor private func restoring<T>(_ body: @MainActor () throws -> T) rethrows -> T {
    let look = LookState.current
    defer { LookState.apply(look) }
    return try body()
}
private struct Sheet: View { var body: some View { Rectangle().fill(.page) } }
/// 从不上屏的窗口装着正式的容器，换外观只换这一扇。圆停在哪一刻由测试定，不等真的时间。
@MainActor private final class Room {
    let window: NSWindow, container: RevealContainer, center: AppearanceCenter
    private let folder = temporaryFolder()
    isolated deinit { try? FileManager.default.removeItem(at: folder) }
    /// 选的那一格，坐标不翻转；中心在容器的 (300, 60)。
    let spot = NSView(frame: CGRect(x: 280, y: 40, width: 40, height: 40))
    private let isSystemDark: Bool
    var reducesMotion = false, pixels: CGFloat?, seconds = 0.0, hasPicture = true, shots = 0
    /// 每次设给应用的外观；空写成「跟随」。
    private(set) var set: [String] = []

    init(_ window: NSWindow? = nil, isSystemDark: Bool = false) throws {
        self.isSystemDark = isSystemDark
        let window = window ?? UnseenWindow(RevealContainer(NSHostingView(rootView: Sheet())), size: CGSize(width: 400, height: 300))
        self.window = window
        container = try #require(window.contentView as? RevealContainer)
        container.addSubview(spot)
        window.appearance = NSAppearance(named: isSystemDark ? .darkAqua : .aqua)
        var system = AppearanceSystem()
        weak var room: Room?
        system.windows = { [window] }
        system.setAppearance = { room?.set.append($0?.name.rawValue ?? "跟随"); window.appearance = room?.appearance($0) }
        system.appearance = { window.effectiveAppearance }
        system.appearanceChanges = { Empty().eraseToAnyPublisher() }
        system.increasesContrast = { false }; system.reducesTransparency = { false }; system.notifications = NotificationCenter()
        center = AppearanceCenter(preferences: PreferenceVault(defaults: UserDefaults(suiteName: folder.appending(path: "defaults").path)!).preferences("host.appearance", version: 1), system: system)
        room = self
        let real = RevealConditions()
        var clock = 0.0
        container.conditions.isShown = { _ in true }
        container.conditions.reducesMotion = { [unowned self] in reducesMotion }
        container.conditions.pixels = { [unowned self] in pixels ?? real.pixels($0) }
        container.conditions.picture = { [unowned self] in shots += 1; clock += seconds; return hasPicture ? real.picture($0) : nil }
        container.conditions.now = { clock }
        container.layoutSubtreeIfNeeded()
    }
    private func appearance(_ given: NSAppearance?) -> NSAppearance? { given ?? NSAppearance(named: isSystemDark ? .darkAqua : .aqua) }

    var origin: AppearanceOrigin { AppearanceOrigin(view: spot, point: CGPoint(x: 20, y: 20)) }
    func choose(_ mode: AppearanceMode) { center.choose(mode, from: origin) }
    var cover: RevealCover? { container.cover }
    var covers: Int { container.subviews.count { $0 is RevealCover } }

    /// 停在圆出现后的这一刻。提交过，动画才有开始的时间。
    func stop(at time: TimeInterval) throws {
        CATransaction.flush()
        let hole = try #require(cover).hole, start = try #require(hole.animation(forKey: "reveal")).beginTime
        try #require(start > 0)
        hole.speed = 0; hole.timeOffset = start + time
    }
    /// 正在显示的圆，用旧画面自己的坐标。
    func circle() throws -> CGRect {
        var starts = 0, points: [CGPoint] = []
        let hole = try #require(cover).hole, path = try #require(hole.presentation()?.path)
        path.applyWithBlock {
            if $0.pointee.type == .moveToPoint { starts += 1 }
            if starts == 2, $0.pointee.type == .moveToPoint { points.append($0.pointee.points[0]) }
            if starts == 2, $0.pointee.type == .addCurveToPoint { points.append($0.pointee.points[2]) }
        }
        let xs = points.map(\.x), ys = points.map(\.y)
        try #require(!points.isEmpty)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
    func picture() throws -> CGImage { container.layoutSubtreeIfNeeded(); return try #require(RevealConditions().picture(container)) }
    /// 点以左上角为原点。图用屏幕的色域，换算回来每个分量可能差一点。
    func colors(_ points: CGPoint...) throws -> [Page?] {
        let image = try picture(), scale = CGFloat(image.width) / container.bounds.width
        return points.map { point in
            let rgba = pixel(image, Int(point.x * scale), Int(point.y * scale)).prefix(3).map(Int.init)
            return Page.allCases.first { zip([$0.rawValue >> 16, $0.rawValue >> 8 & 0xFF, $0.rawValue & 0xFF], rgba).allSatisfy { abs($0 - $1) <= 1 } }
        }
    }
}
/// 页面底：默认主题的浅、深，暖色的深。
private enum Page: Int, CaseIterable { case light = 0xFFFFFF, dark = 0x1F1F21, warmDark = 0x231F1A }
@MainActor private var warm: Theme { Theme.all.first { $0.id == "warm" }! }

/// 窗口都不上屏，动画停在指定的一刻再看。
@MainActor @Suite struct 圆形铺开 {
    @Test func 停在中间_圆里是新的_圆外是旧的_上下不颠倒() throws {
        let room = try Room()
        try restoring {
            #expect(try room.colors(CGPoint(x: 300, y: 60)) == [.light])
            room.choose(.dark)
            try room.stop(at: 0.1); room.cover?.freeze()
            let circle = try room.circle(), radius = circle.width / 2
            #expect(abs(circle.midX - 300) < 0.5 && abs(circle.midY - 60) < 0.5 && radius > 100 && radius < 170)
            #expect(try room.colors(CGPoint(x: 300, y: 60), CGPoint(x: 300 - radius + 3, y: 60), CGPoint(x: 300, y: 60 + radius - 3)) == [.dark, .dark, .dark])
            #expect(try room.colors(CGPoint(x: 300 - radius - 3, y: 60), CGPoint(x: 300, y: 60 + radius + 3), CGPoint(x: 300, y: 240), CGPoint(x: 2, y: 2)) == [.light, .light, .light, .light])
            room.container.finish()
            #expect(try room.colors(CGPoint(x: 2, y: 2), CGPoint(x: 300, y: 240)) == [.dark, .dark])
            // 深变浅、换主题也从小往大
            room.choose(.light); try room.stop(at: 0.05); room.cover?.freeze()
            #expect(try room.colors(CGPoint(x: 300, y: 60), CGPoint(x: 2, y: 298)) == [.light, .dark])
        }
    }

    @Test func 半径跟着时间线走_最后盖过四个窗角() throws {
        let room = try Room()
        try restoring {
            room.choose(.dark)
            let end = hypot(300.0, 240) + 2
            for (time, part) in [(0.05, 0.15), (0.1, 0.37), (0.15, 0.61)] {
                try room.stop(at: time)
                let now = try room.circle().width / 2 / end
                #expect(abs(now - part) <= 0.03, "\(time) 秒 \(now)")
            }
            try room.stop(at: 0.3699)
            #expect(abs(try room.circle().width / 2 - end) < 1)
            room.cover?.hole.removeAllAnimations()
            #expect(abs(try room.circle().width / 2 - end) < 0.1)
            #expect(try room.colors(.zero, CGPoint(x: 399, y: 0), CGPoint(x: 0, y: 299), CGPoint(x: 399, y: 299)) == Array(repeating: Page.dark, count: 4))
        }
    }

    private func segments(in view: NSView) -> NSSegmentedControl? { view as? NSSegmentedControl ?? view.subviews.lazy.compactMap(segments).first }
    @Test func 按键盘选与按鼠标选_圆从同一处出来() throws {
        func circle(_ pick: (NSSegmentedControl) -> Void) throws -> CGRect {
            let blank = RevealContainer(NSView()), window = UnseenWindow(blank, size: CGSize(width: 636, height: 260)), room = try Room(window)
            let page = NSHostingView(rootView: GeneralPage(appearance: room.center).background(.page))
            page.frame = blank.bounds; blank.addSubview(page); blank.layoutSubtreeIfNeeded()
            let segments = try #require(segments(in: blank))
            return try restoring {
                room.choose(.light); #expect(room.cover == nil)            // 本来就是浅色
                blank.layoutSubtreeIfNeeded()
                pick(segments)
                #expect(room.center.mode == .dark)
                try room.stop(at: 0.1)
                let circle = try room.circle(), last = segments.convert(segments.bounds, to: blank)
                #expect(abs(circle.midX - (last.maxX - last.width / 6)) < 0.5 && abs(circle.midY - last.midY) < 0.5)
                return circle
            }
        }
        let mouse = try circle { $0.selectedSegment = 2; $0.sendAction($0.action, to: $0.target) }
        let keyboard = try circle {
            $0.selectedSegment = 1
            $0.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0, windowNumber: 0, context: nil,
                                              characters: "\u{F703}", charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: 124)!)
        }
        #expect(mouse == keyboard)
    }

    @Test func 途中再点_连着旧圆一起拍_只有一张_停在最后选的样子上() async throws {
        let room = try Room()
        try restoring {
            room.choose(.dark); try room.stop(at: 0.1)
            let first = try room.circle(), old = room.cover
            room.center.choose(warm, from: AppearanceOrigin(view: room.spot, point: CGPoint(x: -240, y: -200)))   // 容器的 (40, 280)
            #expect(room.covers == 1 && room.cover !== old && old?.superview == nil)
            try room.stop(at: 0.05); room.cover?.freeze()
            #expect(try room.circle().width / 2 < 100)
            // 新圆里、旧圆里、两个圆外面
            #expect(try room.colors(CGPoint(x: 40, y: 280), CGPoint(x: first.minX + 4, y: 60), CGPoint(x: first.minX - 4, y: 60)) == [.warmDark, .dark, .light])
            for mode in [AppearanceMode.light, .dark, .light, .dark] { room.choose(mode); #expect(room.covers == 1) }
            room.container.finish(); room.container.finish()
            #expect(room.covers == 0 && room.center.mode == .dark && room.center.theme == warm)
            #expect(try room.colors(CGPoint(x: 2, y: 2), CGPoint(x: 300, y: 60)) == [.warmDark, .warmDark])
        }
        #expect(await eventually { room.covers == 0 })
    }

    /// 第一次切换占着主线程时，第二下已经在排队：那时第一个圆还没在屏幕上出现过。
    @Test func 圆还没出现就又选了_圆外仍是最初的样子() throws {
        let room = try Room()
        try restoring {
            room.choose(.dark)
            room.center.choose(warm, from: AppearanceOrigin(view: room.spot, point: CGPoint(x: -240, y: -200)))   // 容器的 (40, 280)
            #expect(room.covers == 1)
            try room.stop(at: 0.05); room.cover?.freeze()
            #expect(try room.circle().width / 2 < 100)
            #expect(try room.colors(CGPoint(x: 40, y: 280), CGPoint(x: 300, y: 60), CGPoint(x: 300, y: 240), CGPoint(x: 2, y: 2)) == [.warmDark, .light, .light, .light])
        }
    }

    enum Trouble: CaseIterable { case reducesMotion, noPicture, slow, large, empty, hidden }
    @Test(arguments: Trouble.allCases) func 不成就直接换(_ trouble: Trouble) throws {
        let room = try Room()
        func set(_ on: Bool) {
            switch trouble {
            case .reducesMotion: room.reducesMotion = on
            case .noPicture: room.hasPicture = !on
            case .slow: room.seconds = on ? 0.26 : 0.25
            case .large: room.pixels = on ? 4_000_001 : 4_000_000
            case .empty: room.pixels = on ? 0 : 1
            case .hidden: room.container.conditions.isShown = { _ in !on }
            }
        }
        try restoring { () throws in
            set(true); room.choose(.dark)
            #expect(room.covers == 0 && room.set.count == 1 && room.center.mode == .dark)
            #expect(room.shots == ([.noPicture, .slow].contains(trouble) ? 1 : 0))
            #expect(try room.colors(CGPoint(x: 2, y: 2)) == [.dark])
            set(false); room.choose(.light); #expect(room.covers == 1)       // 只影响那一次
            set(true); room.choose(.dark); #expect(room.covers == 0)         // 途中也一样，不留下停住的旧圆
            #expect(try room.colors(CGPoint(x: 2, y: 2)) == [.dark])
        }
    }
    @Test func 窗口没显示时直接换_用真的条件() throws {
        let room = try Room()
        room.container.conditions.isShown = RevealConditions().isShown
        restoring { room.choose(.dark) }
        #expect(room.covers == 0 && room.shots == 0)
        #expect(RevealConditions().pixels(room.container) == 400 * 300 * pow(room.window.backingScaleFactor, 2))
    }

    @Test func 看起来不变就不铺开_照样设给应用() throws {
        let light = NSAppearance.Name.aqua.rawValue, dark = NSAppearance.Name.darkAqua.rawValue
        let room = try Room(isSystemDark: true)
        restoring {
            room.choose(.dark); #expect(room.covers == 0 && room.set == [dark])
            room.choose(.system); #expect(room.covers == 0 && room.set == [dark, "跟随", dark, "跟随"] && room.center.mode == .system)   // 看一眼、放回，再设
            room.choose(.system); #expect(room.covers == 0 && room.set.count == 5 && room.shots == 0)                                    // 已在跟随，不用看
            room.choose(.light); #expect(room.covers == 1 && room.set.last == light)
            room.container.finish()
            room.choose(.system); #expect(room.covers == 1 && Array(room.set.suffix(3)) == ["跟随", light, "跟随"])                       // 系统是深色，会变
            room.container.finish()
            room.center.choose(warm, from: room.origin); #expect(room.covers == 1)
            room.container.finish()
            room.center.choose(warm, from: room.origin); #expect(room.covers == 0)
        }
    }

    @Test func 窗口变了就移走_关窗当场移走() throws {
        let room = try Room(), changes = [NSWindow.didChangeScreenNotification, NSWindow.didChangeBackingPropertiesNotification, NSWindow.willStartLiveResizeNotification,
                                          NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification, NSWindow.willMiniaturizeNotification]
        restoring {
            var isDark = false
            @MainActor func reveal() { isDark.toggle(); room.choose(isDark ? .dark : .light); #expect(room.covers == 1) }
            for name in changes {
                reveal(); NotificationCenter.default.post(name: name, object: room.window); #expect(room.covers == 0, "\(name.rawValue)")
            }
            reveal(); room.window.setContentSize(CGSize(width: 420, height: 300)); #expect(room.covers == 0)
            reveal(); room.window.close(); #expect(room.covers == 0)
            reveal(); room.window.contentView = nil; #expect(room.covers == 0)
        }
    }

    @Test func 铺完自己移走_回调没来也移走() async throws {
        let room = try Room(), stuck = try Room()
        room.container.conditions.limit = 60                                 // 这一张只能靠动画的回调
        restoring {
            room.choose(.dark); stuck.choose(.dark)
            stuck.cover?.hole.speed = 0                                      // 永远铺不完
        }
        #expect(room.covers == 1 && stuck.covers == 1)
        #expect(await eventually { room.covers == 0 } && room.cover == nil)
        #expect(await eventually { stuck.covers == 0 } && stuck.cover == nil)
    }

    @Test func 焦点不变_点击落到下面_旁白里没有() throws {
        let room = try Room(), field = NSTextField(frame: CGRect(x: 20, y: 100, width: 120, height: 24))
        room.container.addSubview(field)
        try #require(room.window.makeFirstResponder(field))
        let focused = room.window.firstResponder, inside = field.convert(CGPoint(x: 60, y: 12), to: nil)
        func hit() -> NSView? { room.window.contentView?.hitTest(inside) }
        func children(_ element: Any) -> [NSObject] { ((element as? NSAccessibilityProtocol)?.accessibilityChildren() ?? []).compactMap { $0 as? NSObject } }
        let below = hit(), before = children(room.container)
        try #require(below?.isDescendant(of: field) == true && focused !== room.window && !before.isEmpty)
        restoring { room.choose(.dark) }
        let cover = try #require(room.cover)
        #expect(room.container.subviews.last === cover && hit() === below && room.window.firstResponder === focused)
        #expect(!cover.acceptsFirstResponder && !cover.canBecomeKeyView && !cover.isAccessibilityElement())
        #expect(!children(room.container).contains(cover) && children(room.container).count == before.count)
        let place = room.window.convertPoint(toScreen: inside)
        #expect(!((room.window.accessibilityHitTest(place) as? NSObject) === cover))
        room.container.finish()
        #expect(room.window.firstResponder === focused)
    }

    // MARK: 设置窗

    @Test func 设置窗装在容器里_尺寸与焦点照旧() throws {
        var isPresented = false
        let settings = PopdoSettingsWindow(focus: FakeDesk().focus, autosaveName: "", onPresented: { isPresented = $0 }) {
            [SidebarEntry("a", "甲", symbol: "gear", section: .general) { Text("甲") }, SidebarEntry("b", "乙", symbol: "gear", section: .general) { Text("乙") }]
        }
        settings.model.open(nil); defer { settings.model.close() }
        let window = settings.make(), container = try #require(window.contentView as? RevealContainer); defer { window.contentView = nil }
        container.layoutSubtreeIfNeeded()
        #expect(window.frame.size == CGSize(width: 820, height: 560) && container.frame.size == window.frame.size && container.subviews.map(\.frame) == [container.bounds])
        #expect(window.contentMinSize == CGSize(width: 640, height: 420) && window.title == "甲" && window.titleVisibility == .hidden)
        #expect(window.initialFirstResponder === container.subviews[0] && !window.isVisible && !isPresented)
        window.setContentSize(CGSize(width: 640, height: 420)); container.layoutSubtreeIfNeeded()
        #expect(container.subviews[0].frame.size == CGSize(width: 640, height: 420) && window.contentMinSize == CGSize(width: 640, height: 420))
        let find = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                    characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3)!
        #expect(container.performKeyEquivalent(with: find))
    }

    /// 打开时一建好窗口就要焦点，那时还没轮到系统来画。
    @Test(arguments: [false, true]) func 设置窗刚建好就要焦点_不丢(_ isFinding: Bool) async throws {
        let settings = PopdoSettingsWindow(focus: FakeDesk().focus, autosaveName: "") { [SidebarEntry("a", "甲", symbol: "gear", section: .general) { Text("甲") }] }
        let window = settings.prepare(); defer { settings.model.close(); window.contentView = nil }
        if isFinding { settings.model.find() } else { settings.model.focusList() }
        func isThere() -> Bool {
            if isFinding { return ((window.firstResponder as? NSTextView)?.delegate as? NSTextField)?.accessibilityLabel() == "查找" }
            return (window.firstResponder as? NSTableView)?.selectedRow == 0
        }
        #expect(await eventually(isThere), "\(String(describing: window.firstResponder))")
        #expect(!window.isVisible)
    }

    /// 窗口一显示就算 Tab 的次序，页面要在那之前摆好：晚了的话，从列表按 Tab 会绕回查找框。
    @Test func 设置窗一备好_从列表按Tab就进内容区() throws {
        let settings = PopdoSettingsWindow(focus: FakeDesk().focus, autosaveName: "") { [SidebarEntry("a", "甲", symbol: "gear", section: .general) { TextField("页内", text: .constant("")) }] }
        for time in ["第一次", "关掉再开"] {
            let window = settings.prepare(); defer { settings.model.close() }
            window.recalculateKeyViewLoop()
            func list(_ view: NSView) -> NSTableView? { view as? NSTableView ?? view.subviews.lazy.compactMap(list).first }
            let next = try #require(window.contentView.flatMap(list)).nextValidKeyView
            #expect((next as? NSTextField)?.placeholderString == "页内", "\(time) \(String(describing: next))")
        }
        settings.window?.contentView = nil
    }

    @Test func 设置窗换过页后_从列表按Tab仍进内容区() async throws {
        let settings = PopdoSettingsWindow(focus: FakeDesk().focus, autosaveName: "") {
            ["甲", "乙"].map { name in SidebarEntry(name, name, symbol: "gear", section: .general) { TextField(name, text: .constant("")) } }
        }
        let window = settings.prepare(); defer { settings.model.close(); window.contentView = nil }
        for page in ["甲", "乙", "甲"] {
            settings.model.select(.page(page)); settings.model.focusList()
            func field(_ view: NSView) -> NSView? { (view as? NSTextField)?.placeholderString == page ? view : view.subviews.lazy.compactMap(field).first }
            try #require(await eventually { window.firstResponder is NSTableView && window.contentView.flatMap(field) != nil })
            window.selectNextKeyView(nil)                                                        // 列表收到 Tab 时走的就是它
            #expect(((window.firstResponder as? NSTextView)?.delegate as? NSTextField)?.placeholderString == page, "\(String(describing: window.firstResponder))")
        }
    }

    /// 列表刚接到焦点时，SwiftUI 还没记下焦点在哪，Esc 没人接，会一直传到窗口。
    @Test func 设置窗里焦点刚进列表就按Esc_也管用_一次只清一样() async throws {
        let settings = PopdoSettingsWindow(focus: FakeDesk().focus, autosaveName: "") {
            ["甲", "乙"].map { name in SidebarEntry(name, name, symbol: "gear", section: .feature) { List { Text("页内") } } }
        }
        let window = settings.prepare(), model = settings.model; defer { model.close(); window.contentView = nil }
        func find(_ view: NSView, _ isIt: @escaping (NSView) -> Bool) -> NSView? { isIt(view) ? view : view.subviews.lazy.compactMap { find($0, isIt) }.first }
        let content = try #require(window.contentView), list = try #require(find(content) { $0 is NSTableView })
        let other = try #require(find(content) { $0 is NSTableView && $0 !== list })
        func escape() {
            window.firstResponder?.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                                  characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!)
        }
        func set() { model.query = "甲"; model.filter = .enabled }
        set(); try #require(window.makeFirstResponder(list)); escape()
        #expect(model.query.isEmpty && model.filter == .enabled)
        // 过一会儿，由 SwiftUI 接：窗口不能再接一遍。
        set(); model.focusList(); try await Task.sleep(for: .milliseconds(100)); escape()
        #expect(model.query.isEmpty && model.filter == .enabled)
        escape(); #expect(model.filter == .all)
        // 焦点在页里的列表时，Esc 不归侧栏。
        set(); try #require(window.makeFirstResponder(other)); try await Task.sleep(for: .milliseconds(100)); escape()
        #expect(model.query == "甲" && model.filter == .enabled)
    }

    @Test func 真的设置窗里铺开() throws {
        var center: AppearanceCenter?
        let settings = PopdoSettingsWindow(focus: FakeDesk().focus, autosaveName: "") { center.map { [GeneralPage.entry($0)] } ?? [] }
        // 等上屏才真的建的窗口里动画不走，搬到已经建好的窗口里看。
        let made = settings.make(), content = try #require(made.contentView); made.contentView = nil
        let window = UnseenWindow(content, size: content.frame.size), room = try Room(window); defer { window.contentView = nil }
        center = room.center
        settings.model.open(nil); defer { settings.model.close() }
        content.layoutSubtreeIfNeeded()
        try restoring {
            room.choose(.dark); try room.stop(at: 0.1); room.cover?.freeze()
            let circle = try room.circle()
            #expect(try room.colors(CGPoint(x: circle.midX, y: circle.minY + circle.height - 4), CGPoint(x: 800, y: 540)) == [.dark, .light])
        }
    }

    @Test func 真的设置窗里_盖上与移走时焦点都不动_按键换选后仍在那一行() async throws {
        var center: AppearanceCenter?
        let settings = PopdoSettingsWindow(focus: FakeDesk().focus, autosaveName: "") { center.map { [GeneralPage.entry($0)] } ?? [] }
        let made = settings.make(), content = try #require(made.contentView); made.contentView = nil
        let window = UnseenWindow(content, size: content.frame.size), room = try Room(window); defer { window.contentView = nil }
        center = room.center
        settings.model.open(nil); defer { settings.model.close() }
        content.layoutSubtreeIfNeeded()
        func find(_ view: NSView, _ isIt: @escaping (NSView) -> Bool) -> NSView? { isIt(view) ? view : view.subviews.lazy.compactMap { find($0, isIt) }.first }
        func right(_ view: NSView) {
            view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0, windowNumber: 0, context: nil,
                                                characters: "\u{F703}", charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: 124)!)
        }
        let list = try #require(find(content) { $0 is NSTableView }), mode = try #require(segments(in: content))
        let theme = try #require(find(content) { $0 is NSControl && $0.accessibilityLabel() == "主题" })
        restoring { room.choose(.light) }
        for (view, change) in [(list, { room.choose(.dark) }), (list, { room.choose(.light) }), (mode, { right(mode) }), (theme, { right(theme) })] as [(NSView, () -> Void)] {
            try #require(window.makeFirstResponder(view))
            restoring { change() }
            #expect(room.covers == 1 && window.firstResponder === view)
            #expect(await eventually { room.covers == 0 } && window.firstResponder === view)      // 自己铺完移走
        }
        #expect(room.center.mode == .dark && room.center.theme == warm)
    }
}
