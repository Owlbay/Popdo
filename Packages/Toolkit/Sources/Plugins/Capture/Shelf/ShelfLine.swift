import AppKit
import Look
import QuartzCore

/// 晾衣绳上挂着的一排：最新的在最左，各用一个夹子夹着，放不下就横向滚动、两端渐隐。绳子不在这里，它不接鼠标，另是一扇窗。
final class ShelfLine: ShelfRack {
    /// 整排两头留给收起按钮的宽；最边上的图到滚动区域的边，下面留给滚动条的高。缩略图摆动时也要这点余地。
    private static let side = ShelfTool.size.width + ShelfLayout.footGap, inset: CGFloat = 8, foot: CGFloat = 14
    /// 两端渐隐多宽。
    private static let fading: CGFloat = 28
    /// 不滚动时整排多大。
    private(set) var fullSize = CGSize.zero
    private(set) var foldTool: ShelfTool!
    private(set) var clips: [ShelfItem.ID: ShelfClip] = [:]
    private let fade = CAGradientLayer()

    init(onFold: @escaping () -> Void) {
        super.init(scroll: ShelfSideways())
        foldTool = .fold("chevron.up", run: onFold)
        addSubview(foldTool)
        scroll.wantsLayer = true
        scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none
        fade.startPoint = CGPoint(x: 0, y: 0.5); fade.endPoint = CGPoint(x: 1, y: 0.5)
        NotificationCenter.default.addObserver(self, selector: #selector(shade), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }
    override func arrange(_ cards: [ShelfCard]) -> CGSize {
        let old = clips
        clips = [:]
        var x = Self.inset
        for card in cards {
            card.setFrameOrigin(CGPoint(x: x, y: ShelfLayout.hang))
            let clip = old[card.item.id] ?? ShelfClip(card)
            clip.setFrameOrigin(CGPoint(x: (card.frame.midX - ShelfClip.size.width / 2).rounded(), y: 0))
            if clip.superview == nil { card.superview?.addSubview(clip) }
            clips[card.item.id] = clip
            x = card.frame.maxX + ShelfLayout.hangGap
        }
        for (id, clip) in old where clips[id] == nil { clip.removeFromSuperview() }
        let size = CGSize(width: max(0, x - ShelfLayout.hangGap + Self.inset), height: ShelfLayout.hang + (cards.map(\.frame.height).max() ?? 0) + Self.foot)
        fullSize = CGSize(width: size.width + Self.side * 2, height: size.height)
        return size
    }
    override func layout() {
        super.layout()
        scroll.frame = CGRect(x: Self.side, y: 0, width: max(0, bounds.width - Self.side * 2), height: bounds.height)
        foldTool.setFrameOrigin(CGPoint(x: bounds.width - ShelfTool.size.width, y: ShelfLayout.hang))
        shade()
    }
    /// 渐隐的那一段也让出来。
    override func reveal(_ card: ShelfCard) { card.scrollToVisible(card.bounds.insetBy(dx: -Self.fading, dy: 0)) }

    /// 哪一端还有没露出来的，哪一端渐隐。
    var fadedEnds: (left: Bool, right: Bool) {
        let seen = scroll.contentView.bounds
        return (seen.minX > 0.5, seen.maxX < (scroll.documentView?.frame.width ?? 0) - 0.5)
    }
    @objc private func shade() {
        guard let layer = scroll.layer else { return }
        let ends = fadedEnds, part = min(0.5, Self.fading / max(1, scroll.bounds.width))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        fade.frame = scroll.bounds
        let solid = NSColor.stage.cgColor, none = CGColor.clear   // 遮罩只看透不透明
        fade.colors = [ends.left ? none : solid, solid, solid, ends.right ? none : solid]
        fade.locations = [0, NSNumber(value: part), NSNumber(value: 1 - part), 1]
        layer.mask = ends.left || ends.right ? fade : nil
        CATransaction.commit()
    }

    /// 新来的那张在夹子下面轻摆两下。
    func swing(_ card: ShelfCard) {
        let sway = CAKeyframeAnimation(keyPath: "transform"), steps = 40
        sway.values = (0...steps).map { step in
            let time = CGFloat(step) / CGFloat(steps)
            return NSValue(caTransform3D: Self.tilt(card, by: 0.06 * exp(-3.5 * time) * sin(time * 4 * .pi)))
        }
        sway.duration = 0.9
        card.layer?.add(sway, forKey: "swing")
    }
    /// 绕夹着的那一点转。图层自己的变换以锚点为中心，先挪过去再挪回来。
    static func tilt(_ card: ShelfCard, by angle: CGFloat) -> CATransform3D {
        guard let layer = card.layer, let sheet = card.superview else { return CATransform3DIdentity }
        let top = CGPoint(x: card.bounds.midX, y: card.isFlipped ? 0 : card.bounds.height)
        let pin = sheet.convertToLayer(sheet.convert(top, from: card)), x = pin.x - layer.position.x, y = pin.y - layer.position.y
        return CATransform3DTranslate(CATransform3DRotate(CATransform3DMakeTranslation(x, y, 0), angle, 0, 0, 1), -x, -y, 0)
    }
}

/// 只能左右滚。普通滚轮只有上下，也算成左右；触控板本来就能横着划，照系统的来。
final class ShelfSideways: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        guard event.phase.isEmpty, event.momentumPhase.isEmpty, event.scrollingDeltaX == 0 else { return super.scrollWheel(with: event) }
        roll(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 40))
    }
    /// 往上滚是往左，即回到最新的。
    func roll(_ distance: CGFloat) {
        var place = contentView.bounds
        place.origin.x -= distance
        contentView.scroll(to: contentView.constrainBoundsRect(place).origin)
        reflectScrolledClipView(contentView)
    }
}

