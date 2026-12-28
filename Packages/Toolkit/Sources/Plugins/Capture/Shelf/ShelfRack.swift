import AppKit
import Words

/// 一排缩略图：有哪几张、指针指着哪张、键盘选中哪张、滚到了哪里。怎样摆由样式的子类定。
class ShelfRack: NSView {
    /// 按看到的次序，从上到下或从左到右。
    private(set) var cards: [ShelfCard] = []
    let scroll = NSScrollView()
    private let sheet = Sheet()
    /// 换图前看到的第一张，和它离可视范围左上角多远。摆好后照它滚回去。
    private var anchor: (card: ShelfCard, offset: CGPoint)?
    /// 指针进来、移动、内容滚动了为 true，离开为 false。
    var onPointer: (_ mayBeInside: Bool) -> Void = { _ in }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay   // 占宽的滚动条会把缩略图挤窄
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = sheet
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        addSubview(scroll)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        sheet.setAccessibilityElement(true); sheet.setAccessibilityRole(.list); sheet.setAccessibilityLabel(tr("拖放架"))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    /// 交给子类：最新的在前，返回看到的次序；给每张定位置，返回总共多大。
    func ordered(_ items: [ShelfItem]) -> [ShelfItem] { items }
    func arrange(_ cards: [ShelfCard]) -> CGSize { .zero }

    /// 换成这些图。还在的那张卡留着不重建。随后外面定好大小，再叫 `settle()`。
    func set(_ items: [ShelfItem], make: (ShelfItem) -> ShelfCard) {
        let old = Dictionary(uniqueKeysWithValues: cards.map { ($0.item.id, $0) }), kept = Set(items.map(\.id)), seen = scroll.contentView.bounds
        anchor = cards.first { kept.contains($0.item.id) && $0.frame.intersects(seen) }.map { ($0, CGPoint(x: $0.frame.minX - seen.minX, y: $0.frame.minY - seen.minY)) }
        for card in cards where !kept.contains(card.item.id) { card.removeFromSuperview() }
        cards = ordered(items).map { old[$0.id] ?? make($0) }
        for card in cards where card.superview == nil { sheet.addSubview(card) }
        sheet.setFrameSize(arrange(cards))
        sheet.setAccessibilityChildren(cards)
        needsLayout = true
    }
    /// 大小定好以后：看着的那张还在原处。
    func settle() {
        layoutSubtreeIfNeeded()
        if let anchor { move(to: CGPoint(x: anchor.card.frame.minX - anchor.offset.x, y: anchor.card.frame.minY - anchor.offset.y)) }
        anchor = nil
    }
    private func move(to point: CGPoint) {
        let clip = scroll.contentView
        clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: point, size: clip.bounds.size)).origin)
        scroll.reflectScrolledClipView(clip)
    }
    func reveal(_ card: ShelfCard) { card.scrollToVisible(card.bounds) }
    func card(of id: ShelfItem.ID?) -> ShelfCard? { cards.first { $0.item.id == id } }
    /// 指针在窗口里的位置，nil 是不在架子上。滚出去的那部分不算。
    func hover(at point: CGPoint?) {
        let spot = point.flatMap { scroll.bounds.contains(scroll.convert($0, from: nil)) ? sheet.convert($0, from: nil) : nil }
        for card in cards { card.isHovered = spot.map(card.frame.contains) ?? false }
    }

    @objc private func scrolled() { onPointer(true) }
    override func mouseEntered(with event: NSEvent) { onPointer(true) }
    override func mouseMoved(with event: NSEvent) { onPointer(true) }
    override func mouseExited(with event: NSEvent) { onPointer(false) }

    private final class Sheet: NSView { override var isFlipped: Bool { true } }
}

/// 卡片样式的一列：最新的最靠角，角那一头是收起按钮。
final class ShelfColumn: ShelfRack {
    var corner = ShelfCorner.bottomRight { didSet { if corner != oldValue { turn() } } }
    /// 不滚动时整列多高。
    private(set) var fullHeight: CGFloat = 0
    private(set) var foldTool: ShelfTool!

    init(onFold: @escaping () -> Void) {
        super.init()
        foldTool = ShelfTool(tr(key: .init("shelf.collapse", defaultValue: "收起", comment: "把展开的拖放架收成屏幕边的把手")), symbol: "chevron.down", run: onFold)
        addSubview(foldTool)
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
    }
    private func turn() {
        foldTool.button.image = NSImage(systemSymbolName: corner.isTop ? "chevron.up" : "chevron.down", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        needsLayout = true
    }
    override func ordered(_ items: [ShelfItem]) -> [ShelfItem] { corner.isTop ? items : items.reversed() }
    override func arrange(_ cards: [ShelfCard]) -> CGSize {
        let width = ShelfThumbnail.limit.width
        var y: CGFloat = 0
        for card in cards {
            card.setFrameOrigin(CGPoint(x: corner.isRight ? width - card.frame.width : 0, y: y))
            y += card.frame.height + ShelfLayout.gap
        }
        let height = max(0, y - ShelfLayout.gap)
        fullHeight = height + ShelfLayout.footGap + ShelfTool.size.height
        return CGSize(width: width, height: height)
    }
    override func layout() {
        super.layout()
        let foot = ShelfTool.size.height, room = max(0, bounds.height - foot - ShelfLayout.footGap)
        scroll.frame = CGRect(x: 0, y: corner.isTop ? foot + ShelfLayout.footGap : 0, width: bounds.width, height: room)
        foldTool.setFrameOrigin(CGPoint(x: corner.isRight ? bounds.width - ShelfTool.size.width : 0, y: corner.isTop ? 0 : bounds.height - foot))
    }
}
