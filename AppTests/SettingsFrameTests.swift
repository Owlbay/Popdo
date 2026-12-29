import AppKit
import Contracts
@testable import Popdo
import SwiftUI
import Testing

/// 假页面的状态，像真实模型一样可观察；同时记下页面上各块的位置和被点的次数。
@MainActor @Observable private final class Pages {
    var off: Set<String> = ["剪贴板"]
    var running: Set<String> = ["OCR"]
    var attention: Set<String> = ["剪贴板", "OCR"]
    var isRecovering = false
    @ObservationIgnored var frames: [String: CGRect] = [:]
    @ObservationIgnored var clicks = 0
    @ObservationIgnored var shown: [String] = []
    @ObservationIgnored var gone: [String] = []

    /// 与真实页面一样由外面拼。动作与组件的编号原文相同，也不能混。
    var entries: [SidebarEntry] {
        func feature(_ id: String, components: [SidebarEntry.Component] = []) -> SidebarEntry {
            SidebarEntry(id, id, symbol: "star", section: .feature, isDimmed: off.contains(id), isRunning: running.contains(id), needsAttention: attention.contains(id),
                         components: components) { FakePage(pages: self, title: id) }
        }
        let shot = SidebarEntry.Component(title: "截图组件", mark: ComponentID("demo.shot"), actions: [
            .init(title: "区域截图", aliases: ["框选"], mark: ActionID("demo.region")), .init(title: "窗口截图", mark: ActionID("demo.window")),
        ])
        let pin = SidebarEntry.Component(title: "贴图", mark: ComponentID("demo.pin"), actions: [.init(title: "从剪贴板钉住", aliases: ["钉图"], mark: ActionID("demo.pin"))])
        return [feature("截图", components: [shot, pin]),
                SidebarEntry("功能", "功能", symbol: "switch.2", section: .general, isListed: isRecovering) { FakePage(pages: self, title: "功能") },
                SidebarEntry("快捷键", "快捷键", symbol: "keyboard", section: .general) { FakePage(pages: self, title: "快捷键") },
                SidebarEntry("权限与数据", "权限与数据", symbol: "lock", section: .general) { FakePage(pages: self, title: "权限与数据") },
                feature("剪贴板"), feature("OCR")]
    }
}
private struct FakePage: View {
    let pages: Pages, title: String
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text("\(title)页"); Button("页头按钮") { pages.clicks += 1 }; TextField("页内输入", text: $text) }.frame(height: 60)
            ScrollView {
                VStack(spacing: 0) {
                    block("组件一") { row("区域截图"); row("窗口截图") }.searchMark(ComponentID("demo.shot"))
                    Color.clear.frame(height: 900)
                    block("贴图") { row("从剪贴板钉住").searchMark(ActionID("demo.pin")) }.searchMark(ComponentID("demo.pin"))
                    Color.clear.frame(height: 300)
                }
            }
        }
        .padding(.horizontal, 24)
        .onAppear { pages.shown.append(title) }.onDisappear { pages.gone.append(title) }
    }
    private func block(_ name: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(spacing: 0) { Text(name).frame(height: 44); rows() }.frame(maxWidth: .infinity).measured(name, pages)
    }
    private func row(_ name: String) -> some View { Text(name).frame(maxWidth: .infinity).frame(height: 34).measured("行 \(name)", pages) }
}
/// 菜单一打开就收起：它开着时测试停在那里不走。
@MainActor private final class MenuCloser: NSObject {
    private(set) var opened: String?
    @objc func began(_ note: Notification) {
        let menu = note.object as? NSMenu
        opened = menu?.title
        menu?.perform(#selector(NSMenu.cancelTracking), with: nil, afterDelay: 0, inModes: [.eventTracking])
    }
}
extension View {
    fileprivate func measured(_ name: String, _ pages: Pages) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { pages.frames[name] = $0 }
    }
}

