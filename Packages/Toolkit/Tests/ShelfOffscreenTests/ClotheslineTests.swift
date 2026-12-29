import AppKit
@testable import CaptureShelf
import Contracts
import Testing
import ToolkitTestSupport

/// 三种顶边不一样的屏，都是 1000 × 800，菜单栏高 30。
private let edges: [(name: String, screen: ShelfScreen, strip: CGFloat)] = {
    let frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
    return [
        ("刘海屏", ShelfScreen(id: 7, scale: 2, frame: frame, visible: CGRect(x: 0, y: 60, width: 1000, height: 702), safeTop: 37, menuBar: 30), 38),
        ("刘海屏上的全屏应用", ShelfScreen(id: 7, scale: 2, frame: frame, visible: frame, safeTop: 37, menuBar: 30), 37),
        ("菜单栏自动隐藏", ShelfScreen(id: 7, scale: 2, frame: frame, visible: frame, menuBar: 30), 30),
        ("没有菜单栏的副屏", ShelfScreen(id: 7, scale: 1, frame: frame.offsetBy(dx: -1000, dy: 300), visible: frame.offsetBy(dx: -1000, dy: 300), menuBar: 30), 30),
    ]
}()

/// 用真的晾衣绳，窗口都建了不上屏。
extension Rig {
    static func hung(_ settings: (inout ShelfSettings) -> Void = { _ in }) throws -> Rig { try real { $0.style = .clothesline; settings(&$0) } }
    var line: ShelfLine { rope!.line }
    /// 绳子那扇窗。
    var string: ShelfPanel { rope!.underlay! }
    var isHung: Bool { rope.map { $0.isShown && screen.shown.contains($0.panel) && screen.shown.contains($0.underlay!) } ?? false }
    /// 什么都没显示。
    var isBare: Bool { screen.shown.isEmpty }
    static func top(_ screen: ShelfScreen, _ depth: CGFloat = 0) -> CGPoint { CGPoint(x: screen.frame.minX + 300, y: screen.frame.maxY - depth) }
}

@MainActor @Suite struct 晾衣绳的位置 {
    @Test(arguments: edges.indices) func 绳子与缩略图都不进菜单栏那一条(_ index: Int) async throws {
        let (name, screen, strip) = edges[index], rig = try Rig.hung()
        rig.screens = [screen]
        try await rig.add(); try await rig.add()
        let bottom = screen.frame.maxY - strip
        #expect(screen.barBottom == bottom && rig.isHung && rig.string.frame.maxY == bottom && rig.panel.frame.maxY == bottom, "\(name)")
        #expect(rig.string.frame.minX == screen.frame.minX && rig.string.frame.width == screen.frame.width, "\(name)")
        let bar = CGRect(x: screen.frame.minX, y: bottom, width: screen.frame.width, height: strip)
        #expect(rig.screen.shown.allSatisfy { !$0.frame.intersects(bar) && screen.frame.contains($0.frame) }, "\(name)")
        await rig.settle()
    }
    @Test func 由新到旧从左往右_整排居中_夹子夹在中间() async throws {
        let rig = try Rig.hung()
        try await rig.add(300, 200); try await rig.add(20, 10); try await rig.add(300, 2400)
        #expect(rig.line.cards.map(\.item.id) == rig.shelf.items.map(\.id))
        let places = rig.line.cards.map { rig.panel.convertToScreen($0.convert($0.bounds, to: nil)) }
        #expect(zip(places, places.dropFirst()).allSatisfy { $1.minX - $0.maxX == ShelfLayout.hangGap } && Set(places.map(\.maxY)).count == 1)
        #expect(abs((places[0].minX + places[2].maxX) / 2 - Rig.main.visible.midX) <= 1)
        for card in rig.line.cards {
            let clip = try #require(rig.line.clips[card.item.id])
            #expect(abs(clip.frame.midX - card.frame.midX) <= 1 && clip.frame.maxY > card.frame.minY && clip.frame.minY < ShelfLayout.ropeHeight / 2)
        }
        // 收起按钮在最旧的那张右边，不压着它。
        #expect(rig.panel.convertToScreen(rig.line.foldTool.convert(rig.line.foldTool.bounds, to: nil)).minX > places[2].maxX)
        rig.shelf.remove(rig.shelf.items[1])
        #expect(rig.line.clips.count == 2 && rig.line.clips.values.allSatisfy { $0.superview != nil })
        await rig.settle()
    }
    @Test func 放不下就横向滚动_露不全的那端渐隐_新来的滚到眼前() async throws {
        let rig = try Rig.hung { $0.timeout = .never }
        for _ in 0..<7 { try await rig.add(300, 200) }
        let line = rig.line, clip = line.scroll.contentView, cards = line.cards, area = Rig.main.visible
        func isSeen(_ card: ShelfCard) -> Bool { clip.bounds.insetBy(dx: -1, dy: -1).contains(card.frame) }
        #expect(rig.panel.frame.minX == area.minX + 16 && rig.panel.frame.maxX == area.maxX - 16)
        #expect(isSeen(cards[0]) && !isSeen(cards[6]) && line.fadedEnds == (false, true) && line.scroll.layer?.mask != nil)
        line.reveal(cards[3])
        #expect(isSeen(cards[3]) && line.fadedEnds == (true, true))
        // 普通滚轮只有上下：往下滚到最旧的，往上滚回来。
        let sideways = try #require(line.scroll as? ShelfSideways)
        sideways.roll(-5000)
        #expect(isSeen(cards[6]) && line.fadedEnds == (true, false))
        try await rig.add()
        #expect(isSeen(line.cards[0]) && line.fadedEnds == (false, true))
        for item in rig.shelf.items.dropFirst(2) { rig.shelf.remove(item) }
        #expect(line.fadedEnds == (false, false) && line.scroll.layer?.mask == nil)
        await rig.settle()
    }
}

