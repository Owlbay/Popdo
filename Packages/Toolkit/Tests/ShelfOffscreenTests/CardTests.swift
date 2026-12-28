import AppKit
@testable import CaptureShelf
import Contracts
import Testing
import ToolkitTestSupport
import Words

/// 用真的卡片与把手，窗口都建了不上屏。
extension Rig {
    static func real(without missing: Set<CapabilityID> = [], with others: [any Component.Type] = [], _ settings: (inout ShelfSettings) -> Void = { _ in }) throws -> Rig {
        try Rig(settings, without: missing, isReal: true, with: others)
    }
    var column: ShelfColumn { cards!.column }
    var panel: ShelfPanel { (rope ?? cards)!.panel }
    /// 看到的次序。
    var shownItems: [ShelfItem.ID] { column.cards.map(\.item.id) }
    var isColumnShown: Bool { cards.map { $0.isShown && $0.panel.contentView === $0.column } ?? false }
    var isTabShown: Bool { cards.map { $0.isShown && $0.panel.contentView === $0.tab } ?? false }
    func mouse(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    /// 按键，返回架子用没用上。
    @discardableResult func key(_ code: UInt16, _ text: String = "", _ flags: NSEvent.ModifierFlags = [], isRepeat: Bool = false) -> Bool {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: isRepeat, keyCode: code)!
        return panel.performKeyEquivalent(with: event)
    }
    /// 卡片中央在窗口里的位置。
    func middle(_ card: ShelfCard) -> CGPoint { card.convert(CGPoint(x: card.bounds.midX, y: card.bounds.midY), to: nil) }
}
/// 接手图片的两个动作：一个只是收下，一个收下后由它显示。
@MainActor final class Taker: Component {
    static let keep: ActionID = "test.taker.keep", own: ActionID = "test.taker.own"
    nonisolated static let manifest = ComponentManifest(id: "test.taker", title: "接手", summary: "", enabledByDefault: false, actions: [
        ActionDescriptor(id: "test.taker.own", title: "归它", symbol: "pin", accepts: [.image], entries: [.resultPanel], placement: .init(.primary, 1), replacesSource: true),
        ActionDescriptor(id: "test.taker.keep", title: "收下", accepts: [.image], entries: [.resultPanel], placement: .init(.primary, 2)),
    ])
    static var error: ActionError?
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        if case .image(let image) = call.input { image.release() }
        if let error = Self.error { throw error }
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}

