import AppKit
import Contracts

/// 冻结画面、压暗、边框与把手。用图层而不用 `draw`，拖动时不必重画整屏位图。
final class Canvas: NSView {
    private let image = CALayer(), dim = CAShapeLayer(), outline = CAShapeLayer(), halo = CAShapeLayer(), border = CAShapeLayer(), grips = CAShapeLayer()
    private var shown: (selection: CGRect?, isAdjustable: Bool, outline: CGRect?) = (nil, false, nil)
    var picture: CGImage? { didSet { withoutAnimation { image.contents = picture } } }

    init() {
        super.init(frame: .zero)
        let root = CALayer()   // 上层视图是翻转的，图层随它左上为原点，这里再翻一次就上下颠倒了
        layer = root
        wantsLayer = true
        image.contentsGravity = .resize
        image.magnificationFilter = .nearest
        dim.fillRule = .evenOdd
        dim.fillColor = CGColor(gray: 0, alpha: 0.4)
        for shape in [outline, halo, border] { shape.fillColor = nil }
        for part in [image, dim, outline, halo, border, grips] { root.addSublayer(part) }
        setAccessibilityElement(false)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); redraw() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); redraw() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); redraw() }

    func show(selection: CGRect?, isAdjustable: Bool, outline: CGRect?) { shown = (selection, isAdjustable, outline); redraw() }

    private func redraw() {
        withoutAnimation {
            let scale = window?.backingScaleFactor ?? 2
            for part in [image, dim, outline, halo, border, grips] { part.frame = bounds; part.contentsScale = scale }
            var accent = CGColor(gray: 1, alpha: 1)
            effectiveAppearance.performAsCurrentDrawingAppearance { accent = NSColor.controlAccentColor.cgColor }

            let shade = CGMutablePath()
            shade.addRect(bounds)
            if let selection = shown.selection { shade.addRect(selection) }
            dim.path = shade
            // 边框画在选区外侧，不盖住要截的像素；选区贴着屏幕边时才往里收。深色衬底加强调色，任何画面上都看得清。
            let frame = { [shown, bounds] (width: CGFloat) -> CGRect? in
                shown.selection.map { $0.insetBy(dx: -width / 2, dy: -width / 2).intersection(bounds.insetBy(dx: width / 2, dy: width / 2)) }
            }
            let edge = frame(2)
            for (line, width, color) in [(halo, 3, CGColor(gray: 0, alpha: 0.5)), (border, 2, accent)] as [(CAShapeLayer, CGFloat, CGColor)] {
                line.path = frame(width).map { CGPath(rect: $0, transform: nil) }
                line.lineWidth = width
                line.strokeColor = color
            }
            outline.path = shown.outline.map { CGPath(rect: $0.insetBy(dx: 1.5, dy: 1.5), transform: nil) }
            outline.lineWidth = 3
            outline.strokeColor = accent
            outline.fillColor = accent.copy(alpha: 0.15)

            let dots = CGMutablePath()
            if shown.isAdjustable, let edge {
                for x in [edge.minX, edge.midX, edge.maxX] {
                    for y in [edge.minY, edge.midY, edge.maxY] where x != edge.midX || y != edge.midY {
                        // 选区太窄时中间的把手会挤成一团，只留四角。
                        if x == edge.midX && edge.width < 40 || y == edge.midY && edge.height < 40 { continue }
                        dots.addEllipse(in: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
                    }
                }
            }
            grips.path = dots
            grips.fillColor = accent
            grips.strokeColor = CGColor(gray: 1, alpha: 1)
            grips.lineWidth = 1.5
        }
    }
    private func withoutAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

/// 盖在画面上的小块底板，跟随浅色、深色与增强对比度。
class Plate: NSView {
    init(radius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.masksToBounds = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
    }
}

/// 尺寸标签与提示。不挡鼠标，压在选区上也能照常拖动。
final class Badge: Plate {
    private let field = NSTextField(labelWithString: "")
    init() {
        super.init(radius: 6)
        field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        addSubview(field)
    }
    var text: String {
        get { field.stringValue }
        set { if newValue != text { field.stringValue = newValue; field.sizeToFit(); superview?.needsLayout = true } }
    }
    override var fittingSize: NSSize { NSSize(width: ceil(field.frame.width) + 16, height: ceil(field.frame.height) + 8) }
    override func layout() { super.layout(); field.setFrameOrigin(CGPoint(x: 8, y: 4)) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 放大指针附近的像素，正中一格就是指针所在像素，下方是它的坐标。
final class Loupe: Plate {
    private static let cells = 15, cell: CGFloat = 8, caption: CGFloat = 22
    static let size = CGSize(width: CGFloat(cells) * cell, height: CGFloat(cells) * cell + caption)
    var picture: CGImage?
    var point: CGPoint? { didSet { if point != oldValue { needsDisplay = true } } }
    var text: String { point.map { "\(Int($0.x)), \(Int($0.y))" } ?? "" }
    init() { super.init(radius: 8); setAccessibilityElement(false) }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        updateLayer()
        guard let context = NSGraphicsContext.current?.cgContext, let picture, let point else { return }
        let x = Int(point.x), y = Int(point.y), cell = Self.cell, side = CGFloat(Self.cells) * cell
        let wanted = CGRect(x: x - Self.cells / 2, y: y - Self.cells / 2, width: Self.cells, height: Self.cells)
        let area = wanted.intersection(CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        NSColor.underPageBackgroundColor.setFill()   // 屏幕以外的部分
        CGRect(x: 0, y: 0, width: side, height: side).fill()
        if !area.isEmpty, let patch = picture.cropping(to: area) {
            context.interpolationQuality = .none
            context.drawTopLeft(patch, in: CGRect(x: (area.minX - wanted.minX) * cell, y: (area.minY - wanted.minY) * cell, width: area.width * cell, height: area.height * cell))
        }
        let middle = CGRect(x: CGFloat(Self.cells / 2) * cell, y: CGFloat(Self.cells / 2) * cell, width: cell, height: cell)
        NSColor.black.setStroke(); NSBezierPath(rect: middle.insetBy(dx: -1.5, dy: -1.5)).stroke()
        NSColor.white.setStroke(); NSBezierPath(rect: middle.insetBy(dx: -0.5, dy: -0.5)).stroke()

        let caption = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.labelColor])
        caption.draw(at: CGPoint(x: (side - caption.size().width) / 2, y: side + (Self.caption - caption.size().height) / 2))
    }
}

/// 工具栏的底板。里面放什么、点了做什么都归使用方；它只管边距、出现与消失。
final class ToolbarContainer: Plate {
    /// 用户没开「键盘导航」时系统不给按钮画焦点框，这里自己画（已实测）。
    private let ring = CAShapeLayer()
    weak var focused: NSView? { didSet { drawRing() } }

    init(_ content: NSView) {
        super.init(radius: 10)
        translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8), trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: 8),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 6), bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: 6),
        ])
        ring.fillColor = nil
        ring.lineWidth = 3
        ring.zPosition = 1
        layer?.addSublayer(ring)
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel("截图工具栏")
    }
    override func layout() { super.layout(); drawRing() }
    override func updateLayer() { super.updateLayer(); drawRing() }
    private func drawRing() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = bounds
        effectiveAppearance.performAsCurrentDrawingAppearance { ring.strokeColor = NSColor.keyboardFocusIndicatorColor.withAlphaComponent(1).cgColor }
        ring.path = if let focused, focused.isDescendant(of: self), !NSApp.isFullKeyboardAccessEnabled {
            CGPath(roundedRect: convert(focused.bounds, from: focused).insetBy(dx: -1.5, dy: -1.5), cornerWidth: 7, cornerHeight: 7, transform: nil)
        } else { nil }
        CATransaction.commit()
    }
    /// 可用键盘停留的控件，按使用方摆放的次序。
    var controls: [NSView] {
        func find(_ view: NSView) -> [NSView] {
            if view.isHidden { return [] }
            if let control = view as? NSControl, control.acceptsFirstResponder { return control.isEnabled ? [control] : [] }
            return view.subviews.flatMap(find)
        }
        return subviews.flatMap(find)
    }
    func setShown(_ isShown: Bool) {
        isHidden = !isShown
        guard isShown, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { alphaValue = 1; return }
        alphaValue = 0
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; animator().alphaValue = 1 }
    }
    // 点在按钮之间的空隙不能落到下面的画面，否则会重新框选。
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}