@MainActor @Suite struct 晾衣绳的显示 {
    @Test func 来了新图就落下_到点整条收走_不留把手() async throws {
        let rig = try Rig.hung()
        try await rig.add()
        #expect(rig.isHung && rig.screen.shown.last === rig.panel && rig.time.pending == [.seconds(10)])   // 夹子压在绳子上
        rig.time.advance(.seconds(10))
        #expect(rig.isBare && rig.shelf.items.count == 1)
        try await rig.bench.run(ShelfComponent.toggle)
        #expect(rig.isHung)
        rig.line.foldTool.button.sendAction(rig.line.foldTool.button.action, to: rig.line.foldTool.button.target)
        #expect(rig.isBare)
        await rig.settle()
    }
    @Test func 绳子不接鼠标_夹子当作那张图() async throws {
        let rig = try Rig.hung(), item = try await rig.add()
        await rig.settle()
        #expect(rig.string.ignoresMouseEvents && !rig.string.canBecomeKey && !rig.panel.ignoresMouseEvents && !rig.panel.canBecomeKey)
        let clip = try #require(rig.line.clips[item.id])
        clip.rightMouseDown(with: rig.mouse(.rightMouseDown, .zero))
        #expect(rig.screen.menus.count == 1)
        clip.mouseDown(with: rig.mouse(.leftMouseDown, .zero))
        #expect(await eventually { clip.mouseDragged(with: rig.mouse(.leftMouseDragged, CGPoint(x: 9, y: 0))); return rig.screen.lifts.count == 1 })
        // 拖着时绳子一起变淡，拖完一起恢复。
        #expect(abs(rig.string.alphaValue - 0.3) < 0.01 && abs(rig.panel.alphaValue - 0.3) < 0.01)
        (rig.screen.lifts[0].source as? ShelfDrag)?.end()
        rig.time.advance(.milliseconds(300))
        #expect(rig.string.alphaValue == 1 && rig.panel.alphaValue == 1 && rig.isHung && rig.screen.shown.count == 2 && rig.screen.shown.last === rig.panel)
    }
    @Test func 截图时整条藏起_有询问窗时两扇都排在它后面() async throws {
        let rig = try Rig.hung()
        try await rig.add()
        let lift = rig.bench.curtain.draw()
        #expect(rig.isBare)
        lift()
        #expect(rig.isHung)
        rig.screen.tellDialog?(42)
        #expect(rig.isHung && rig.string.level == .normal && rig.panel.level == .normal && rig.screen.belows.suffix(2) == [42, 42] && rig.screen.shown.last === rig.panel)
        rig.screen.tellDialog?(nil)
        #expect(rig.string.level == .floating && rig.panel.level == .floating)
        await rig.settle()
    }
    @Test func 左右键换图_上下键不管_Esc交还后绳子还在() async throws {
        let rig = try Rig.hung()
        for _ in 0..<3 { try await rig.add() }
        rig.shelf.collapse()
        try await rig.bench.run(ShelfComponent.focus)
        func at() -> Int? { rig.line.cards.firstIndex(where: \.isSelected) }
        #expect(rig.isHung && rig.panel.canBecomeKey && at() == 0)   // 最新的在最左
        rig.key(123); #expect(at() == 0)
        rig.key(124); rig.key(124); #expect(at() == 2)
        rig.key(123); #expect(at() == 1)
        #expect(!rig.key(125) && !rig.key(126))
        #expect(rig.key(53) && !rig.panel.canBecomeKey && rig.isHung && rig.time.pending == [.seconds(10)])
        // 键盘还在上面时收起，绳子也要一起走。
        try await rig.bench.run(ShelfComponent.focus)
        rig.shelf.collapse()
        #expect(rig.isBare)
        await rig.settle()
    }
    @Test func 落下与摆动_减弱动态效果开着时都没有() async throws {
        // 没上屏的图层，动画下一拍就被系统清掉，所以要在当场看：截图期间来的，幕布一收就露面。
        func arrive(_ isStill: Bool) async throws -> Rig {
            let rig = try Rig.hung()
            rig.screen.isStill = isStill
            let lift = rig.bench.curtain.draw()
            try await rig.add(); await rig.settle()
            #expect(rig.isBare)
            lift()
            #expect(rig.isHung)
            return rig
        }
        func keys(_ view: NSView?) -> [String] { view?.layer?.animationKeys() ?? [] }
        let still = try await arrive(true)
        #expect(keys(still.line.cards[0]).isEmpty && keys(still.line).isEmpty && keys(still.string.contentView).isEmpty)
        let rig = try await arrive(false), card = rig.line.cards[0]
        #expect(keys(card) == ["swing"] && keys(rig.line) == ["fall"] && keys(rig.string.contentView) == ["fall"])
        // 从上面落下来：起点高出一整扇窗，终点是原处。
        let fall = try #require(rig.line.layer?.animation(forKey: "fall") as? CABasicAnimation)
        #expect(fall.fromValue as? CGFloat == rig.panel.frame.height && fall.toValue as? Int == 0)
        // 夹着的那一点不动，下沿左右摆。
        let sheet = try #require(card.superview), layer = try #require(card.layer), tilt = ShelfLine.tilt(card, by: 0.06)
        func moved(_ point: CGPoint) -> CGFloat {
            let place = sheet.convertToLayer(sheet.convert(point, from: card)), now = CGPoint(x: place.x - layer.position.x, y: place.y - layer.position.y).applying(CATransform3DGetAffineTransform(tilt))
            return hypot(now.x + layer.position.x - place.x, now.y + layer.position.y - place.y)
        }
        #expect(moved(CGPoint(x: card.bounds.midX, y: card.bounds.maxY)) < 0.01 && moved(CGPoint(x: card.bounds.midX, y: 0)) > 3)
        rig.shelf.collapse(); rig.shelf.expand()                         // 再落一次，没有新图就不摆
        #expect(keys(rig.line) == ["fall"])
    }
}