/// 只看菜单的内容，不打开它。
@MainActor @Suite struct 筛选菜单 {
    @Test func 只有需要处理带图标_并且显示出来() throws {
        let marked = SidebarModel(entries: { [] }).filterMenu().items.filter { $0.image != nil }
        #expect(marked.map(\.title) == ["需要处理"])
        if #available(macOS 27, *) { #expect(marked.allSatisfy { $0.preferredImageVisibility == .visible }) }   // 否则系统会藏起图标
    }
    @Test func 编号是代号_菜单写的是名称_选了哪项就筛哪项() throws {
        #expect(SidebarModel.Filter.allCases.map(\.rawValue) == ["all", "enabled", "running", "attention"])
        let model = SidebarModel(entries: { [] })
        #expect(model.filterMenu().items.map(\.title) == ["全部", "已开启", "运行中", "需要处理"])
        for (index, filter) in SidebarModel.Filter.allCases.enumerated() {
            let item = model.filterMenu().items[index]
            _ = try #require(item.target).perform(item.action, with: item)
            #expect(model.filter == filter && model.filterMenu().items.map { $0.state == .on } == SidebarModel.Filter.allCases.map { $0 == filter })
        }
    }
}

@MainActor @Suite(.serialized, .ownsScreen) final class 设置框架 {
    private let pages = Pages(), desk = FakeDesk()
    private var presented: [Bool] = []
    private lazy var settings = PopdoSettingsWindow(focus: desk.focus, autosaveName: "", onPresented: { [unowned self] in presented.append($0) }) { [pages] in pages.entries }
    isolated deinit {}   // 见 `isReleasedOnMain`
    private var model: SidebarModel { settings.model }