@MainActor @Suite struct 卡片与把手的位置 {
    @Test(arguments: ShelfCorner.allCases) func 四个角都在可见区域内_离边十六点_最新的最靠角(corner: ShelfCorner) async throws {
        let rig = try Rig.real { $0.corner = corner }, area = Rig.main.visible
        for _ in 0..<3 { try await rig.add() }
        #expect(rig.isColumnShown && area.contains(rig.panel.frame) && rig.panel.frame.width == 168)
        #expect((corner.isRight ? area.maxX - rig.panel.frame.maxX : rig.panel.frame.minX - area.minX) == 16)
        #expect((corner.isTop ? area.maxY - rig.panel.frame.maxY : rig.panel.frame.minY - area.minY) == 16)
        let newestFirst = rig.shelf.items.map(\.id), fold = rig.column.foldTool.frame
        #expect(rig.shownItems == (corner.isTop ? newestFirst : newestFirst.reversed()))
        #expect(corner.isTop ? fold.minY == 0 : fold.maxY == rig.column.bounds.maxY)   // 收起按钮在角那一头
        #expect(rig.column.cards.allSatisfy { corner.isRight ? $0.frame.maxX == 168 : $0.frame.minX == 0 })

        rig.shelf.collapse()
        #expect(rig.isTabShown && rig.panel.frame.size == CGSize(width: 22, height: 56))
        #expect(corner.isRight ? rig.panel.frame.maxX == area.maxX : rig.panel.frame.minX == area.minX)
        #expect((corner.isTop ? area.maxY - rig.panel.frame.maxY : rig.panel.frame.minY - area.minY) == 96)
        await rig.settle()
    }
    @Test(arguments: [ShelfCorner.bottomRight, .topLeft]) func 超过六成高度就滚动_新来的滚到眼前_三十秒内保留位置(corner: ShelfCorner) async throws {
        let rig = try Rig.real { $0.corner = corner; $0.timeout = .never }, area = Rig.main.visible
        for _ in 0..<8 { try await rig.add() }
        let column = rig.column, clip = column.scroll.contentView
        func isSeen(_ card: ShelfCard) -> Bool { clip.bounds.insetBy(dx: -1, dy: -1).contains(card.frame) }
        func newest() -> ShelfCard { column.card(of: rig.shelf.items[0].id)! }
        func oldest() -> ShelfCard { column.card(of: rig.shelf.items.last!.id)! }
        #expect(column.fullHeight > area.height * 0.6 && rig.panel.frame.height == area.height * 0.6 && area.contains(rig.panel.frame))
        #expect(column.scroll.documentView!.frame.height > clip.bounds.height && isSeen(newest()) && !isSeen(oldest()))
        column.reveal(oldest())
        #expect(isSeen(oldest()) && !isSeen(newest()))
        rig.shelf.collapse(); rig.time.advance(.seconds(5)); rig.shelf.expand()
        #expect(isSeen(oldest()))
        rig.shelf.remove(rig.shelf.items[3])
        #expect(isSeen(oldest()) && column.cards.count == 7)
        rig.shelf.collapse(); rig.time.advance(.seconds(31)); rig.shelf.expand()
        #expect(isSeen(newest()))
        column.reveal(oldest())
        try await rig.add()
        #expect(isSeen(newest()))
        await rig.settle()
    }
    @Test func 图移走后窗口跟着变小_最后一张移走就都撤掉() async throws {
        let rig = try Rig.real(), first = try await rig.add(), second = try await rig.add()
        let tall = rig.panel.frame
        rig.shelf.remove(second)
        #expect(rig.panel.frame.height < tall.height && rig.panel.frame.minY == tall.minY && rig.shownItems == [first.id])
        rig.shelf.remove(first)
        #expect(rig.screen.shown.isEmpty && rig.screen.tellDialog == nil && rig.panel.contentView !== rig.column)
    }
    @Test func 再小再长的图也放得下两个按钮_长图取顶部一段() async throws {
        let rig = try Rig.real()
        for (width, height) in [(20, 10), (1600, 40), (300, 2400), (1440, 900)] { try await rig.add(width, height) }
        let sizes = rig.column.cards.map(\.frame.size)
        #expect(sizes == [CGSize(width: 76, height: 36), CGSize(width: 168, height: 36), CGSize(width: 168, height: 112), CGSize(width: 168, height: 105)])
        await rig.settle()
    }
}