@MainActor @Suite struct 屏幕顶边 {
    /// 有一张图、收起着。
    private func folded(_ settings: (inout ShelfSettings) -> Void = { _ in }) async throws -> Rig {
        let rig = try Rig.hung(settings)
        try await rig.add(); await rig.settle()
        rig.shelf.collapse()
        #expect(rig.isBare && rig.time.pending.isEmpty)
        return rig
    }
    @Test func 停满零点四秒才落下_挪开重新算() async throws {
        let rig = try await folded(), top = Rig.top(Rig.main)
        rig.move(to: top)
        rig.time.advance(.milliseconds(399))
        #expect(rig.isBare)
        rig.move(to: Rig.top(Rig.main, 3))                               // 离开最上面 2 点就不算了
        #expect(rig.time.pending.isEmpty)
        rig.time.advance(.seconds(1))
        rig.move(to: top); rig.time.advance(.milliseconds(200))
        rig.move(to: CGPoint(x: top.x + 80, y: top.y - 2))               // 贴着顶边左右挪，接着算
        rig.time.advance(.milliseconds(199))
        #expect(rig.isBare)
        rig.time.advance(.milliseconds(1))
        #expect(rig.isHung && rig.time.pending.isEmpty)                  // 指针还在菜单栏那一条里，不计时
    }
    @Test func 按着鼠标键不落下() async throws {
        let rig = try await folded(), top = Rig.top(Rig.main)
        rig.isPressed = true
        rig.move(to: top); rig.time.advance(.seconds(2))
        #expect(rig.isBare && rig.time.pending.isEmpty)
        rig.isPressed = false
        rig.move(to: top); rig.time.advance(.milliseconds(200))
        rig.isPressed = true                                             // 停到一半按下去
        rig.time.advance(.seconds(1))
        #expect(rig.isBare)
        rig.isPressed = false
        rig.move(to: top); rig.time.advance(.milliseconds(200))
        rig.pointer = CGPoint(x: 300, y: 300)                            // 按着拖走的收不到，到点再看一眼
        rig.time.advance(.seconds(1))
        #expect(rig.isBare)
    }
    @Test(arguments: [ShelfTimeout.ten, .never]) func 离开满零点四秒收起_不看自动收起的时长(_ timeout: ShelfTimeout) async throws {
        let rig = try await folded { $0.timeout = timeout }
        rig.move(to: Rig.top(Rig.main)); rig.time.advance(.milliseconds(400))
        let card = rig.line.cards[0], middle = rig.panel.convertPoint(toScreen: rig.middle(card))
        rig.move(to: CGPoint(x: 700, y: rig.string.frame.minY + 1))      // 绳子上，离缩略图很远
        rig.time.advance(.seconds(20))
        rig.move(to: middle)
        #expect(card.isHovered)
        rig.time.advance(.seconds(20))
        #expect(rig.isHung)
        rig.move(to: CGPoint(x: 700, y: rig.string.frame.minY - 10))
        rig.time.advance(.milliseconds(399))
        #expect(rig.isHung)
        rig.move(to: middle); rig.time.advance(.seconds(1))              // 及时回来就不收
        #expect(rig.isHung)
        rig.move(to: CGPoint(x: 400, y: 100)); rig.time.advance(.milliseconds(400))
        #expect(rig.isBare && rig.time.pending.isEmpty && rig.shelf.items.count == 1)
    }
    @Test func 在哪块屏的顶边停留就落在哪块屏() async throws {
        let rig = try await folded()
        rig.move(to: Rig.top(Rig.side)); rig.time.advance(.milliseconds(300))
        rig.move(to: Rig.top(Rig.main)); rig.time.advance(.milliseconds(300))   // 换了屏，重新算
        #expect(rig.isBare)
        rig.time.advance(.milliseconds(100))
        #expect(rig.isHung && Rig.main.frame.contains(rig.string.frame) && Rig.main.frame.contains(rig.panel.frame))
        rig.move(to: CGPoint(x: 400, y: 100)); rig.time.advance(.milliseconds(400))
        rig.move(to: Rig.top(Rig.side)); rig.time.advance(.milliseconds(400))
        #expect(rig.isHung && Rig.side.frame.contains(rig.string.frame) && Rig.side.frame.contains(rig.panel.frame))
    }
    @Test func 新图落下的照平时计时_离开不收() async throws {
        let rig = try Rig.hung()
        try await rig.add(); await rig.settle()
        rig.move(to: Rig.top(Rig.main)); rig.move(to: CGPoint(x: 400, y: 100))
        #expect(rig.time.pending == [.seconds(10)])
        rig.time.advance(.seconds(9))
        #expect(rig.isHung)
        rig.time.advance(.seconds(1))
        // 顶边展开以后又来了新图，也照平时计时。
        rig.move(to: Rig.top(Rig.main)); rig.time.advance(.milliseconds(400))
        #expect(rig.isHung)
        rig.pointer = CGPoint(x: 400, y: 100)
        try await rig.add()
        #expect(rig.isHung && rig.time.pending == [.seconds(10)])
        await rig.settle()
    }
    @Test func 顶边展开后用键盘_交还键盘时不马上收() async throws {
        let rig = try await folded()
        rig.move(to: Rig.top(Rig.main)); rig.time.advance(.milliseconds(400))
        try await rig.bench.run(ShelfComponent.focus)
        rig.move(to: CGPoint(x: 400, y: 100)); rig.time.advance(.seconds(5))
        #expect(rig.isHung && rig.panel.canBecomeKey)
        rig.key(53)
        #expect(rig.isHung && rig.time.pending == [.seconds(10)])
    }
    @Test func 锁屏和截图时不落下() async throws {
        let rig = try await folded(), top = Rig.top(Rig.main)
        rig.bench.events.send(.locked)
        rig.move(to: top); rig.time.advance(.seconds(1))
        #expect(rig.isBare)
        rig.bench.events.send(.unlocked)
        rig.move(to: CGPoint(x: 400, y: 100)); rig.move(to: top); rig.time.advance(.milliseconds(200))
        let lift = rig.bench.curtain.draw()                              // 停到一半开始截图
        #expect(rig.time.pending.isEmpty)
        rig.move(to: top); rig.time.advance(.seconds(1))
        #expect(rig.isBare)
        lift()
        #expect(rig.isBare)
    }
    @Test func 没有图_关掉悬停_换成别的样式后没有人旁听() async throws {
        let rig = try Rig.hung()
        #expect(rig.listeners.isEmpty)
        try await rig.add(); await rig.settle()
        #expect(rig.listeners.count == 1)
        rig.shelf.collapse()
        #expect(rig.listeners.count == 1)
        rig.move(to: Rig.top(Rig.main))
        try rig.change { $0.showsAtTopEdge = false }                     // 正停着时关掉
        #expect(rig.listeners.isEmpty && rig.time.pending.isEmpty)
        try rig.change { $0.showsAtTopEdge = true }
        #expect(rig.listeners.count == 1)
        rig.move(to: Rig.top(Rig.main))
        try rig.change { $0.style = .tab }
        #expect(rig.listeners.isEmpty && rig.time.pending.isEmpty && rig.isTabShown)
        try rig.change { $0.style = .clothesline }
        #expect(rig.listeners.count == 1 && rig.isBare)
        rig.move(to: Rig.top(Rig.main))
        rig.shelf.removeAll()
        #expect(rig.listeners.isEmpty && rig.time.pending.isEmpty && rig.isBare)
        let off = try Rig.hung { $0.showsAtTopEdge = false }
        try await off.add(); await off.settle()
        #expect(off.listeners.isEmpty && off.isHung)
    }
}

