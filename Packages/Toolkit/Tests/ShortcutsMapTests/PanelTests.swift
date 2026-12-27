import AppKit
import Contracts
import KeyDirectory
import Look
@testable import ShortcutsMap
import SwiftUI
import Testing
import ToolkitTestSupport

/// 分步读取、选中、滚动、权限、面板的按键与收起。都不显示窗口。
@MainActor @Suite struct 面板 {
    /// 自己的 `count` 个键，最后一个与系统的一项同键。
    static func many(_ count: Int = 6, menu: [KeyEntry] = [menu("新建", "文件", KeyCombo(45, .command))]) -> FakeDirectory {
        FakeDirectory((1..<count).map { own("动作 \($0)", KeyCombo(UInt16($0), [.control, .option])) } + [own("窗口截图", down)], system: [system("应用程序窗口", down), system("调度中心", KeyCombo(126, .control))], menu: menu)
    }
    private func press(_ key: Selector, in panel: MapPanel) { _ = panel.control(panel.field, textView: NSTextView(), doCommandBy: key) }

    // MARK: 分步读取

    @Test func 自己的先显示_系统后到_没动过时选中冲突组第一行() async throws {
        let directory = Self.many()
        directory.systemGate = Gate()
        let desk = try Desk(directory), model = try await desk.open(waiting: false)
        #expect(model.lines.prefix(2) == ["› 画板", "⌄ Popdo 6"] && model.lines.contains("› 系统") && model.selectedTitle == "动作 1")
        #expect(await eventually { directory.systemGate!.arrivals == 1 })
        directory.systemGate!.open()
        #expect(await eventually { model.snapshot?.hasSystem == true })
        #expect(model.lines.first == "⌄ 冲突 1" && model.selectedTitle == "窗口截图" && model.offset == 0 && model.lines.contains("› 系统 1"))
        #expect(directory.log == ["自己的", "系统的"])
    }
    @Test func 动过以后_系统后到_选中不变_屏幕上的位置不变() async throws {
        for (title, dodge) in [("动作 3", 0), ("动作 5", 0), ("动作 20", 1)] {
            let directory = Self.many(title == "动作 20" ? 30 : 6)
            directory.systemGate = Gate()
            let desk = try Desk(directory), model = try await desk.open(waiting: false)
            try model.pick(title)
            if dodge > 0 { model.scrolled(to: 300) }
            let top = try #require(model.selectedTop)
            directory.systemGate!.open()
            #expect(await eventually { model.snapshot?.hasSystem == true })
            #expect(model.lines.first == "⌄ 冲突 1" && model.selectedTitle == title && model.selectedTop == top, "\(title)")
            #expect(model.scroll.y == model.offset && model.offset + model.listHeight <= model.contentHeight)
            // 自己滚回顶端看得到冲突组；再动别处就恢复正常高度。
            model.type("动"); model.type("")
            #expect(model.offset == 0 && model.listHeight == min(model.contentHeight, 522))
        }
    }
    @Test func 选中的那一行自己成了冲突_跟着它走() async throws {
        let directory = Self.many()
        directory.systemGate = Gate()
        let desk = try Desk(directory), model = try await desk.open(waiting: false)
        try model.pick("窗口截图")
        directory.systemGate!.open()
        #expect(await eventually { model.snapshot?.hasSystem == true })
        #expect(model.selectedTitle == "窗口截图" && model.offset == 0 && model.row("窗口截图")?.isConflict == true)
    }
    @Test func 选中的标题没有了_回到有行的地方_不乱滚() async throws {
        // 唯一的键后来成了冲突，Popdo 一组随之没有了。
        let directory = FakeDirectory([own("窗口截图", down)], fixed: [fixed("复制", "截图选区", KeyCombo(36))], system: [system("应用程序窗口", down)])
        directory.systemGate = Gate()
        let desk = try Desk(directory), model = try await desk.open(waiting: false)
        model.toggle(.own)
        #expect(model.selection == "title:own")
        directory.systemGate!.open()
        #expect(await eventually { model.snapshot?.hasSystem == true })
        #expect(model.selectedTitle == "窗口截图" && model.offset == 0 && model.lines.prefix(3) == ["⌄ 冲突 1", "窗口截图", "应用程序窗口"])
    }
    @Test func 用户滚过也算动过() async throws {
        let directory = Self.many(30)
        directory.systemGate = Gate()
        let model = try await Desk(directory).open(waiting: false)
        model.scrolled(to: 0); #expect(!model.isTouched)
        model.scrolled(to: 40); #expect(model.isTouched)
        directory.systemGate!.open()
        #expect(await eventually { model.snapshot?.hasSystem == true })
        #expect(model.selectedTitle == "动作 1" && model.offset > 40)
    }