/// 把一张图夹在绳上的木夹子。按它、右键它，都当作按那张图。
final class ShelfClip: NSView {
    static let size = CGSize(width: 10, height: 21)
    private weak var card: ShelfCard?

    init(_ card: ShelfCard) {
        self.card = card
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        setAccessibilityElement(false)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let body = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 2.5, yRadius: 2.5)
        NSColor.segment.setFill(); body.fill()
        NSColor.quiet.setStroke(); body.stroke()
        // 弹簧压在绳子上；下面一道缝，看得出是两片。
        let ropeY = bounds.height - ShelfLayout.ropeHeight / 2
        NSColor.quiet.setFill()
        CGRect(x: 1, y: ropeY - 1.5, width: bounds.width - 2, height: 3).fill()
        CGRect(x: bounds.midX - 0.5, y: 1, width: 1, height: ropeY - 4).fill()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { card?.mouseDown(with: event) }
    override func mouseDragged(with event: NSEvent) { card?.mouseDragged(with: event) }
    override func mouseUp(with event: NSEvent) { card?.mouseUp(with: event) }
    override func rightMouseDown(with event: NSEvent) { card?.rightMouseDown(with: event) }
}

/// 横贯屏幕的一根绳。浅芯深边（深色时反过来），压在什么颜色的画面上都有一层看得见。
final class ShelfRope: NSView {
    static let thickness: CGFloat = 4

    init() { super.init(frame: .zero); wantsLayer = true; setAccessibilityElement(false) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let strand = CGRect(x: 0, y: bounds.midY - Self.thickness / 2, width: bounds.width, height: Self.thickness)
        NSColor.quiet.setFill(); strand.insetBy(dx: 0, dy: -1).fill()
        NSColor.segment.setFill(); strand.fill()
        // 斜纹，看得出是拧起来的。
        let twist = NSBezierPath()
        for x in stride(from: 0, through: bounds.width, by: 6) {
            twist.move(to: CGPoint(x: x, y: strand.minY)); twist.line(to: CGPoint(x: x + 3, y: strand.maxY))
        }
        NSColor.quiet.withAlphaComponent(0.55).setStroke(); twist.lineWidth = 1; twist.stroke()
    }
}