@MainActor @Suite struct 换样式 {
    @Test(arguments: ShelfStyle.allCases, ShelfStyle.allCases) func 开着的架子当场换_旧的不留窗口监听计时(from: ShelfStyle, to: ShelfStyle) async throws {
        let rig = try Rig.real { $0.style = from }
        try await rig.add(from: .selectionToolbar); try await rig.add(from: .selectionToolbar)   // 主动放上的，三种都展开
        await rig.settle()
        let old = (rig.rope ?? rig.cards) as ShelfFloat?, windows = rig.screen.shown
        #expect(rig.shelf.isExpanded && windows.count == (from == .clothesline ? 2 : 1))
        try rig.change { $0.style = to }
        #expect(rig.shelf.isExpanded && rig.shelf.items.count == 2 && rig.time.pending == [.seconds(10)])
        #expect(to == .clothesline ? rig.isHung : rig.isColumnShown)
        #expect(rig.screen.shown.count == (to == .clothesline ? 2 : 1) && rig.listeners.count == (to == .clothesline ? 1 : 0))
        if (from == .clothesline) != (to == .clothesline) {
            #expect(old?.panel.contentView !== old?.rack && windows.allSatisfy { !rig.screen.shown.contains($0) })
        }
        rig.shelf.removeAll()
        #expect(rig.isBare && rig.listeners.isEmpty && rig.time.pending.isEmpty && rig.screen.tellDialog == nil && rig.bench.events.observerCount == 0)
    }
    @Test func 关掉组件后窗口_监听_计时_账本都归零() async throws {
        let rig = try Rig.hung()
        try await rig.add(); await rig.settle()
        rig.shelf.collapse()
        rig.move(to: Rig.top(Rig.main)); rig.time.advance(.milliseconds(400))
        #expect(rig.isHung)
        try await rig.bench.runtime.disable([Rig.id])
        #expect(rig.isBare && rig.listeners.isEmpty && rig.time.pending.isEmpty && rig.entries.isEmpty && rig.isClean && rig.bench.failures.isEmpty)
    }
}
