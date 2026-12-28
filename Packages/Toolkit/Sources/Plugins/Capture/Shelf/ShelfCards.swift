import CoreGraphics

/// 卡片与把手两种样式：展开是屏幕一角的一列缩略图，收起是同侧屏幕边上的把手。两种只差新图到了要不要自己展开，那由组件定。
final class ShelfCards: ShelfFloat, ShelfPresenting {
    let column: ShelfColumn, tab = ShelfTab()
    /// 该让用户看到的新图还没露过面：正在截图，先记着。
    private var isNews = false

    init(_ shelf: ShelfComponent) {
        column = ShelfColumn { [weak shelf] in shelf?.collapse() }
        super.init(shelf, rack: column)
        tab.onPress = { [weak shelf] in shelf?.expand() }
    }
    func update(_ scene: ShelfScene, _ change: ShelfChange) {
        let corner = scene.settings.corner, area = scene.screen.visible
        column.corner = corner
        take(scene)
        switch change {
        case .arrived, .renewed, .expanded(toNewest: true): isNews = true
        case .collapsed: isNews = false
        case .removed, .evicted, .cleared, .expanded, .layout: break
        }
        guard !scene.items.isEmpty, scene.isVisible else { return hide() }
        if scene.isExpanded {
            show(column, at: ShelfLayout.column(height: column.fullHeight, at: corner, in: area))
            if isNews, let newest = column.card(of: scene.items.first?.id) { column.reveal(newest) }
            if case .arrived(let item, _) = change, !hands.reducesMotion() { column.card(of: item.id)?.appear { [weak self] in self?.panel.invalidateShadow() } }
        } else {
            tab.count = scene.items.count; tab.isOnRight = corner.isRight
            show(tab, at: ShelfLayout.tab(at: corner, in: area))
            if isNews { tab.blink() }
        }
        isNews = false
    }
}