@MainActor @Suite struct 卡片与把手的显示 {
    @Test func 把手样式_自动来的只加张数_主动放上的展开() async throws {
        let rig = try Rig.real { $0.style = .tab }
        try await rig.add()
        #expect(rig.isTabShown && rig.cards?.tab.count == 1 && rig.screen.said == ["已放上拖放架"])
        try await rig.add()
        #expect(rig.isTabShown && rig.cards?.tab.accessibilityLabel() == "拖放架，2 张" && rig.cards?.tab.accessibilityValue() as? String == "2" && rig.cards?.tab.accessibilityRole() == .button)
        try await rig.add(from: .selectionToolbar)
        #expect(rig.isColumnShown && rig.column.cards.count == 3)
        rig.shelf.collapse()
        #expect(rig.isTabShown && rig.cards?.tab.accessibilityPerformPress() == true && rig.isColumnShown)
        rig.column.foldTool.button.sendAction(rig.column.foldTool.button.action, to: rig.column.foldTool.button.target)
        #expect(rig.isTabShown)
        await rig.settle()
    }
    @Test func 截图时连把手一起藏起_收起幕布后照旧() async throws {
        let rig = try Rig.real()
        try await rig.add(); rig.shelf.collapse()
        let lift = rig.bench.curtain.draw()
        #expect(rig.screen.shown.isEmpty)
        lift()
        #expect(rig.isTabShown && rig.screen.shown.count == 1)
        await rig.settle()
    }
    @Test func 有询问窗时降一层排在它后面_收起后回到最前() async throws {
        let rig = try Rig.real()
        try await rig.add()
        #expect(rig.panel.level == .floating && rig.screen.belows == [nil])
        rig.screen.tellDialog?(42)
        #expect(rig.panel.level == .normal && rig.screen.belows.last == 42)
        rig.panel.onPress()                                       // 点它会提到最前，立即回去
        #expect(rig.screen.belows == [nil, 42, 42])
        rig.screen.tellDialog?(nil)
        #expect(rig.panel.level == .floating && rig.screen.belows == [nil, 42, 42, nil])
        await rig.settle()
    }
    @Test func 指针在上面才出两个按钮_并且不计时() async throws {
        let rig = try Rig.real()
        try await rig.add(); try await rig.add()
        let top = rig.column.cards[0], bottom = rig.column.cards[1]
        rig.pointer = rig.panel.convertPoint(toScreen: rig.middle(top))
        rig.column.onPointer(true)
        #expect(!top.removeTool.isHidden && !top.moreTool.isHidden && bottom.removeTool.isHidden && rig.time.pending.isEmpty)
        // 名称在悬停提示与旁白里；本应用不在前台时提示也要出来。
        #expect(top.removeTool.button.toolTip == "移除（⌫）" && top.moreTool.button.toolTip == "更多（⌘K）" && rig.panel.allowsToolTipsWhenApplicationIsInactive)
        rig.column.onPointer(false)
        #expect(top.removeTool.isHidden && rig.time.pending == [.seconds(10)])
        // 收起再展开时指针本来就在上面，也算。
        rig.shelf.collapse(); rig.shelf.expand()
        #expect(top.isHovered && rig.time.pending.isEmpty)
        top.removeTool.button.sendAction(top.removeTool.button.action, to: top.removeTool.button.target)
        #expect(rig.shownItems == [bottom.item.id] && rig.screen.said.last == "已移出拖放架")
        await rig.settle()
    }
    @Test func 浮窗不激活不抢键盘_到处都看得见() async throws {
        let rig = try Rig.real()
        try await rig.add()
        #expect(!rig.panel.canBecomeKey && !rig.panel.canBecomeMain && rig.panel.styleMask.contains(.nonactivatingPanel) && !rig.panel.isOpaque && rig.panel.hasShadow)
        #expect(rig.panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]) && !rig.panel.hidesOnDeactivate && rig.screen.keyed.isEmpty)
        await rig.settle()
    }
}