    // MARK: 当前应用

    @Test func 默认展开_打开就读_排在自己的前面_选中它第一行() async throws {
        let directory = FakeDirectory([own("搜索", jay)], system: [system("调度中心", KeyCombo(126, .control))], menu: [menu("新建", "文件", KeyCombo(45, .command)), menu("下移一层", "排列", down)])
        directory.menuGate = Gate()
        let desk = try Desk(directory, expanded: nil), model = try await desk.open(waiting: false)
        #expect(await eventually { directory.menuGate!.arrivals == 1 })
        #expect(model.lines == ["⌄ 画板 …", "⌄ Popdo 1", "搜索", "› 系统 1", MapList.blind] && model.selectedTitle == "搜索")
        directory.menuGate!.open()
        #expect(await eventually { !model.isReading })
        #expect(model.lines == ["⌄ 画板 2", "新建", "下移一层", "⌄ Popdo 1", "搜索", "› 系统 1", MapList.blind])
        #expect(model.selectedTitle == "新建" && model.offset == 0 && directory.reads == 1)
        // 收起是用户的选择，记住。
        model.toggle(.app)
        try desk.panel.close()
        #expect(try await desk.open().lines.first == "› 画板" && directory.reads == 1)
    }
    @Test func 菜单后到_动过的选中与位置不变() async throws {
        let directory = Self.long()
        directory.menuGate = Gate()
        let desk = try Desk(directory, expanded: nil), model = try await desk.open(waiting: false)
        #expect(await eventually { directory.menuGate!.arrivals == 1 })
        try model.pick("动作 2")
        let top = try #require(model.selectedTop)
        directory.menuGate!.open()
        #expect(await eventually { !model.isReading })
        #expect(model.row("菜单项 29") != nil && model.selectedTitle == "动作 2" && model.selectedTop == top)
    }
    @Test func 默认展开_没有权限只写一行_不读也不问() async throws {
        let desk = try Desk(Self.many(), expanded: nil)
        desk.hosts.permissions.access.granted = []
        let model = try await desk.open()
        #expect(model.row("需要「\(Permission.accessibility.shortName)」权限") != nil && desk.directory.reads == 0 && desk.hosts.permissions.access.asked.isEmpty)
    }
    @Test func 以前存的没有当前应用_升级后展开一次_再收起就记住() async throws {
        struct Old: Encodable { var expanded = ["own", "system"] }
        let desk = try Desk(Self.many(), expanded: nil)
        try desk.hosts.vault.preferences("shortcuts.map", version: 1).save(Old())
        let model = try await desk.open()
        #expect(await eventually { model.row("新建") != nil })
        #expect(model.lines.contains("⌄ 系统 1"))
        model.toggle(.app)
        try desk.panel.close()
        #expect(try await desk.open().lines.contains("› 画板"))
    }
    @Test func 收起时不读菜单_展开才读_读过不重复读_记住展开() async throws {
        let directory = Self.many()
        directory.menuGate = Gate()
        let desk = try Desk(directory), model = try await desk.open()
        #expect(directory.reads == 0)
        model.toggle(.app)
        #expect(model.isReading && model.lines.contains("⌄ 画板 …") && model.selected?.id == "title:app")
        #expect(await eventually { directory.reads == 1 })
        directory.menuGate!.open()
        #expect(await eventually { !model.isReading })
        #expect(model.lines.contains("⌄ 画板 1") && model.selectedTitle == "新建" && directory.log.last == "菜单 4242 画板")
        model.toggle(.app); model.toggle(.app)
        #expect(directory.reads == 1 && model.row("新建") != nil)

        try desk.panel.close()
        let again = try await desk.open()   // 上次是展开的，这次打开就读
        #expect(await eventually { again.row("新建") != nil })
        #expect(directory.reads == 2)
        again.toggle(.app)
        try desk.panel.close()
        _ = try await desk.open()
        #expect(directory.reads == 2)
    }
    @Test func 没有权限时只有一行_去允许恰好请求一次_收起不取消_停用才取消() async throws {
        let desk = try Desk(Self.many()), gate = Gate(), access = desk.hosts.permissions.access
        access.granted = []
        access.onRequest = { _ in await gate.wait(); return true }
        let model = try await desk.open()
        model.toggle(.app)
        let index = try #require(model.lines.firstIndex(of: "⌄ 画板"))
        #expect(model.lines[index + 1] == "需要「\(Permission.accessibility.shortName)」权限" && model.lines[index + 2].hasPrefix("⌄ Popdo") && model.destination == .allow)
        #expect(desk.directory.reads == 0 && access.asked.isEmpty)
        model.go()
        #expect(desk.component.panel == nil)
        #expect(await eventually { gate.arrivals == 1 })
        #expect(access.asked == [.accessibility] && desk.hosts.permissions.reasons == ["列出当前应用的快捷键"])
        gate.open()
        #expect(await eventually { access.granted == [.accessibility] })   // 收起没有把它取消
        // 这次有权限了，上次是展开的，打开就读。
        #expect(await { let model = try? await desk.open(); return await eventually { model?.row("新建") != nil } }())
        #expect(access.asked == [.accessibility] && desk.hosts.reveal.targets.isEmpty)
    }
    @Test func 停用取消还没答的请求_账上为零() async throws {
        // 正式的和通用替身在租约撤销时也会自己结束，看不出组件取没取消，所以换一个只认取消的。
        let gate = StubbornGate(), desk = try Desk(Self.many(), gate: gate), model = try await desk.open()
        model.toggle(.app)
        model.go()
        #expect(await eventually { gate.asked == 1 })
        try await desk.bench.runtime.disable(["shortcuts.map"])
        #expect(gate.wasCancelled && desk.bench.ledger.entries().isEmpty && desk.bench.instance(MapComponent.self) == nil)
    }
    @Test func 没读完写在底栏_重试再读一次() async throws {
        let directory = Self.many()
        directory.outcome = .loaded(name: "画板", partial: true)
        let desk = try Desk(directory), model = try await desk.open()
        #expect(model.unfinished == nil)
        model.toggle(.app)
        #expect(await eventually { model.unfinished == "画板" })
        directory.outcome = nil
        model.retry()
        #expect(model.unfinished == nil && model.isReading)
        #expect(await eventually { !model.isReading })
        #expect(directory.reads == 2 && model.unfinished == nil && model.selectedTitle == "新建")
    }
    /// 三十项的菜单没读完，停在下面。
    private func deep(_ directory: FakeDirectory, _ desk: Desk) async throws -> MapModel {
        directory.outcome = .loaded(name: "画板", partial: true)
        let model = try await desk.open()
        model.toggle(.app)
        #expect(await eventually { model.unfinished == "画板" })
        return model
    }
    private static func long() -> FakeDirectory { many(menu: (0..<30).map { menu("菜单项 \($0)", "文件", KeyCombo(UInt16($0), [.option, .command])) }) }
    @Test func 滚到下面重试_行变少了_面板不缩没_选中回到同组() async throws {
        for (title, isPicked) in [("读不了「画板」的菜单", true), ("读不了「画板」的菜单", false), ("需要「\(Permission.accessibility.shortName)」权限", true), ("需要「\(Permission.accessibility.shortName)」权限", false)] {
            for isGate in title.hasPrefix("需要") ? [false, true] : [false] {   // 权限没了：目录说的，或去读之前就知道
                let directory = Self.long(), desk = try Desk(directory), model = try await deep(directory, desk), panel = try desk.panel
                if isPicked { for _ in 0..<28 { model.move(1) } } else { try model.pick("动作 1"); model.scrolled(to: 700) }
                #expect(model.offset > 600 && model.listHeight == 522)
                directory.outcome = title.hasPrefix("需要") ? .needsPermission : .unreadable(name: "画板")
                if isGate { desk.hosts.permissions.access.granted = [] }
                model.retry()
                #expect(await eventually { !model.isReading })
                #expect(directory.reads == (isGate ? 1 : 2) && model.row(title) != nil)
                #expect(model.listHeight == min(model.contentHeight, 522) && model.offset == 0, "\(title) \(isPicked) \(isGate)")
                #expect(model.selectedTitle == (isPicked ? title : "动作 1"))
                #expect(await eventually { panel.frame.height == model.height && model.height > 400 })
            }
        }
    }
    @Test func 重试后菜单短了一半_仍是满高_选中回到这一组() async throws {
        let directory = Self.long(), model = try await deep(directory, Desk(directory))
        for _ in 0..<25 { model.move(1) }
        directory.menu.removeLast(15)
        model.retry()
        #expect(await eventually { !model.isReading })
        #expect(model.listHeight == 522 && model.offset <= model.contentHeight - 522 && model.selectedTitle == "菜单项 0")
        #expect(try #require(model.selectedTop) >= 0)
    }
    @Test func 选中的滚出去了_下面的行大半进了冲突组_面板不变矮() async throws {
        let keys = (1...30).map { own("动作 \($0)", KeyCombo(UInt16($0), [.control, .option])) }
        let directory = FakeDirectory(keys, system: (8...30).map { system("系统项 \($0)", KeyCombo(UInt16($0), [.control, .option])) })
        directory.systemGate = Gate()
        let model = try await Desk(directory).open(waiting: false)
        model.scrolled(to: 600)
        directory.systemGate!.open()
        #expect(await eventually { model.snapshot?.hasSystem == true })
        #expect(model.lines.first == "⌄ 冲突 23" && model.selectedTitle == "动作 1" && model.listHeight == 522)
    }
    @Test func 读不了写一行_底栏能重试_面板不收起() async throws {
        let directory = Self.many()
        directory.outcome = .unreadable(name: "画板")
        let desk = try Desk(directory), model = try await desk.open()
        model.toggle(.app)
        #expect(await eventually { !model.isReading })
        #expect(model.lines.contains("⌄ 画板") && model.selectedTitle == "读不了「画板」的菜单" && model.destination == .retry && model.destination?.title == "重试" && model.selected?.row?.isDimmed == true)
        directory.outcome = nil
        #expect(model.canRetry)
        model.go()
        #expect(model.isReading && !model.canRetry && desk.component.panel != nil)
        #expect(await eventually { !model.isReading })
        #expect(directory.reads == 2 && model.row("新建") != nil && !model.canRetry && desk.hosts.reveal.targets.isEmpty)
    }
    @Test func 读不了时重试键也管用() async throws {
        let directory = Self.many()
        directory.outcome = .unreadable(name: "画板")
        let desk = try Desk(directory), model = try await desk.open(), panel = try desk.panel
        model.toggle(.app)
        #expect(await eventually { !model.isReading })
        #expect(try panel.performKeyEquivalent(with: command("r", MapComponent.retryKey.keyCode)) && model.isReading)
        #expect(await eventually { !model.isReading } && directory.reads == 2)
    }

