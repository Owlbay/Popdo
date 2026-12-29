import AppKit
import Contracts
import QuartzCore

/// 晾衣绳：菜单栏那一条下面横一根绳，缩略图挂成一排；收起就整条不见，指针停在屏幕顶边时再落下来。
/// 菜单栏那一条里不放任何窗口，只旁听指针的位置，所以点菜单和状态栏图标都照常。
final class ShelfClothesline: ShelfFloat, ShelfPresenting {
    /// 离屏幕顶多近算停在顶边；停多久才落下。
    static let edge: CGFloat = 2, dwell = Duration.milliseconds(400)
    let line: ShelfLine
    /// 该让用户看到的新图还没露过面：正在截图，先记着。
    private var isNews = false, newcomer: ShelfItem.ID?
    private var moves: Subscription?, dwelling: (screen: CGDirectDisplayID, timer: Subscription)?
    /// 指针每动一下都要看，不必每次去问系统；换屏时会收到新的现状。
    private var screens: [ShelfScreen] = []

    init(_ shelf: ShelfComponent) {
        line = ShelfLine { [weak shelf] in shelf?.collapse() }
        let rope = ShelfPanel()
        rope.ignoresMouseEvents = true
        rope.contentView = ShelfRope()
        rope.setAccessibilityElement(false)
        super.init(shelf, rack: line, underlay: rope)
    }
    override var steps: (back: ShelfKey, forward: ShelfKey) { (.left, .right) }

    func update(_ scene: ShelfScene, _ change: ShelfChange) {
        let wasShown = isShown
        take(scene)
        switch change {
        case .arrived(let item, _): isNews = true; newcomer = item.id
        case .renewed, .expanded(toNewest: true): isNews = true
        case .collapsed: isNews = false; newcomer = nil
        case .removed, .evicted, .cleared, .expanded, .layout: break
        }
        listen()
        guard !scene.items.isEmpty, scene.isVisible, scene.isExpanded else { return hide() }
        underlay?.setFrame(ShelfLayout.rope(on: scene.screen), display: false)
        show(line, at: ShelfLayout.line(line.fullSize, on: scene.screen))
        if isNews, let newest = line.card(of: scene.items.first?.id) { line.reveal(newest) }
        if !hands.reducesMotion() {
            if !wasShown { fall() }
            if let card = line.card(of: newcomer) { line.swing(card) }
        }
        isNews = false; newcomer = nil
    }
    override func close() {
        moves = nil; dwelling = nil
        super.close()
    }
    /// 从菜单栏底下落出来。只挪图层：挪窗口会进到菜单栏那一条里。
    private func fall() {
        let height = panel.frame.height, falling = [panel, underlay].compactMap(\.self)
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { for window in falling { window.hasShadow = true; window.invalidateShadow() } } }
        for window in falling {
            window.hasShadow = false   // 系统的阴影不跟着图层走
            let move = CABasicAnimation(keyPath: "transform.translation.y")
            move.fromValue = height; move.toValue = 0
            move.duration = 0.24; move.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
            window.contentView?.layer?.add(move, forKey: "fall")
        }
        CATransaction.commit()
    }

    // MARK: 屏幕顶边

    /// 有图、开着「指针停在屏幕顶边时显示」才旁听。样式不必看：换了样式，这个展示者就关掉了。
    private func listen() {
        guard let shelf, let scene, !scene.items.isEmpty, scene.settings.showsAtTopEdge else { moves = nil; dwelling = nil; return }
        screens = shelf.environment.screens()
        if scene.isExpanded || !scene.isVisible { dwelling = nil }
        if moves == nil { moves = shelf.environment.watchMoves { [weak self] in self?.moved() } }
    }
    private func moved() {
        guard let shelf, let scene, scene.isVisible else { return }
        if scene.isExpanded {
            if scene.isPeeking { notePointer(mayBeInside: true) }   // 平时离没离开由窗口自己知道
            return
        }
        guard let screen = touched, !shelf.environment.isPressed() else { dwelling = nil; return }
        guard dwelling?.screen != screen.id else { return }
        dwelling = (screen.id, shelf.environment.after(Self.dwell) { [weak self] in self?.settle() })
    }
    /// 停满了。按着键移动收不到，所以再看一眼指针还在不在、有没有按着。
    private func settle() {
        guard let shelf, let id = dwelling?.screen else { return }
        dwelling = nil
        screens = shelf.environment.screens()
        if let screen = touched, screen.id == id, !shelf.environment.isPressed() { shelf.peek(on: screen) }
    }
    /// 指针在哪块屏的顶边。
    private var touched: ShelfScreen? {
        guard let point = shelf?.environment.pointer() else { return nil }
        return screens.first { $0.isTopEdge(point, depth: Self.edge) }
    }
    /// 顶边展开的，菜单栏那一条和绳子也算在架子上，否则指针还没往下移就收走了。
    override func isNear(_ point: CGPoint) -> Bool {
        guard let scene, scene.isPeeking, let rope = underlay?.frame else { return false }
        return scene.screen.isTopEdge(point, depth: scene.screen.frame.maxY - rope.minY)
    }
}