@MainActor @Suite struct 拖出 {
    @Test func 按下前没有文件_按下后有_拖过四点交出那个文件_只许复制() async throws {
        let rig = try Rig.real(), item = try await rig.add(300, 200)
        await rig.settle()
        let card = rig.column.cards[0], start = rig.middle(card)
        #expect(rig.files.isEmpty)
        card.mouseDown(with: rig.mouse(.leftMouseDown, start))
        #expect(!card.isWaiting)
        #expect(await eventually { rig.files.count == 1 && !rig.entries.contains { $0.contains("写临时") } })
        for _ in 0..<5 { await Task.yield() }
        card.mouseDragged(with: rig.mouse(.leftMouseDragged, CGPoint(x: start.x + 3, y: start.y)))
        #expect(rig.screen.lifts.isEmpty)
        #expect(await eventually { card.mouseDragged(with: rig.mouse(.leftMouseDragged, CGPoint(x: start.x + 5, y: start.y))); return rig.screen.lifts.count == 1 })
        let lift = rig.screen.lifts[0], url = try #require(lift.item.item as? NSURL) as URL
        #expect(url.isFileURL && url.resolvingSymlinksInPath() == rig.files[0].resolvingSymlinksInPath() && url.lastPathComponent == "\(item.fileName).png")
        #expect(lift.source.draggingSession(NSDraggingSession(), sourceOperationMaskFor: .outsideApplication) == .copy)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 300 && image.height == 200)
        // 图留在架子上；再动不会起第二次。
        card.mouseDragged(with: rig.mouse(.leftMouseDragged, CGPoint(x: start.x + 50, y: start.y)))
        #expect(rig.screen.lifts.count == 1 && rig.shelf.items.count == 1)
    }
    @Test func 拖起后变淡不接鼠标_结束零点三秒后换一扇新窗恢复() async throws {
        let rig = try Rig.real()
        try await rig.add(); await rig.settle()
        let card = rig.column.cards[0], start = rig.middle(card), first = rig.panel
        card.mouseDown(with: rig.mouse(.leftMouseDown, start))
        #expect(await eventually { card.mouseDragged(with: rig.mouse(.leftMouseDragged, CGPoint(x: start.x + 9, y: start.y))); return rig.screen.lifts.count == 1 })
        #expect(abs(first.alphaValue - 0.3) < 0.01 && first.ignoresMouseEvents && rig.time.pending.isEmpty)
        (rig.screen.lifts[0].source as? ShelfDrag)?.end()
        rig.time.advance(.milliseconds(200))
        #expect(rig.panel === first && first.ignoresMouseEvents)
        rig.time.advance(.milliseconds(100))
        #expect(rig.panel !== first && rig.panel.alphaValue == 1 && !rig.panel.ignoresMouseEvents && rig.isColumnShown)
        #expect(rig.screen.shown == [rig.panel] && rig.time.pending == [.seconds(10)])
    }
    @Test func 拖着时图被清空_拖完不出错() async throws {
        let rig = try Rig.real()
        try await rig.add(); await rig.settle()
        let card = rig.column.cards[0], start = rig.middle(card)
        card.mouseDown(with: rig.mouse(.leftMouseDown, start))
        #expect(await eventually { card.mouseDragged(with: rig.mouse(.leftMouseDragged, CGPoint(x: start.x + 9, y: start.y))); return rig.screen.lifts.count == 1 })
        rig.shelf.removeAll()
        (rig.screen.lifts[0].source as? ShelfDrag)?.end()
        rig.time.advance(.seconds(1))
        #expect(rig.screen.shown.isEmpty && rig.files.count == 1)   // 文件照旧留 10 分钟
    }
    @Test func 没编码完时转圈_松手就作废() async throws {
        let rig = try Rig.real()
        try await rig.add(2400, 1600)
        let card = rig.column.cards[0], start = rig.middle(card)
        card.mouseDown(with: rig.mouse(.leftMouseDown, start))
        #expect(card.isWaiting)
        card.mouseDragged(with: rig.mouse(.leftMouseDragged, CGPoint(x: start.x + 9, y: start.y)))
        card.mouseUp(with: rig.mouse(.leftMouseUp, start))
        #expect(!card.isWaiting)
        await rig.settle()
        for _ in 0..<20 { await Task.yield() }
        card.mouseDragged(with: rig.mouse(.leftMouseDragged, CGPoint(x: start.x + 20, y: start.y)))
        #expect(rig.screen.lifts.isEmpty && rig.files.isEmpty)
    }
    @Test func 按着时图被移走_不起拖也不报错() async throws {
        let rig = try Rig.real()
        try await rig.add(2400, 1600); try await rig.add()
        let card = rig.column.cards[0], start = rig.middle(card)
        card.mouseDown(with: rig.mouse(.leftMouseDown, start))
        rig.shelf.remove(card.item)
        #expect(await eventually { !card.isWaiting })
        card.mouseDragged(with: rig.mouse(.leftMouseDragged, CGPoint(x: start.x + 9, y: start.y)))
        #expect(rig.screen.lifts.isEmpty && rig.screen.said.last == "已移出拖放架")
        await rig.settle()
    }
    @Test func 没有数据目录就不能拖_提示写明原因() async throws {
        let rig = try Rig.real(without: [Capability.dataFolder.id])
        try await rig.add(); await rig.settle()
        let card = rig.column.cards[0], start = rig.middle(card)
        card.mouseDown(with: rig.mouse(.leftMouseDown, start))
        card.mouseDragged(with: rig.mouse(.leftMouseDragged, CGPoint(x: start.x + 9, y: start.y)))
        #expect(rig.screen.lifts.isEmpty && !card.isWaiting && card.toolTip == "没有地方存临时图片，不能拖出")
        #expect(!rig.shelf.acts.menu(for: card.item).map(\.title).contains("复制为文件"))
    }
    @Test func 关掉组件时等着的文件一起作废() async throws {
        let rig = try Rig.real()
        try await rig.add(2400, 1600)
        rig.column.cards[0].mouseDown(with: rig.mouse(.leftMouseDown, .zero))
        try await rig.bench.runtime.disable([Rig.id])
        #expect(rig.isClean && rig.entries.isEmpty && rig.screen.shown.isEmpty && rig.time.pending.isEmpty && rig.bench.failures.isEmpty)
    }
}