    private func open(_ page: String? = nil) throws -> NSWindow { settings.present(page); return try #require(settings.window) }
    private var titles: [String] { model.rows.map(\.title) }

    // MARK: 旁白看到的

    /// SwiftUI 的节点只是 NSObject，表格的行又只认旧接口，两种都按选择器取。
    private func read(_ element: NSObject, _ name: String, _ old: NSAccessibility.Attribute) -> Any? {
        if element.responds(to: Selector(name)) { return element.perform(Selector(name))?.takeUnretainedValue() }
        let legacy = NSSelectorFromString("accessibilityAttributeValue:")
        return element.responds(to: legacy) ? element.perform(legacy, with: old.rawValue)?.takeUnretainedValue() : nil
    }
    private func names(_ element: NSObject, depth: Int = 0) -> [String] {
        guard depth < 40 else { return [] }
        return [read(element, "accessibilityLabel", .description), read(element, "accessibilityTitle", .title), read(element, "accessibilityValue", .value)].compactMap { $0 as? String }
            + (read(element, "accessibilityChildren", .children) as? [NSObject] ?? []).flatMap { names($0, depth: depth + 1) }
    }
    /// 像旁白那样按下侧栏或页面里叫这个名字的按钮。
    private func pressButton(_ name: String, in window: NSWindow) -> Bool {
        func find(_ element: NSObject, _ depth: Int) -> NSObject? {
            guard depth < 40 else { return nil }
            if read(element, "accessibilityRole", .role) as? String == NSAccessibility.Role.button.rawValue,
               [read(element, "accessibilityLabel", .description), read(element, "accessibilityTitle", .title)].contains(where: { $0 as? String == name }) { return element }
            return (read(element, "accessibilityChildren", .children) as? [NSObject] ?? []).lazy.compactMap { find($0, depth + 1) }.first
        }
        let press = Selector(("accessibilityPerformPress"))
        guard let button = find(window, 0), button.responds(to: press) else { return false }
        return unsafeBitCast(button.method(for: press), to: (@convention(c) (NSObject, Selector) -> Bool).self)(button, press)
    }
    /// 焦点在列表里，并且列表已经选中停着的那一行：下一次方向键从它开始走。
    private func isInList(_ window: NSWindow) -> Bool { (window.firstResponder as? NSTableView).map { $0.selectedRow >= 0 } ?? false }
    private func isInFind(_ window: NSWindow) -> Bool { ((window.firstResponder as? NSTextView)?.delegate as? NSTextField)?.accessibilityLabel() == "查找" }

    private func down(_ window: NSWindow) { press(125, "\u{F701}", in: window) }
    private func escape(_ window: NSWindow) { press(53, "\u{1B}", in: window) }

    // MARK: 窗口

    @Test func 窗口尺寸_标题_自动保存名() throws {
        #expect(PopdoSettingsWindow(focus: desk.focus, autosaveName: PopdoSettingsWindow.savedName, entries: { [] }).autosaveName == "popdoSettings")   // 换了名字才不会沿用旧窗口的尺寸
        let window = try open(); defer { window.close() }
        #expect(window.frame.size == CGSize(width: 820, height: 560))
        #expect(window.contentMinSize == CGSize(width: 640, height: 420))
        #expect(window.title == "快捷键" && window.titleVisibility == .hidden)
        #expect(window.contentView?.frame.size == window.frame.size)      // 侧栏通到窗口顶边
    }

    @Test func 打开关闭各通知一次_关掉后页面拆掉_焦点交还() async throws {
        let window = try open("OCR"); settings.present()
        #expect(presented == [true] && model.current?.id == "OCR")        // 不指定页就停在原处
        #expect(await eventually { self.pages.shown == ["OCR"] })
        window.close()
        #expect(presented == [true, false] && desk.given == [desk.a] && !desk.focus.isListening)
        #expect(await eventually { self.pages.gone == ["OCR"] })
        #expect(try open() === window && model.current?.id == "OCR" && presented == [true, false, true])
        window.close()
    }

    @Test func 页头在标题栏高度里也点得到() async throws {
        let window = try open(); defer { window.close() }
        #expect(await eventually { self.pages.shown.count == 1 })
        try await Task.sleep(for: .milliseconds(100))
        var point: CGPoint?
        for y in stride(from: 6.0, to: 30, by: 4) where point == nil {     // 标题栏那一段
            for x in stride(from: 240.0, to: 420, by: 6) where point == nil {
                let candidate = CGPoint(x: x, y: window.frame.height - y)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    NSApp.sendEvent(NSEvent.mouseEvent(with: type, location: candidate, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                }
                if pages.clicks > 0 { point = candidate }
            }
        }
        #expect(point != nil)
    }

    // MARK: 侧栏

    @Test func 分上下两段_没给的页不出现_关闭与需要处理有旁白() async throws {
        let window = try open(); defer { window.close() }
        #expect(titles == ["快捷键", "权限与数据", "截图", "剪贴板", "OCR"])       // 通用页在前，与给的次序无关
        #expect(model.rows.map(\.entry.section) == [.general, .general, .feature, .feature, .feature])
        #expect(await eventually { Set(self.names(window)).isSuperset(of: ["快捷键", "截图", "剪贴板，已关闭，需要处理", "OCR，需要处理"]) })
        pages.off = ["截图"]; pages.attention = []                         // 外面的状态变了，侧栏跟着变
        #expect(await eventually { Set(self.names(window)).isSuperset(of: ["截图，已关闭", "剪贴板", "OCR"]) })
    }

    @Test func 临时出现的页_打开时选中_关窗后消失() throws {
        let window = try open()
        #expect(!titles.contains("功能") && model.query.isEmpty)
        model.filter = .attention
        settings.present("功能")
        #expect(titles == ["功能", "快捷键", "权限与数据", "截图", "剪贴板", "OCR"] && model.selection == .page("功能"))
        model.select(.page("截图")); #expect(titles.contains("功能"))       // 换到别的页也还在
        settings.present("功能"); window.close()
        #expect(!titles.contains("功能") && model.current?.id == "快捷键")
        _ = try open(); #expect(!titles.contains("功能")); window.close()
        _ = try open(); pages.isRecovering = true
        #expect(titles.first == "功能" && model.current?.id == "快捷键")     // 该常驻时由外面说了算；正看着的页不会跳走
        window.close()
    }

    @Test(arguments: [true, false]) func 正看着的总页_常驻的条件解除后也不消失(opensDirectly: Bool) async throws {
        pages.isRecovering = true
        let window = try open(opensDirectly ? "功能" : nil)
        if !opensDirectly { model.select(.page("功能")) }                  // 从侧栏点进去的也一样
        #expect(await eventually { self.pages.shown.last == "功能" })
        pages.isRecovering = false
        #expect(titles.first == "功能" && model.current?.id == "功能" && model.selection == .page("功能"))
        try await Task.sleep(for: .milliseconds(100))
        #expect(!pages.gone.contains("功能") && window.title == "功能")
        settings.present("截图"); #expect(titles.first == "功能")           // 打开别的页也还在
        window.close(); #expect(!titles.contains("功能"))
    }

    @Test func 关掉的功能标题变淡() async throws {
        let window = try open(); defer { window.close() }
        window.appearance = NSAppearance(named: .aqua)
        try #require(await eventually { self.isInList(window) })
        let table = try #require(window.firstResponder as? NSTableView), view = try #require(window.contentView)
        /// 标题里最深的那一点有多亮。只看文字那一段，不含图标和三角。
        func ink(_ title: String) throws -> CGFloat {
            let index = try #require(titles.firstIndex(of: title)) + 1       // 上下段之间的分隔线也占一行
            let row = view.convert(table.rect(ofRow: index), from: table), image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / view.bounds.width
            let top = view.isFlipped ? row.minY : view.bounds.height - row.maxY
            var darkest: CGFloat = 1
            for x in Int(50 * scale)..<Int(100 * scale) { for y in Int((top + 6) * scale)..<Int((top + row.height - 6) * scale) {
                if let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) { darkest = min(darkest, color.redComponent) }
            } }
            return darkest
        }
        #expect(try ink("剪贴板") > ink("OCR") + 0.15)
        pages.off = ["OCR"]
        #expect(await eventually { (try? ink("OCR") > ink("剪贴板") + 0.15) == true })
    }

    // MARK: 筛选

    @Test func 筛选按功能计数_选中后隐藏上段_清除后复原() async throws {
        let window = try open("截图"); defer { window.close() }
        let all = titles, menu = model.filterMenu()
        #expect(menu.items.map(\.title) == ["全部", "已开启", "运行中", "需要处理"] && menu.items.map { $0.badge?.itemCount } == [nil, 2, 1, 2])
        #expect(menu.items.map(\.state) == [.on, .off, .off, .off])
        menu.performActionForItem(at: 3)
        #expect(model.filter == .attention && titles == ["剪贴板", "OCR"] && model.filterMenu().items.map(\.state) == [.off, .off, .off, .on])
        #expect(model.current?.id == "截图" && model.selection == nil)      // 正看着的页不会被换掉
        #expect(await eventually { Set(self.names(window)).isSuperset(of: ["取消筛选：需要处理", "筛选：需要处理"]) }, "\(names(window))")
        #expect(pressButton("取消筛选：需要处理", in: window) && model.filter == .all && titles == all)
        model.filter = .enabled; #expect(titles == ["截图", "OCR"] && model.selection == .page("截图"))
        model.filter = .running; #expect(titles == ["OCR"])
        model.filter = .all; #expect(titles == all)
    }

    // MARK: 查找

    @Test func 查找按功能_组件_动作列出() {
        for (query, expected) in [
            ("钉图", ["截图", "贴图", "从剪贴板钉住"]),                       // 动作的别名命中，它的组件也算
            ("框选", ["截图", "截图组件", "区域截图"]), ("窗口截图", ["截图", "窗口截图"]), ("ckjt", ["截图", "窗口截图"]),
            ("截图", ["截图", "截图组件", "区域截图", "窗口截图"]), ("快捷", ["快捷键"]), ("  ", ["快捷键", "权限与数据", "截图", "剪贴板", "OCR"]), ("没有", []),
        ] { model.query = query; #expect(titles == expected, "\(query)") }
        model.query = "剪贴板"; #expect(titles == ["截图", "从剪贴板钉住", "剪贴板"])
        model.filter = .attention; #expect(titles == ["剪贴板"])            // 筛选仍然有效
    }

    @Test func 命中动作标出那一行_命中组件标出整块_并滚到看得见() async throws {
        let window = try open("快捷键"); defer { window.close() }
        window.appearance = NSAppearance(named: .aqua)
        /// 这一块的上边是不是描了线，且整块露在窗口里。不看左右两边：行的左右边与它所在的块重合。
        func isMarked(_ name: String) -> Bool {
            guard let frame = pages.frames[name], let view = window.contentView, view.bounds.contains(frame), let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
            view.cacheDisplay(in: view.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / view.bounds.width
            func color(_ y: CGFloat) -> NSColor? { image.colorAt(x: Int((frame.minX + 40) * scale), y: Int(y * scale))?.usingColorSpace(.sRGB) }
            guard let edge = color(frame.minY + 1), let inside = color(frame.minY + 6) else { return false }
            return abs(edge.redComponent - inside.redComponent) + abs(edge.greenComponent - inside.greenComponent) + abs(edge.blueComponent - inside.blueComponent) > 0.3
        }
        model.query = "钉图"
        #expect(model.current?.id == "快捷键" && model.mark == nil)         // 只是输入，不换页
        model.select(model.rows[2].id)
        #expect(model.current?.id == "截图" && model.mark == AnyHashable(ActionID("demo.pin")))
        #expect(await eventually { isMarked("行 从剪贴板钉住") } && !isMarked("贴图"))
        model.select(model.rows[1].id)
        #expect(model.mark == AnyHashable(ComponentID("demo.pin")))
        #expect(await eventually { isMarked("贴图") } && !isMarked("行 从剪贴板钉住"))
        model.select(model.rows[0].id)
        #expect(model.mark == AnyHashable(ComponentID("demo.pin")))         // 选中功能那一行，标第一个命中的
        model.query = "截图"; #expect(model.mark == nil && model.selection == .page("截图"))
        model.query = "钉图"; model.select(model.rows[2].id); model.query = ""
        #expect(model.mark == nil && model.selection == .page("截图"))
        #expect(await eventually { !isMarked("行 从剪贴板钉住") && !isMarked("贴图") })
    }

    @Test func 没有结果时有文字和清除入口() async throws {
        let window = try open(); defer { window.close() }
        model.query = "没有这个"; model.filter = .running
        #expect(await eventually { Set(self.names(window)).isSuperset(of: ["没有结果", "清除"]) })
        #expect(pressButton("清除", in: window) && model.query.isEmpty && model.filter == .all && titles.count == 5)
        #expect(await eventually { !self.names(window).contains("没有结果") && self.isInList(window) })
        down(window); #expect(await eventually { self.model.selection == .page("权限与数据") })

        model.find(); try #require(await eventually { self.isInFind(window) })   // 从查找框里筛空的，清除后也回到列表
        window.firstResponder?.tryToPerform(#selector(NSText.insertText(_:)), with: "没有")
        try #require(await eventually { self.names(window).contains("没有结果") })
        down(window); #expect(isInFind(window))                            // 没有可进的列表，留在查找框
        #expect(pressButton("清除", in: window))
        #expect(await eventually { self.isInList(window) })
        down(window); #expect(await eventually { self.model.selection == .page("截图") })
    }

    @Test func 焦点在列表时筛空了_Esc能恢复_方向键接着能用() async throws {
        let window = try open(); defer { window.close() }
        try #require(await eventually { window.isKeyWindow && self.isInList(window) })
        for (isEmptiedOutside, next) in [(false, "权限与数据"), (true, "截图")] {
            if isEmptiedOutside {                                          // 停在「运行中」时，最后一个也停了
                pages.running = ["OCR"]; model.filter = .running
                #expect(await eventually { self.names(window).contains("OCR，需要处理") && !self.names(window).contains("截图") })
                pages.running = []
            } else { pages.running = []; model.filter = .running }
            try #require(await eventually { self.names(window).contains("没有结果") })
            escape(window)
            #expect(await eventually { self.model.filter == .all && self.isInList(window) }, "\(String(describing: window.firstResponder))")
            down(window); #expect(await eventually { self.model.selection == .page(next) })
        }
    }

    @Test func 输入法组词时外面的状态变了_组词不丢() async throws {
        let window = try open(); defer { window.close() }
        model.find(); try #require(await eventually { self.isInFind(window) })
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.setMarkedText("ding", selectedRange: NSRange(location: 4, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        pages.off = ["截图"]
        #expect(await eventually { self.names(window).contains("截图，已关闭") })
        #expect(editor.hasMarkedText() && editor.string == "ding")
        editor.insertText("钉", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(await eventually { self.model.query == "钉" } && editor.string == "钉" && !editor.hasMarkedText())
        model.clear(); #expect(await eventually { editor.string.isEmpty })   // 不在组词时仍跟着清空
    }

    // MARK: 键盘

    @Test func 只用键盘_换页_查找_筛选_进内容区() async throws {
        let window = try open(); defer { window.close() }
        try #require(await eventually { window.isKeyWindow && self.isInList(window) })   // 打开就在列表里
        func down() { self.down(window) }
        func up() { press(126, "\u{F700}", in: window) }
        func tab() { press(48, "\t", in: window) }
        down(); #expect(await eventually { self.model.selection == .page("权限与数据") && window.title == "权限与数据" })
        down(); #expect(await eventually { self.model.selection == .page("截图") })        // 跳过分隔线
        up(); up(); #expect(await eventually { self.model.selection == .page("快捷键") })

        press(3, "f", .command, in: window)
        try #require(await eventually { self.isInFind(window) })
        window.firstResponder?.tryToPerform(#selector(NSText.insertText(_:)), with: "钉图")
        #expect(await eventually { self.model.query == "钉图" })
        down(); #expect(await eventually { self.isInList(window) && self.model.selection == .page("截图") })
        down(); down(); #expect(await eventually { self.model.mark == AnyHashable(ActionID("demo.pin")) })
        escape(window)                                                     // Esc 清空
        #expect(await eventually { self.model.query.isEmpty && self.model.selection == .page("截图") })

        press(3, "f", .command, in: window)
        try #require(await eventually { self.isInFind(window) })
        window.firstResponder?.tryToPerform(#selector(NSText.insertText(_:)), with: "没有")
        #expect(await eventually { self.model.rows.isEmpty })
        escape(window); #expect(await eventually { self.model.query.isEmpty })

        tab(); try #require(await eventually { (window.firstResponder as? NSButton)?.accessibilityLabel() == "筛选" })
        let closer = MenuCloser()
        NotificationCenter.default.addObserver(closer, selector: #selector(MenuCloser.began), name: NSMenu.didBeginTrackingNotification, object: nil)
        press(49, " ", in: window); #expect(closer.opened == "筛选")
        model.filter = .attention
        escape(window); #expect(await eventually { self.model.filter == .all })

        tab(); #expect(await eventually { self.isInList(window) })
        tab(); #expect(await eventually { ((window.firstResponder as? NSTextView)?.delegate as? NSTextField)?.placeholderString == "页内输入" })
    }

    @Test func 每次打开焦点都在列表() async throws {
        for _ in 0..<5 {
            let window = try open()
            #expect(await eventually { window.isKeyWindow && self.isInList(window) }, "\(String(describing: window.firstResponder))")
            model.find(); #expect(await eventually { self.isInFind(window) })
            window.close()
        }
        for _ in 0..<5 {
            let fresh = PopdoSettingsWindow(focus: desk.focus, autosaveName: "") { [pages] in pages.entries }
            fresh.present()
            let window = try #require(fresh.window)
            #expect(await eventually { window.isKeyWindow && self.isInList(window) }, "\(String(describing: window.firstResponder))")
            try await Task.sleep(for: .milliseconds(150)); #expect(isInList(window))
            window.close()
        }
    }
}

@MainActor @Suite struct 侧栏页面复用 {
    @Test func 连点先高亮_只装最后一页_关窗和外部定位不被旧请求覆盖() async {
        let pages = Pages(), model = SidebarModel { pages.entries }
        model.open("截图")
        model.selectFromList(.page("快捷键"))
        model.selectFromList(.page("OCR"))
        #expect(model.selection == .page("OCR") && model.current?.id == "截图")
        #expect(await eventually { model.current?.id == "OCR" })
        model.selectFromList(.page("截图"))
        model.open("权限与数据")
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(model.current?.id == "权限与数据")
        model.selectFromList(.page("截图"))
        model.close()
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(model.current?.id == "权限与数据")
    }

    @Test func 换页不重建目录_开关和提醒仍同步() {
        let pages = Pages()
        var reads = 0
        let model = SidebarModel { reads += 1; return pages.entries }
        model.open("截图")
        let opened = reads
        for id in ["剪贴板", "OCR", "截图"] {
            model.select(.page(id))
            #expect(model.current?.id == id && model.selection == .page(id))
        }
        #expect(reads == opened)
        pages.off.insert("截图")
        #expect(model.current?.isDimmed == true)
        pages.attention.insert("截图")
        #expect(model.current?.needsAttention == true)
        model.query = "框选"
        #expect(model.rows.contains { $0.title == "区域截图" })
        model.close()
        pages.off.remove("截图")
        model.open(nil)
        #expect(model.current?.isDimmed == false)
        model.close()
    }
}
