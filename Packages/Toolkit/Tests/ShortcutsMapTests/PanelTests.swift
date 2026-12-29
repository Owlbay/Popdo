import AppKit
import CommandHold
import Contracts
import KeyDirectory
import Look
@testable import ShortcutsMap
import SwiftUI
import Testing
import ToolkitTestSupport

/// 打开、读取、权限、键盘与鼠标、底栏、收起。都不显示窗口。
@MainActor @Suite struct 面板 {
    /// 自己的 `count` 个键，最后一个与系统的一项同键。
    static func many(_ count: Int = 6, menu: [KeyEntry] = [menu("新建", "文件", on: KeyCombo(45, .command))]) -> FakeDirectory {
        FakeDirectory((1..<count).map { own("动作 \($0)", KeyCombo(UInt16($0), [.control, .option])) } + [own("窗口截图", down)], system: [system("应用程序窗口", down), system("调度中心", KeyCombo(126, .control))], menu: menu)
    }
    private static let names = Array("子丑寅卯辰巳午未申酉戌亥")
    /// 几个菜单，每个 `count` 项，在 1440 宽的屏幕上放不完。
    static func wide(_ menus: Int = 12, _ count: Int = 20) -> [KeyEntry] {
        (0..<menus).flatMap { group in (0..<count).map { menu("\(Self.names[group])\($0)", "菜单 \(group)", on: KeyCombo(UInt16($0), group.isMultiple(of: 2) ? .command : .option)) } }
    }
    private func press(_ key: Selector, in panel: MapPanel) { _ = panel.control(panel.field, textView: NSTextView(), doCommandBy: key) }
    private func type(_ text: String, in panel: MapPanel) { panel.field.stringValue = text; panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: panel.field)) }

    // MARK: 打开

    @Test func 及时读完_只画一次_一上屏就是整表的大小_居中() async throws {
        let directory = Self.many()
        directory.systemGate = Gate(); directory.menuGate = Gate()
        let desk = try Desk(directory)
        desk.clock = Gate()
        let model = try await desk.open(waiting: false), panel = try desk.panel
        #expect(await eventually { directory.systemGate!.arrivals == 1 })
        #expect(model.stage == .waiting && !panel.isVisible && directory.reads == 0)          // 几步不同时进行
        directory.systemGate!.open()
        #expect(await eventually { directory.menuGate!.arrivals == 1 })
        #expect(model.stage == .waiting && panel.appearances.isEmpty)
        directory.menuGate!.open()
        #expect(await eventually { model.stage == .sheet })
        #expect(directory.log == ["自己的", "系统的", "菜单 4242 画板"])
        desk.clock!.open()   // 0.3 秒这时才到，不管了
        try? await Task.sleep(for: .milliseconds(20))
        #expect(model.stage == .sheet && panel.appearances == [model.size] && panel.isVisible)
        #expect(abs(panel.frame.midX - panel.room.midX) <= 1 && abs(panel.frame.midY - panel.room.midY) <= 1)
        #expect(model.selection == nil && panel.firstResponder === panel.field.currentEditor())
    }
    @Test func 等过了头_先一小块_读完换成整表_只换一次() async throws {
        let directory = Self.many()
        directory.menuGate = Gate()
        let desk = try Desk(directory)
        desk.clock = Gate()
        let model = try await desk.open(waiting: false), panel = try desk.panel
        #expect(await eventually { directory.menuGate!.arrivals == 1 })
        desk.clock!.open()
        #expect(await eventually { model.stage == .reading })
        #expect(panel.appearances == [CGSize(width: 420, height: 150)] && panel.firstResponder === panel.field.currentEditor())
        let editor = panel.firstResponder
        directory.menuGate!.open()
        #expect(await eventually { model.stage == .sheet && panel.frame.size == model.size })
        #expect(panel.appearances.count == 1 && panel.firstResponder === editor)              // 不再上一次屏，焦点没动过
        #expect(abs(panel.frame.midX - panel.room.midX) <= 1 && abs(panel.frame.midY - panel.room.midY) <= 1)
    }
    @Test func 读完之前收起_不显示() async throws {
        let directory = Self.many()
        directory.menuGate = Gate()
        let desk = try Desk(directory)
        desk.clock = Gate()
        let model = try await desk.open(waiting: false), panel = try desk.panel
        #expect(await eventually { directory.menuGate!.arrivals == 1 })
        try await desk.bench.run("shortcuts.map.show")
        directory.menuGate!.open(); desk.clock!.open()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(desk.component.panel == nil && panel.appearances.isEmpty && model.stage == .waiting && model.snapshot == nil)
    }
    @Test func 换了分辨率_重新分栏_查找与选中还在() async throws {
        let desk = try Desk(Self.many(menu: Self.wide(8, 14))), model = try await desk.open(), panel = try desk.panel, before = model.layout
        model.type("寅"); model.move(1)
        panel.room = CGRect(x: 0, y: 0, width: 1920, height: 1050)
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        #expect(model.layout != before && model.layout.tier.rowHeight > before.tier.rowHeight && model.selectedName == "寅0" && model.found.count == 14)
        #expect(await eventually { panel.frame.size == model.size && abs(panel.frame.midX - 960) <= 1 })
        #expect(desk.directory.reads == 1)                                                    // 只重排，不再读
    }
    @Test func 可用区_四边缩二十四_最宽两千() {
        #expect(MapPanel.table(in: CGRect(x: 0, y: 0, width: 1440, height: 870)) == CGSize(width: 1360, height: 750))
        #expect(MapPanel.table(in: CGRect(x: 0, y: 0, width: 3000, height: 1600)).width == 1968)
    }

    // MARK: 当前应用读不到

    @Test func 没有权限_左边占两栏说明_不读也不问_去允许恰好请求一次_收起不取消() async throws {
        let desk = try Desk(Self.many()), gate = Gate(), access = desk.hosts.permissions.access
        access.granted = []
        access.onRequest = { _ in await gate.wait(); return true }
        let model = try await desk.open()
        #expect(model.list?.notice == .needsPermission(app: "画板") && model.layout.reserved == 2 && model.lines.prefix(3) == ["# 冲突", "窗口截图", "# Popdo"])
        #expect(desk.directory.reads == 0 && access.asked.isEmpty && model.column(of: "窗口截图") == 2)
        model.allow()
        #expect(desk.component.panel == nil)
        #expect(await eventually { gate.arrivals == 1 })
        #expect(access.asked == [.accessibility] && desk.hosts.permissions.reasons == ["列出当前应用的快捷键"])
        gate.open()
        #expect(await eventually { access.granted == [.accessibility] })   // 收起没有把它取消
        #expect(try await desk.open().row("新建") != nil && desk.directory.reads == 1)
        #expect(access.asked == [.accessibility] && desk.hosts.reveal.targets.isEmpty)
    }
    @Test func 开着时刚允许了权限_自己读一遍再重排_收起后不再听() async throws {
        let desk = try Desk(Self.many()), permissions = desk.hosts.permissions
        permissions.access.granted = []
        let model = try await desk.open()
        permissions.changes.send()
        #expect(!model.isReading)                                                             // 别的变化不管
        permissions.access.granted = [.accessibility]
        permissions.changes.send()
        #expect(model.isReading && model.list?.notice != nil)
        #expect(await eventually { model.row("新建") != nil && model.list?.notice == nil && model.layout.reserved == 0 })
        #expect(desk.directory.log.last == "菜单 4242 画板")
        try desk.panel.close()
        permissions.changes.send()
        #expect(desk.directory.reads == 1)
    }
    @Test func 停用取消还没答的请求_账上为零() async throws {
        // 正式的和通用替身在租约撤销时也会自己结束，看不出组件取没取消，所以换一个只认取消的。
        let gate = StubbornGate(), desk = try Desk(Self.many(), gate: gate), model = try await desk.open()
        model.allow()
        #expect(await eventually { gate.asked == 1 })
        try await desk.bench.runtime.disable(["shortcuts.map"])
        #expect(gate.wasCancelled && desk.bench.ledger.entries().isEmpty && desk.bench.instance(MapComponent.self) == nil)
    }
    @Test func 没读完写在底栏_重试给五秒_读完重排() async throws {
        let directory = Self.many()
        directory.outcome = .loaded(name: "画板", partial: true)
        let desk = try Desk(directory), model = try await desk.open(), panel = try desk.panel
        #expect(model.status == .unfinished("画板") && model.row("新建") != nil)
        directory.outcome = nil; directory.menu.append(menu("打开…", "文件", on: KeyCombo(31, .command)))
        model.retry()
        #expect(model.status == .reading("画板") && model.row("打开…") == nil && model.stage == .sheet)
        #expect(await eventually { !model.isReading })
        #expect(directory.log.suffix(2) == ["菜单 4242 画板", "菜单 4242 画板 5 秒"] && model.row("打开…") != nil && model.status == .conflicts(1) && panel.appearances.count == 1)
    }
    @Test func 一项都没读到又没读完_不说它没有快捷键() async throws {
        let directory = Self.many(menu: [])
        directory.outcome = .loaded(name: "画板", partial: true)
        let model = try await Desk(directory).open()
        #expect(model.list?.notice == nil && model.status == .unfinished("画板"))
    }
    @Test func 菜单里没有快捷键_说明里没有按钮() async throws {
        let model = try await Desk(Self.many(menu: [])).open(), page = Offscreen.host(MapView(model: model, field: NSTextField()))
        #expect(model.list?.notice == .noKeys(app: "画板") && !model.canRetry)
        #expect(page.elements.contains { $0.value as? String == "「画板」的菜单里没有快捷键" } && page.labeled("重试") == nil && page.labeled("去允许") == nil)
    }
    @Test func 读不了_说明里能重试_面板不收起() async throws {
        let directory = Self.many()
        directory.outcome = .unreadable(name: "画板")
        let desk = try Desk(directory), model = try await desk.open(), page = Offscreen.host(MapView(model: model, field: NSTextField()))
        #expect(model.list?.notice == .unreadable(app: "画板") && model.canRetry && model.status == .conflicts(1))
        directory.outcome = nil
        try #require(page.labeled("重试")).press()
        #expect(model.isReading && !model.canRetry && desk.component.panel != nil && model.status == .conflicts(1))   // 正在读写在说明里，底栏不重复
        #expect(await eventually { !model.isReading })
        #expect(directory.reads == 2 && model.row("新建") != nil && model.list?.notice == nil && desk.hosts.reveal.targets.isEmpty)
    }
    @Test func 重试前权限被收回_不读_换成说明() async throws {
        let directory = Self.many()
        directory.outcome = .loaded(name: "画板", partial: true)
        let desk = try Desk(directory), model = try await desk.open()
        try model.pick("新建")
        desk.hosts.permissions.access.granted = []
        model.retry()
        #expect(directory.reads == 1 && model.list?.notice == .needsPermission(app: "画板") && model.row("新建") == nil && model.selection == nil)
    }

    // MARK: 键盘与鼠标

    @Test func 打开时不选中_上下到头接相邻的一栏_停在两头() async throws {
        let desk = try Desk(Self.many(menu: Self.wide(3, 12))), model = try await desk.open(), panel = try desk.panel
        let order = model.layout.columns.flatMap(\.items).compactMap { item in if case .row(let id) = item.kind { model.row(id: id) } else { nil } }.filter(\.isSelectable).map(\.name)
        #expect(model.selection == nil && order.count == 36 + 6 + 2)
        for name in order { press(#selector(NSResponder.moveDown(_:)), in: panel); #expect(model.selectedName == name) }
        press(#selector(NSResponder.moveDown(_:)), in: panel)
        #expect(model.selectedName == order.last)
        for name in order.dropLast().reversed() { press(#selector(NSResponder.moveUp(_:)), in: panel); #expect(model.selectedName == name) }
        press(#selector(NSResponder.moveUp(_:)), in: panel)
        #expect(model.selectedName == order.first)
    }
    @Test func 左右去旁边一栏同样高的地方_框里有字时归光标() async throws {
        let desk = try Desk(Self.many(menu: Self.wide(4, 15))), model = try await desk.open(), panel = try desk.panel
        let items = model.layout.columns.map(\.items)
        func place() throws -> (column: Int, y: CGFloat) {
            let id = try #require(model.selection), column = try #require(items.firstIndex { $0.contains { $0.kind == .row(id) } }), item = try #require(items[column].first { $0.kind == .row(id) })
            return (column, item.y + item.height / 2)
        }
        try model.pick("子7")
        let start = try place()
        press(#selector(NSResponder.moveRight(_:)), in: panel)
        let next = try place()
        #expect(next.column == start.column + 1 && abs(next.y - start.y) <= model.layout.tier.rowHeight / 2 + 1)
        press(#selector(NSResponder.moveLeft(_:)), in: panel)
        #expect(try abs(place().y - next.y) <= model.layout.tier.rowHeight / 2 + 1 && place().column == start.column)
        press(#selector(NSResponder.moveLeft(_:)), in: panel)
        #expect(try place().column == start.column)
        for _ in 0..<9 { press(#selector(NSResponder.moveRight(_:)), in: panel) }
        #expect(try place().column == items.count - 1)
        type("子", in: panel)
        #expect(!panel.control(panel.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveLeft(_:))))
    }
    @Test func 查找时上下只走命中的_不在眼前就滚过去() async throws {
        let desk = try Desk(Self.many(menu: Self.wide())), model = try await desk.open(), panel = try desk.panel
        #expect(model.layout.scrolls && model.first == 0)
        type("亥1", in: panel)
        let names = ["亥1"] + (10...19).map { "亥\($0)" }, target = try #require(model.column(of: names[0])), shown = model.layout.visibleColumns
        #expect(model.found == names && model.first == target - shown + 1 && model.selection == nil)
        for name in names { press(#selector(NSResponder.moveDown(_:)), in: panel); #expect(model.selectedName == name) }
        press(#selector(NSResponder.moveDown(_:)), in: panel)
        #expect(model.selectedName == names.last)
        // 眼前已经有命中的就不动。
        let first = model.first
        type("亥", in: panel)
        #expect(model.first == first && model.found.count > names.count)
    }
    @Test func 滚动_滚轮一格一栏_触控板跟手_松手停在整栏() async throws {
        let desk = try Desk(Self.many(menu: Self.wide())), model = try await desk.open(), panel = try desk.panel, wide = model.layout.tier.columnWidth, last = model.layout.columns.count - model.layout.visibleColumns
        func wheel(_ x: CGFloat, _ y: CGFloat) { panel.roll(x: x, y: y, isPrecise: false, phase: [], momentum: [], at: 0) }
        wheel(0, -1); #expect(model.first == 1 && model.offset == wide)
        wheel(-3, 0); #expect(model.first == 2)
        wheel(0, 2); wheel(0, 1); wheel(0, 1); #expect(model.first == 0)
        func finger(_ y: CGFloat, _ phase: NSEvent.Phase, _ time: TimeInterval) { panel.roll(x: 0, y: y, isPrecise: true, phase: phase, momentum: [], at: time) }
        finger(-20, .began, 0); finger(-30, .changed, 0.01)
        #expect(model.offset == 50 && model.first == 0)
        finger(0, .ended, 0.5)                                                                // 停住了再松手，回到最近的整栏
        #expect(model.offset == 0)
        finger(-20, .began, 1); finger(-10, .changed, 1.01); finger(0, .ended, 1.02)           // 甩一下，走一栏
        #expect(model.first == 1 && model.drag == 0)
        panel.roll(x: 0, y: -50, isPrecise: true, phase: [], momentum: .changed, at: 1.03)      // 之后的惯性不再算
        #expect(model.offset == wide)
        finger(-5000, .began, 2); #expect(model.offset == CGFloat(last) * wide)
        finger(0, .ended, 2.01); #expect(model.first == last)
        panel.roll(x: 0, y: 25, isPrecise: true, phase: [], momentum: [], at: 3); #expect(model.first == last)   // 有的鼠标没有手势信息，攒够了走一栏
        panel.roll(x: 0, y: 25, isPrecise: true, phase: [], momentum: [], at: 3); #expect(model.first == last - 1)
    }
    @Test func 回车前往() async throws {
        let desk = try Desk(Self.many()), model = try await desk.open(), panel = try desk.panel
        press(#selector(NSResponder.insertNewline(_:)), in: panel)
        #expect(desk.component.panel === panel)                                               // 什么都没选中
        try model.pick("动作 2")
        press(#selector(NSResponder.insertNewline(_:)), in: panel)
        #expect(desk.hosts.reveal.targets == [.shortcut("demo.动作 2")] && desk.component.panel == nil)
    }
    @Test func Esc先清空再收起() async throws {
        let desk = try Desk(Self.many()), model = try await desk.open(), panel = try desk.panel
        type("截", in: panel)
        #expect(model.hits != nil)
        press(#selector(NSResponder.cancelOperation(_:)), in: panel)
        #expect(panel.field.stringValue.isEmpty && model.query.isEmpty && model.draft.isEmpty && model.hits == nil && desk.component.panel === panel)
        panel.cancelOperation(nil)
        #expect(desk.component.panel == nil && !panel.isVisible)
    }
    @Test func 正在组词时按键先归输入法_不丢字() async throws {
        let desk = try Desk(Self.many()), panel = try await { _ = try await desk.open(); return try desk.panel }(), model = panel.model
        let editor = NSTextView()
        editor.setMarkedText("jie", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(!panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(desk.component.panel === panel)
        // 输入法没用掉的 Esc 会一路传到面板。
        type("截", in: panel)
        let real = try #require(panel.field.currentEditor() as? NSTextView)
        real.setMarkedText("jie", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let text = real.string, query = model.query
        #expect(real.hasMarkedText() && text.contains("jie") && model.draft == text)           // 没上屏的也看得见，还没拿去查
        panel.cancelOperation(nil)
        #expect(desk.component.panel === panel && real.string == text && !query.isEmpty && model.query == query)
        real.unmarkText()
        panel.cancelOperation(nil)
        #expect(desk.component.panel === panel && panel.field.stringValue.isEmpty && model.query.isEmpty)
    }
    private func command(_ letter: String, _ code: UInt16, _ more: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: more.union(.command), timestamp: 0, windowNumber: 0, context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code))
    }
    @Test func CommandW收起() async throws {
        let desk = try Desk(Self.many())
        try await desk.open()
        #expect(try desk.panel.performKeyEquivalent(with: command("w", 13)) && desk.component.panel == nil)
    }
    @Test func CommandR重试_只在没读完或读不了时管用() async throws {
        for outcome in [AppKeys.loaded(name: "画板", partial: true), .unreadable(name: "画板")] {
            let directory = Self.many(), desk = try Desk(directory)
            try await desk.open()
            #expect(try !desk.panel.performKeyEquivalent(with: command("r", 15)) && directory.reads == 1)
            try desk.panel.close()
            directory.outcome = outcome
            let model = try await desk.open(), panel = try desk.panel
            #expect(try !panel.performKeyEquivalent(with: command("r", 15, .shift)) && !model.isReading)
            #expect(try panel.performKeyEquivalent(with: command("r", 15)) && model.isReading)
            #expect(try !panel.performKeyEquivalent(with: command("r", 15)))                             // 正在读，不重复读
            #expect(await eventually { !model.isReading } && directory.reads == 3)
        }
    }
    /// 登记、提示与收键是同一个键码。
    @Test func 重试键按键码认_别的键盘布局上也管用() async throws {
        let directory = Self.many()
        directory.outcome = .loaded(name: "画板", partial: true)
        let desk = try Desk(directory), model = try await desk.open(), panel = try desk.panel
        #expect(try !panel.performKeyEquivalent(with: command("r", 31)) && !model.isReading)            // 打得出 r，却不是登记的那个键
        #expect(try panel.performKeyEquivalent(with: command("p", MapComponent.retryKey.keyCode)) && model.isReading)
        #expect(await eventually { !model.isReading })
    }

    // MARK: 底栏

    @Test func 左边一次只写一样_照次序() async throws {
        let directory = Self.many(menu: [menu("全选同类", "编辑", on: KeyCombo(1, [.control, .option]))])
        let desk = try Desk(directory), model = try await desk.open()
        #expect(model.status == .conflicts(1))
        try model.pick("全选同类"); #expect(model.status == .reason("被「动作 1」盖住"))
        try model.pick("动作 1"); #expect(model.status == .conflicts(1))                        // 没有原因的不占位置
        try model.pick("全选同类")
        directory.outcome = .loaded(name: "画板", partial: true)
        try desk.panel.close()
        let again = try await desk.open()
        try again.pick("全选同类"); #expect(again.status == .unfinished("画板"))
        again.type("动作 1"); #expect(again.status == .finding("1 项"))
        again.listen(); #expect(again.status == .listening)
        again.stopListening(); again.type("")
        #expect(again.status == .unfinished("画板"))
        #expect(try await Desk(FakeDirectory([own("搜索", jay)])).open().status == .hint)
    }
    @Test func 点没生效_选中第一条并滚到() async throws {
        let desk = try Desk(Self.many(menu: Self.wide())), model = try await desk.open(), column = try #require(model.column(of: "窗口截图"))
        #expect(column >= model.layout.visibleColumns)
        model.selectConflict()
        #expect(model.selectedName == "窗口截图" && model.first <= column && column < model.first + model.layout.visibleColumns)
        #expect(model.status == .reason("「应用程序窗口」在用") && model.destination == .edit("demo.窗口截图"))
    }
    @Test func 右边写还没看到的组_点了滚一屏_看全了就不写() async throws {
        let desk = try Desk(Self.many(menu: Self.wide())), model = try await desk.open()
        let hidden = { model.layout.columns.dropFirst(model.first + model.layout.visibleColumns).flatMap(\.items).compactMap { if case .title(let id, _) = $0.kind { id } else { nil } } }
        let count = Set(hidden()).count
        #expect(count > 2 && model.more?.hasSuffix("等 \(count) 组") == true)
        model.showMore()
        #expect(model.first == min(model.layout.visibleColumns, model.layout.columns.count - model.layout.visibleColumns))
        for _ in 0..<5 { model.showMore() }
        #expect(model.more == nil && hidden().isEmpty)
        // 只剩两组时写全，用短名。
        let few = try await Desk(FakeDirectory([own("搜索", jay)], fixed: (0..<40).map { fixed("固定 \($0)", "贴图", KeyCombo(UInt16($0))) }, system: (0..<60).map { system("系统 \($0)", KeyCombo(UInt16($0), .control)) })).open()
        few.scroll(by: -99)
        #expect(few.layout.scrolls && few.more == "固定按键、系统")
    }

    // MARK: 面板与收起

    @Test func 面板的样式() async throws {
        let desk = try Desk(Self.many())
        try await desk.open()
        let panel = try desk.panel, style = panel.style
        #expect(style.takesKeyboard && !style.hidesFromCapture && !style.closesOnEscape && style.closesOnResign && style.radius == 16)
        #expect(panel.canBecomeKey && !panel.canBecomeMain && panel.styleMask.contains(.nonactivatingPanel) && panel.sharingType == .readOnly)
        #expect(panel.collectionBehavior == [.moveToActiveSpace, .fullScreenAuxiliary, .transient] && panel.title == "全部快捷键")
    }
    @Test func 再触发一次收起_失去键盘也收起_什么都不留() async throws {
        let directory = Self.many()
        directory.outcome = .loaded(name: "画板", partial: true)
        let desk = try Desk(directory)
        for close in [{ _ = try await desk.bench.run("shortcuts.map.show") }, { try desk.panel.resignKey() }] as [() async throws -> Void] {
            directory.menuGate = nil
            let model = try await desk.open()
            directory.menuGate = Gate()
            model.type("截"); model.retry()
            #expect(await eventually { directory.menuGate!.arrivals == 1 })
            try await close()
            func isEmpty() -> Bool { model.snapshot == nil && model.list == nil && model.layout.columns.isEmpty && model.query.isEmpty && model.draft.isEmpty && model.hits == nil && !model.isReading }
            #expect(desk.component.panel == nil && isEmpty())
            directory.menuGate!.open()   // 迟到的菜单没人收
            try? await Task.sleep(for: .milliseconds(20))
            #expect(isEmpty())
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
    @Test func 开合都不存东西_以前存的各组展开与否不影响() async throws {
        struct Old: Codable, Equatable { var expanded = ["own", "system"] }
        let desk = try Desk(Self.many()), preferences = desk.hosts.vault.preferences("shortcuts.map", version: 1)
        try preferences.save(Old())
        let model = try await desk.open()
        #expect(model.row("新建") != nil && desk.directory.reads == 1)
        model.type("截")
        try desk.panel.close()
        #expect(try preferences.load(Old.self) { _, _ in throw ActionError.stale } == Old())
    }

    // MARK: 清单

    @Test func 清单() throws {
        let manifest = MapComponent.manifest, action = try #require(manifest.actions.first)
        #expect(manifest.actions.filter { $0.scope == .global }.count == 2 && action.id == "shortcuts.map.show" && action.title == "全部快捷键" && action.suggestedKey == nil)
        #expect(action.entries == [.menu, .search, .hotkey] && action.requires == [Capability.keyDirectory.id] && action.permissions.isEmpty)
        // 新绑的键默认「按一下」；「结束」是给松开用的。
        #expect(action.triggers == [.press, .hold] && action.controls == [.finish] && !action.prefersHold)
        #expect(manifest.optional == [Capability.reveal.id, Capability.permissions.id, Capability.preferences.id, Capability.shortcuts.id, Capability.commandHold.id])
        #expect(manifest.permissions == [.accessibility: "列出当前应用的快捷键"] && manifest.optionalPermissions == [.accessibility])
        let retry = try #require(manifest.actions.last)
        #expect(manifest.actions.count == 3 && retry.suggestedKey == KeyCombo(15, .command) && !retry.isListed && manifest.scopeTitles[retry.scope] == "全部快捷键")
        // 对齐开关的那个动作不出现在菜单、搜索与快捷键里。
        let sync = try #require(manifest.actions.first { $0.id == manifest.resume })
        #expect(sync.id == "shortcuts.map.sync" && sync.entries == [.resume, .settings] && sync.permissions.isEmpty && sync.controls.isEmpty)
        #expect(manifest.background == "开着「长按 ⌘ 显示」时，留意 ⌘ 键的按下和松开，不看别的键。" && manifest.storedData == ["长按 ⌘ 的开关"] && manifest.enabledByDefault)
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