/// `Taker.error` 是共用的，所以一条一条来。
@MainActor @Suite(.serialized) struct 菜单 {
    private func titles(_ rig: Rig) -> [String] { rig.shelf.acts.menu(for: rig.shelf.items[0]).map { $0.isSeparatorItem ? "—" : $0.title } }
    private func choose(_ title: String, _ rig: Rig) throws { try #require(rig.shelf.acts.menu(for: rig.shelf.items[0]).first { $0.title == title } as? ShelfMenuItem).run() }

    @Test func 交接的几项随对方开关增减_次序照声明() async throws {
        let rig = try Rig.real(with: [Taker.self])
        try await rig.add()
        #expect(titles(rig) == ["复制", "复制为文件", "保存…", "—", "移除"])
        try rig.bench.runtime.enable(["test.taker"])
        #expect(titles(rig) == ["复制", "复制为文件", "保存…", "—", "归它", "收下", "—", "移除"])
        try await rig.bench.runtime.disable(["test.taker"])
        #expect(titles(rig) == ["复制", "复制为文件", "保存…", "—", "移除"])
        await rig.settle()
    }
    @Test func 由对方显示的成功后移出_别的留着_失败也留着并说明() async throws {
        let rig = try Rig.real(with: [Taker.self]); defer { Taker.error = nil }
        try rig.bench.runtime.enable(["test.taker"])
        try await rig.add(); try await rig.add()
        await rig.settle()
        try choose("收下", rig)
        #expect(await eventually { rig.entries.count == 4 })   // 两张各有缩略图与字节，交出去的那份已放掉
        #expect(rig.shelf.items.count == 2)
        Taker.error = .failed(.internalError, "接不了")
        try choose("归它", rig)
        #expect(await eventually { rig.screen.said.last == "接不了" })
        #expect(rig.shelf.items.count == 2)
        Taker.error = nil
        let kept = rig.shelf.items[1]
        try choose("归它", rig)
        #expect(await eventually { rig.shelf.items.count == 1 })
        #expect(rig.shelf.items[0] === kept)
        #expect(await eventually { rig.entries.count == 2 })
    }
    @Test func 复制只写一次_复制为文件是拖出的那个文件() async throws {
        let rig = try Rig.real()
        try await rig.add(300, 200); await rig.settle()
        try choose("复制", rig)
        #expect(await eventually { rig.screen.said.last == "已复制" })
        #expect(rig.bench.clipboard.writes == [.image] && rig.bench.clipboard.image?.width == 300 && rig.files.isEmpty)
        try choose("复制为文件", rig)
        #expect(await eventually { rig.bench.clipboard.writes == [.image, .file] })
        let file = try await rig.shelf.file(for: rig.shelf.items[0])
        #expect(rig.files.map(\.lastPathComponent) == [file.lastPathComponent])
        #expect(await eventually { rig.entries.count == 2 })
    }
    @Test func 保存用同样的名字_面板开着时不再开第二个_失败写明原因() async throws {
        let rig = try Rig.real(), item = try await rig.add()
        await rig.settle()
        let gate = Gate(); rig.bench.files.panel = gate
        try choose("保存…", rig)
        #expect(await eventually { rig.bench.files.names == [item.fileName] })
        #expect(rig.shelf.acts.menu(for: item).first { $0.title == "保存…" }?.isEnabled == false)
        rig.shelf.acts.save(item)
        gate.open()
        #expect(await eventually { rig.screen.said.last == "已保存" })
        #expect(rig.bench.files.saved.count == 1 && rig.bench.files.names.count == 1)
        rig.bench.files.panel = nil; rig.bench.files.error = .failed(.diskFull, "磁盘已满")
        try choose("保存…", rig)
        #expect(await eventually { rig.screen.said.last == "磁盘已满" })
        #expect(rig.shelf.items.count == 1)
    }
    @Test func 右键与更多按钮弹同一份_开着时不计时() async throws {
        let rig = try Rig.real()
        try await rig.add()
        let card = rig.column.cards[0]
        var pending: [Duration]?
        rig.screen.onMenu = { _ in pending = rig.time.pending }
        card.rightMouseDown(with: rig.mouse(.rightMouseDown, rig.middle(card)))
        #expect(pending == [] && rig.time.pending == [.seconds(10)])
        card.moreTool.button.sendAction(card.moreTool.button.action, to: card.moreTool.button.target)
        card.mouseDown(with: rig.mouse(.leftMouseDown, rig.middle(card), .control))
        #expect(rig.screen.menus.count == 3 && Set(rig.screen.menus.map { $0.items.map(\.title) }).count == 1 && rig.files.isEmpty)
        await rig.settle()
    }
}

@MainActor @Suite struct 键盘与旁白 {
    @Test func 用命令才拿键盘_Esc交还_架子不收起() async throws {
        let rig = try Rig.real()
        try await rig.add(); try await rig.add(); rig.shelf.collapse()
        #expect(!rig.panel.canBecomeKey)
        try await rig.bench.run(ShelfComponent.focus)
        #expect(rig.isColumnShown && rig.panel.canBecomeKey && rig.screen.keyed.last === rig.panel && rig.time.pending.isEmpty)
        #expect(rig.column.cards.map(\.isSelected) == [false, true] && rig.panel.firstResponder === rig.column.cards[1])   // 从最新的开始
        #expect(rig.key(53))
        #expect(!rig.panel.canBecomeKey && rig.isColumnShown && rig.screen.shown == [rig.panel] && rig.column.cards.allSatisfy { !$0.isSelected } && rig.time.pending == [.seconds(10)])
        #expect(!rig.key(8, "c", .command) && rig.bench.clipboard.writes.isEmpty)   // 交还后不再认键
        await rig.settle()
    }
    @Test func 方向键换图_到头停住_移除后落到相邻的() async throws {
        let rig = try Rig.real()
        for _ in 0..<3 { try await rig.add() }
        try await rig.bench.run(ShelfComponent.focus)
        func at() -> Int? { rig.column.cards.firstIndex(where: \.isSelected) }
        #expect(at() == 2)
        rig.key(125); #expect(at() == 2)
        rig.key(126); #expect(at() == 1)
        rig.key(126); rig.key(126, isRepeat: true); #expect(at() == 0)
        #expect(!rig.key(123) && !rig.key(124))
        rig.key(125); #expect(at() == 1)
        rig.key(51, isRepeat: true); #expect(rig.shelf.items.count == 3)   // 按住不放不会一路删下去
        let gone = rig.column.cards[1].item
        rig.key(51)
        #expect(rig.shelf.items.count == 2 && !rig.shownItems.contains(gone.id) && at() != nil)
        rig.key(51); rig.key(51)
        #expect(rig.shelf.items.isEmpty && rig.screen.shown.isEmpty)
    }
    @Test func 复制_保存_菜单各有按键() async throws {
        let rig = try Rig.real(), item = try await rig.add()
        await rig.settle()
        try await rig.bench.run(ShelfComponent.focus)
        rig.key(8, "c", .command)
        #expect(await eventually { rig.bench.clipboard.writes == [.image] })
        rig.key(36, "\r")
        #expect(await eventually { rig.bench.clipboard.writes == [.image, .image] })
        rig.key(1, "s", .command)
        #expect(await eventually { rig.bench.files.names == [item.fileName] })
        rig.key(40, "k", .command); rig.key(110)
        #expect(rig.screen.menus.count == 2)
        #expect(!rig.key(7, "x", .command))
        #expect(await eventually { rig.entries.count == 2 })
    }
    @Test func 键盘在上面时收起或失去键盘就交还() async throws {
        let rig = try Rig.real()
        try await rig.add()
        try await rig.bench.run(ShelfComponent.focus)
        rig.shelf.collapse()
        #expect(rig.isTabShown && !rig.panel.canBecomeKey)
        try await rig.bench.run(ShelfComponent.focus)
        rig.panel.onBlur()
        #expect(!rig.panel.canBecomeKey && rig.isColumnShown && rig.time.pending == [.seconds(10)])
        await rig.settle()
    }
    @Test func 登记的固定键() {
        let keys = ShelfComponent.manifest.actions.filter { $0.scope == .shelf }
        #expect(keys.map(\.title) == ["选择", "选择", "选择", "选择", "复制", "复制", "保存", "移除", "更多", "交还键盘"] && keys.allSatisfy { $0.entries.isEmpty })
        #expect(ShelfComponent.manifest.scopeTitles == [.shelf: "拖放架"])
    }
    @Test func 列表与每张图的名称_自定义操作同菜单() async throws {
        let rig = try Rig.real(), item = try await rig.add(1440, 900)
        await rig.settle()
        let card = rig.column.cards[0], list = try #require(rig.column.scroll.documentView)
        #expect(list.accessibilityRole() == .list && list.accessibilityLabel() == "拖放架" && list.accessibilityChildren()?.first as? ShelfCard === card && rig.panel.title == "拖放架")
        #expect(card.accessibilityLabel() == "截图 \(Words.date(rig.date, .dateTime.hour().minute()))（1440 × 900）")
        #expect(card.accessibilityHelp()?.contains("复制为文件") == true && card.accessibilityChildren()?.isEmpty == true)
        #expect(card.accessibilityCustomActions()?.map(\.name) == ["复制", "复制为文件", "保存…", "移除"])
        #expect(card.accessibilityPerformShowMenu() && rig.screen.menus.count == 1)
        #expect(card.accessibilityCustomActions()?.last?.handler?() == true && !rig.shelf.items.contains { $0 === item })
    }
    @Test func 上架_挤掉_清空各念一句_展开收起不念() async throws {
        let rig = try Rig.real()
        for _ in 0..<21 { try await rig.add() }
        #expect(rig.screen.said.suffix(2) == ["已放上拖放架", "拖放架满了，移出最旧的 1 张"])
        let count = rig.screen.said.count
        rig.shelf.collapse(); rig.shelf.expand()
        #expect(rig.screen.said.count == count)
        rig.shelf.removeAll()
        #expect(rig.screen.said.last == "已清空拖放架")
    }
    @Test func 结果提示在那张图旁边_几秒后消失_截图时撤掉() async throws {
        let rig = try Rig.real { $0.timeout = .never }, item = try await rig.add()
        await rig.settle()
        rig.shelf.notify("已复制", on: item)
        let toast = try #require(rig.screen.shown.last)
        #expect(toast !== rig.panel && toast.ignoresMouseEvents && Rig.main.visible.contains(toast.frame) && toast.frame.intersects(rig.panel.frame))
        #expect(rig.time.pending == [.milliseconds(1500)])
        rig.shelf.report(.cancelled, on: item)
        #expect(rig.screen.said.last == "已复制")
        let lift = rig.bench.curtain.draw()
        #expect(rig.time.pending.isEmpty)
        rig.shelf.report(.busy(nil, nil), on: item)
        #expect(rig.screen.said.last == "已复制")
        lift()
    }
}