    // MARK: 键盘

    @Test func 上下走行与收着的组_左右收展_停在两头() async throws {
        let desk = try Desk(Self.many(3)), model = try await desk.open(), panel = try desk.panel
        #expect(model.selectedTitle == "窗口截图")
        press(#selector(NSResponder.moveUp(_:)), in: panel)
        #expect(model.selectedTitle == "窗口截图")
        for _ in 0..<2 { press(#selector(NSResponder.moveDown(_:)), in: panel) }
        #expect(model.selection == "title:app")   // 收着的组停得住，不然只用键盘展不开
        for _ in 0..<4 { press(#selector(NSResponder.moveDown(_:)), in: panel) }
        #expect(model.selection == "title:system")
        press(#selector(NSResponder.moveRight(_:)), in: panel)
        #expect(model.lines.contains("⌄ 系统 1") && model.selectedTitle == "调度中心")
        press(#selector(NSResponder.moveLeft(_:)), in: panel)
        #expect(model.selection == "title:system" && model.lines.contains("› 系统 1") && model.destination == nil)
        // 框里有字时左右键归光标。
        panel.field.stringValue = "截"; model.type("截")
        #expect(!panel.control(panel.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveLeft(_:))))
        #expect(model.lines.contains("⌄ 冲突 1"))
    }
    @Test func 选中的行滚进来_第一行连标题_末行连末尾那句() async throws {
        let model = try await Desk(FakeDirectory((1...30).map { own("动作 \($0)", KeyCombo(UInt16($0), [.control, .option])) }), front: nil).open()
        #expect(model.height == 620 && model.listHeight == 522 && model.offset == 0)
        for _ in 0..<40 { model.move(1) }
        #expect(model.offset == model.contentHeight - model.listHeight)
        for _ in 0..<40 { model.move(-1) }
        #expect(model.offset == 0 && model.selectedTitle == "动作 1")
    }
    @Test func 回车前往() async throws {
        let desk = try Desk(Self.many()), model = try await desk.open(), panel = try desk.panel
        try model.pick("动作 2")
        press(#selector(NSResponder.insertNewline(_:)), in: panel)
        #expect(desk.hosts.reveal.targets == [.shortcut("demo.动作 2")] && desk.component.panel == nil)
    }
    @Test func Esc先清空再收起() async throws {
        let desk = try Desk(Self.many()), model = try await desk.open(), panel = try desk.panel
        panel.field.stringValue = "截"; model.type("截")
        press(#selector(NSResponder.cancelOperation(_:)), in: panel)
        #expect(panel.field.stringValue.isEmpty && model.query.isEmpty && desk.component.panel === panel)
        panel.cancelOperation(nil)
        #expect(desk.component.panel == nil && !panel.isVisible)
    }
    @Test func 正在组词时按键先归输入法() async throws {
        let desk = try Desk(Self.many()), panel = try await { _ = try await desk.open(); return try desk.panel }()
        let editor = NSTextView()
        editor.setMarkedText("jie", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(!panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(desk.component.panel === panel)
        // 输入法没用掉的 Esc 会一路传到面板。
        panel.field.stringValue = "截"; panel.model.type("截")
        let real = try #require(panel.field.currentEditor() as? NSTextView)
        real.setMarkedText("jie", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let text = real.string, query = panel.model.query
        #expect(real.hasMarkedText() && text.contains("jie"))
        panel.cancelOperation(nil)
        #expect(desk.component.panel === panel && real.string == text && !query.isEmpty && panel.model.query == query)
        real.unmarkText()
        panel.cancelOperation(nil)
        #expect(desk.component.panel === panel && panel.field.stringValue.isEmpty && panel.model.query.isEmpty)
    }
    private func command(_ letter: String, _ code: UInt16, _ more: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: more.union(.command), timestamp: 0, windowNumber: 0, context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code))
    }
    @Test func CommandW收起() async throws {
        let desk = try Desk(Self.many())
        try await desk.open()
        #expect(try desk.panel.performKeyEquivalent(with: command("w", 13)) && desk.component.panel == nil)
    }
    @Test func CommandR重试_只在没读完时管用() async throws {
        let directory = Self.many()
        directory.outcome = .loaded(name: "画板", partial: true)
        let desk = try Desk(directory), model = try await desk.open(), panel = try desk.panel
        #expect(try !panel.performKeyEquivalent(with: command("r", 15)) && directory.reads == 0)
        model.toggle(.app)
        #expect(await eventually { model.unfinished == "画板" })
        #expect(try !panel.performKeyEquivalent(with: command("r", 15, .shift)) && !model.isReading)
        #expect(try panel.performKeyEquivalent(with: command("r", 15)) && model.isReading)
        #expect(try !panel.performKeyEquivalent(with: command("r", 15)))                                 // 正在读，不重复读
        #expect(await eventually { !model.isReading } && directory.reads == 2)
    }
    /// 登记、提示与收键是同一个键码。
    @Test func 重试键按键码认_别的键盘布局上也管用() async throws {
        let directory = Self.many()
        directory.outcome = .loaded(name: "画板", partial: true)
        let desk = try Desk(directory), model = try await desk.open(), panel = try desk.panel
        model.toggle(.app)
        #expect(await eventually { model.unfinished == "画板" })
        #expect(try !panel.performKeyEquivalent(with: command("r", 31)) && !model.isReading)            // 打得出 r，却不是登记的那个键
        #expect(try panel.performKeyEquivalent(with: command("p", MapComponent.retryKey.keyCode)) && model.isReading)
        #expect(await eventually { !model.isReading })
    }

    // MARK: 面板与收起

    @Test func 面板的样式() async throws {
        let desk = try Desk(Self.many())
        try await desk.open()
        let panel = try desk.panel, style = panel.style
        #expect(style.takesKeyboard && !style.hidesFromCapture && !style.closesOnEscape && style.closesOnResign && style.radius == 16)
        #expect(panel.canBecomeKey && !panel.canBecomeMain && panel.styleMask.contains(.nonactivatingPanel) && panel.sharingType == .readOnly)
        #expect(panel.collectionBehavior == [.moveToActiveSpace, .fullScreenAuxiliary, .transient] && panel.title == "全部快捷键")
        let model = panel.model
        #expect(await eventually { panel.frame.size == CGSize(width: 680, height: model.height) })
        #expect(panel.firstResponder === panel.field.currentEditor())
    }
    @Test func 再触发一次收起_失去键盘也收起_什么都不留() async throws {
        let directory = Self.many()
        let desk = try Desk(directory)
        for close in [{ _ = try await desk.bench.run("shortcuts.map.show") }, { try desk.panel.resignKey() }] as [() async throws -> Void] {
            directory.menuGate = Gate()
            let model = try await desk.open(waiting: false)
            #expect(await eventually { model.snapshot?.hasSystem == true })
            if !model.lines.contains(where: { $0.hasPrefix("⌄ 画板") }) { model.toggle(.app) }
            #expect(await eventually { directory.menuGate!.arrivals == 1 })
            try await close()
            #expect(desk.component.panel == nil && model.snapshot == nil && model.items.isEmpty && !model.isReading)
            directory.menuGate!.open()   // 迟到的菜单没人收
            try? await Task.sleep(for: .milliseconds(20))
            #expect(model.snapshot == nil && model.items.isEmpty)
        }
    }
    @Test func 收起后面板与模型都放掉() async throws {
        let desk = try Desk(Self.many())
        weak var model: MapModel?, panel: MapPanel?
        try await desk.open()
        model = try desk.model; panel = try desk.panel
        try desk.panel.close()
        #expect(await eventually { model == nil && panel == nil })
    }
    @Test func 存下来的只有各组展开与否() async throws {
        let desk = try Desk(Self.many()), model = try await desk.open()
        model.toggle(.system); model.type("截"); model.toggle(.own)
        try desk.panel.close()
        #expect(try await desk.open().lines.filter { $0.hasPrefix("⌄") }.count == 3)   // 冲突、Popdo、系统
        struct Saved: Decodable { var expanded: Set<String> }
        let saved = try desk.hosts.vault.preferences("shortcuts.map", version: 1).load(Saved.self) { _, _ in throw ActionError.stale }
        #expect(saved?.expanded == ["own", "system"])
    }

    // MARK: 清单

    @Test func 清单() throws {
        let manifest = MapComponent.manifest, action = try #require(manifest.actions.first)
        #expect(manifest.actions.filter { $0.scope == .global }.count == 1 && action.id == "shortcuts.map.show" && action.title == "全部快捷键" && action.suggestedKey == nil)
        #expect(action.entries == [.menu, .search, .hotkey] && action.requires == [Capability.keyDirectory.id] && action.permissions.isEmpty)
        #expect(manifest.optional == [Capability.reveal.id, Capability.permissions.id, Capability.preferences.id, Capability.shortcuts.id])
        #expect(manifest.permissions == [.accessibility: "列出当前应用的快捷键"] && manifest.optionalPermissions == [.accessibility])
        let retry = try #require(manifest.actions.last)
        #expect(manifest.actions.count == 2 && retry.suggestedKey == KeyCombo(15, .command) && !retry.isListed && manifest.scopeTitles[retry.scope] == "全部快捷键")
        #expect(manifest.background == nil && manifest.storedData == ["各组是否展开"] && manifest.enabledByDefault)
    }
}

/// 功能页上「权限」那一行。
@MainActor @Suite struct 权限一行 {
    let desk: Desk, context: SettingsContext
    var gate: FakePermissionGate { desk.hosts.permissions }
    init() throws {
        desk = try Desk(FakeDirectory())
        desk.hosts.permissions.access.granted = []
        context = desk.bench.settingsContext(for: "shortcuts.map")
    }
    private func show() -> Offscreen { .host(MapPermissionSection(context), width: 588) }
    private func words(_ page: Offscreen) -> [String] { page.elements.flatMap { [$0.label, $0.value as? String] }.compactMap(\.self) }
    private func button(_ page: Offscreen) -> Offscreen.Element? { page.elements.first { $0.role == .button } }

    @Test func 没问过_只有文字没有按钮() {
        let page = show()
        #expect(words(page).contains("用到时询问") && words(page).contains("列出当前应用的快捷键") && button(page) == nil)
        #expect(gate.access.asked.isEmpty)
    }
    @Test func 问过没给_去允许只指路_不发起请求() throws {
        gate.access.askedBefore = [.accessibility]
        let page = show()
        try #require(button(page)).press()
        #expect(button(page)?.label == "去允许「\(Permission.accessibility.shortName)」")
        #expect(desk.hosts.reveal.targets == [.permission(.accessibility)] && gate.access.asked.isEmpty && gate.reasons.isEmpty)
    }
    @Test func 授权变了跟着变() async {
        gate.access.askedBefore = [.accessibility]
        let page = show()
        #expect(button(page) != nil)
        gate.access.granted = [.accessibility]
        gate.changes.send()
        #expect(await eventually { page.layOut(width: 588); return words(page).contains("已允许") && button(page) == nil })
    }
    @Test func 离开页面就不再订阅() {
        let model = PermissionModel(context)
        model.watch(); model.leave()
        gate.access.granted = [.accessibility]
        gate.changes.send()
        #expect(model.access == .whenUsed)
    }
}
