import AppKit
import Contracts
import Look
import Words

/// 冻结画面、压暗与各种框。用图层而不用 `draw`，拖动时不必重画整屏位图。
final class Canvas: NSView {
    private let image = CALayer(), dim = CAShapeLayer(), ink = CAShapeLayer(), gold = CAShapeLayer(), corners = CAShapeLayer()
    private var shown: (selection: CGRect?, kind: OverlayView.Kind, outline: CGRect?) = (nil, .region, nil)
    var picture: CGImage? { didSet { withoutAnimation { image.contents = picture } } }

    init() {
        super.init(frame: .zero)
        let root = CALayer()   // 上层视图是翻转的，图层随它左上为原点，这里再翻一次就上下颠倒了
        layer = root
        wantsLayer = true
        image.contentsGravity = .resize
        image.magnificationFilter = .nearest
        dim.fillColor = NSColor.captureDim.cgColor
        ink.fillColor = NSColor.brandOutline.cgColor
        for part in [gold, corners] { part.fillColor = NSColor.brandYellow.cgColor }
        for part in [image, dim, ink, gold, corners] { root.addSublayer(part) }
        setAccessibilityElement(false)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); redraw() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); redraw() }

    func show(selection: CGRect?, kind: OverlayView.Kind, outline: CGRect?) { shown = (selection, kind, outline); redraw() }

    private func redraw() {
        withoutAnimation {
            let scale = window?.backingScaleFactor ?? 2
            for part in [image, dim, ink, gold, corners] { part.frame = bounds; part.contentsScale = scale }

            var yellow: CGPath = CGMutablePath(), dark: CGPath = CGMutablePath(), shade = CGPath(rect: bounds, transform: nil)
            // 区域模式圈出的就是将要截的矩形，照选区画直角细框，只是没有角标。
            // 指向的窗口与点定的窗口相交时，它的框让开点定的那扇，不横穿要截的像素。
            let chosen = shown.selection.map { Self.rounded($0, 12) }
            for (area, kind, spared) in [(shown.selection, shown.kind, nil), (shown.outline, shown.kind == .region ? .region : .window, chosen)] as [(CGRect?, OverlayView.Kind, CGPath?)] {
                guard let area else { continue }
                func add(_ rect: CGRect, _ width: CGFloat, radius: CGFloat = 0, to path: inout CGPath) {
                    let stroke = Self.rounded(rect, radius).copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
                    path = path.union(spared.map { stroke.subtracting($0) } ?? stroke)   // 只是拼在一起的话，两框交叉处会互相抵消成缺口
                }
                // 框画在选区外侧，不盖住要截的像素；贴着屏幕边、外侧没有地方时才往里收。
                let line = { [bounds] (width: CGFloat) in area.insetBy(dx: -width / 2, dy: -width / 2).intersection(bounds.insetBy(dx: width / 2, dy: width / 2)) }
                switch kind {
                case .region:
                    add(line(1.5), 1.5, to: &yellow)
                    add(line(1.5).insetBy(dx: -1.25, dy: -1.25), 1, to: &dark)
                    shade = shade.subtracting(Self.rounded(area))
                case .window:
                    add(line(4), 4, radius: 14, to: &yellow)
                    add(line(4).insetBy(dx: -2.5, dy: -2.5), 1, radius: 16.5, to: &dark)
                    shade = shade.subtracting(Self.rounded(area, 12))
                case .display:
                    add(line(4), 4, to: &yellow)
                    add(line(4).insetBy(dx: 2.5, dy: 2.5), 1, to: &dark)
                    shade = shade.subtracting(Self.rounded(area))
                }
            }
            dim.path = shade
            gold.path = yellow
            ink.path = dark
            corners.path = if shown.kind == .region, let selection = shown.selection { marks(selection.insetBy(dx: -2, dy: -2).intersection(bounds.insetBy(dx: 2, dy: 2)).insetBy(dx: -2, dy: -2)) } else { nil }
        }
    }
    private nonisolated static func rounded(_ rect: CGRect, _ radius: CGFloat = 0) -> CGPath {
        let radius = min(radius, rect.width / 2, rect.height / 2)
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
    /// 四个角标，`outer` 是它们的外缘。内角是直角，圆了就会盖住选区角上的像素。
    private func marks(_ outer: CGRect) -> CGPath {
        let path = CGMutablePath(), thick: CGFloat = 4
        // 选区小时缩短，同一条边上的两段不连成一片。
        let across = min(26, max(thick, outer.width / 3)), down = min(26, max(thick, outer.height / 3))
        for (x, dx) in [(outer.minX, 1), (outer.maxX, -1)] as [(CGFloat, CGFloat)] {
            for (y, dy) in [(outer.minY, 1), (outer.maxY, -1)] as [(CGFloat, CGFloat)] {
                path.move(to: CGPoint(x: x + dx * across, y: y))
                path.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x, y: y + dy * down), radius: min(6, across, down))
                path.addLine(to: CGPoint(x: x, y: y + dy * down))
                path.addLine(to: CGPoint(x: x + dx * thick, y: y + dy * down))
                path.addLine(to: CGPoint(x: x + dx * thick, y: y + dy * thick))
                path.addLine(to: CGPoint(x: x + dx * across, y: y + dy * thick))
                path.closeSubpath()
            }
        }
        return path
    }
    private func withoutAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

/// 小牌子上的字：主文，后面跟次要色的次文。
struct Words: Equatable {
    var main: String, detail = ""
    /// 旁白念的。
    var spoken: String { detail.isEmpty ? main : tr("\(main)，\(detail)") }
}

/// 尺寸标签、名称牌与提示。不挡鼠标，压在选区上也能照常拖动。
class Badge: FloatingPlate {
    private let main = NSTextField(labelWithString: ""), detail = NSTextField(labelWithString: "")
    private let height: CGFloat, inset: CGFloat, limit: CGFloat
    /// - Parameter limit: 主文最宽多少，再长就从中间截断。显示器与应用的名称可以很长。
    init(height: CGFloat = 30, font: NSFont = .monospacedDigitSystemFont(ofSize: 13, weight: .regular), inset: CGFloat = 10, limit: CGFloat = .infinity) {
        self.height = height; self.inset = inset; self.limit = limit
        super.init(radius: 7, elevation: .label)
        detail.textColor = .quiet
        main.lineBreakMode = .byTruncatingMiddle
        for field in [main, detail] { field.font = font; addSubview(field) }
    }
    var words = Words(main: "") {
        didSet {
            guard words != oldValue else { return }
            main.stringValue = words.main; detail.stringValue = words.detail
            for field in [main, detail] { field.sizeToFit() }
            main.frame.size.width = min(ceil(main.frame.width), limit)
            needsLayout = true
            superview?.needsLayout = true
        }
    }
    /// 系统的文字框左右各自带 2 点空。
    private static let slack: CGFloat = 2
    private var end: CGFloat { inset - Self.slack + main.frame.width }
    override var fittingSize: NSSize {
        NSSize(width: ceil(words.detail.isEmpty ? end : end + 8 - 2 * Self.slack + detail.frame.width) + inset - Self.slack, height: height)
    }
    override func layout() {
        super.layout()
        main.setFrameOrigin(CGPoint(x: inset - Self.slack, y: ((height - main.frame.height) / 2).rounded()))
        detail.setFrameOrigin(CGPoint(x: end + 8 - 2 * Self.slack, y: main.frame.minY))
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 没选中的屏幕上的「改截这块」。点整块屏都能改选，所以它不接鼠标，只给旁白一个能按的东西。
final class SwitchButton: Badge {
    private let run: () -> Void
    init(run: @escaping () -> Void) {
        self.run = run
        super.init(height: 28, font: .systemFont(ofSize: 13, weight: .medium), inset: 12)
        words = Words(main: tr("改截这块"))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(words.main)
        setAccessibilityChildren([])
    }
    override func accessibilityPerformPress() -> Bool { run(); return true }
}

/// 放大指针附近的像素，正中一格就是指针所在像素，下方是它的坐标。
final class Loupe: FloatingPlate {
    static let columns = 11, rows = 9, cell: CGFloat = 12, caption: CGFloat = 26
    static let size = CGSize(width: CGFloat(columns) * cell, height: CGFloat(rows) * cell + caption)
    var picture: CGImage?
    var point: CGPoint? { didSet { if point != oldValue { needsDisplay = true } } }
    var text: String { point.map { "\(Int($0.x)), \(Int($0.y))" } ?? "" }
    init() { super.init(); setAccessibilityElement(false) }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        updateLayer()
        guard let context = NSGraphicsContext.current?.cgContext, let picture, let point else { return }
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).addClip()   // 底板为了露出阴影不裁内容
        let cell = Self.cell, columns = Self.columns, rows = Self.rows
        let grid = CGRect(x: 0, y: 0, width: CGFloat(columns) * cell, height: CGFloat(rows) * cell)
        let wanted = CGRect(x: Int(point.x) - columns / 2, y: Int(point.y) - rows / 2, width: columns, height: rows)
        let area = wanted.intersection(CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        NSColor.underPageBackgroundColor.setFill()   // 屏幕以外的部分
        grid.fill()
        if !area.isEmpty, let patch = picture.cropping(to: area) {
            context.interpolationQuality = .none
            context.drawTopLeft(patch, in: CGRect(x: (area.minX - wanted.minX) * cell, y: (area.minY - wanted.minY) * cell, width: area.width * cell, height: area.height * cell))
        }
        NSColor(white: 0.5, alpha: 0.22).setFill()   // 深浅画面上都看得出格子
        for x in 1..<columns { CGRect(x: CGFloat(x) * cell - 0.5, y: 0, width: 1, height: grid.height).fill(using: .sourceOver) }
        for y in 1..<rows { CGRect(x: 0, y: CGFloat(y) * cell - 0.5, width: grid.width, height: 1).fill(using: .sourceOver) }

        let middle = CGRect(x: CGFloat(columns / 2) * cell, y: CGFloat(rows / 2) * cell, width: cell, height: cell)
        for (color, width, out) in [(NSColor.brandOutline, 1, 2.5), (.brandYellow, 2, 1)] as [(NSColor, CGFloat, CGFloat)] {
            let frame = NSBezierPath(rect: middle.insetBy(dx: -out, dy: -out))
            frame.lineWidth = width
            color.setStroke(); frame.stroke()
        }
        let caption = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.labelColor])
        caption.draw(at: CGPoint(x: (grid.width - caption.size().width) / 2, y: grid.height + (Self.caption - caption.size().height) / 2))
    }
}

/// 工具栏的底板，下方还可以挂一张附属卡。里面放什么、点了做什么都归使用方；它只管边距、出现与消失。
final class ToolbarContainer: NSView {
    /// 用户没开「键盘导航」时系统不给按钮画焦点框，这里自己画（已实测）。
    private let ring = CAShapeLayer()
    weak var focused: NSView? { didSet { drawRing() } }
    private let bar = NSLayoutGuide()
    private lazy var foot = bar.bottomAnchor.constraint(equalTo: bottomAnchor)
    /// 挂在下方的附属卡，与工具栏左边对齐、相隔 10 点；比工具栏宽时工具栏一起放宽。
    var card: NSView? {
        didSet {
            guard card !== oldValue else { return }
            hung.views.forEach { $0.removeFromSuperview() }
            hung.guide.map(removeLayoutGuide)
            hung = (nil, [])
            foot.isActive = card == nil
            guard let card else { return }
            let guide = NSLayoutGuide()
            addLayoutGuide(guide)
            NSLayoutConstraint.activate([
                guide.leadingAnchor.constraint(equalTo: leadingAnchor), guide.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
                guide.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 10), guide.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            hung = (guide, fill(guide, with: card))
        }
    }
    private var hung: (guide: NSLayoutGuide?, views: [NSView]) = (nil, [])

    init(_ content: NSView) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        let narrow = widthAnchor.constraint(equalToConstant: 0)
        narrow.priority = .fittingSizeCompression   // 挂了卡之后宽度没有唯一解，取放得下的最窄
        addLayoutGuide(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: leadingAnchor), bar.trailingAnchor.constraint(equalTo: trailingAnchor), bar.topAnchor.constraint(equalTo: topAnchor), foot, narrow,
            bar.heightAnchor.constraint(greaterThanOrEqualToConstant: FloatingBar.height),
        ])
        _ = fill(bar, with: content)
        ring.fillColor = nil
        ring.lineWidth = 3
        ring.zPosition = 1
        layer?.addSublayer(ring)
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel(tr("截图工具栏"))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    /// 使用方要上下摆几条（工具栏下面再放一条失败提示）时，每条自带底板，这里就不再垫。
    private func fill(_ guide: NSLayoutGuide, with content: NSView) -> [NSView] {
        let isPlain = !(content is FloatingPlate) && !content.subviews.contains { $0 is FloatingPlate }, views = isPlain ? [FloatingPlate(), content] : [content]
        for view in views {
            let inset = isPlain && view === content ? FloatingBar.inset : 0
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: inset), guide.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: inset),
                view.topAnchor.constraint(equalTo: guide.topAnchor, constant: inset), guide.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: inset),
            ])
        }
        return views
    }
    override func layout() { super.layout(); drawRing() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); drawRing() }
    private func drawRing() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = bounds
        effectiveAppearance.performAsCurrentDrawingAppearance { ring.strokeColor = NSColor.keyboardFocusIndicatorColor.withAlphaComponent(1).cgColor }
        ring.path = if let focused, focused.isDescendant(of: self), !NSApp.isFullKeyboardAccessEnabled {
            CGPath(roundedRect: convert(focused.bounds, from: focused).insetBy(dx: -1.5, dy: -1.5), cornerWidth: 9, cornerHeight: 9, transform: nil)
        } else { nil }
        CATransaction.commit()
    }
    /// 可用键盘停留的控件与能改字的文字框，按使用方摆放的次序。
    var controls: [NSView] {
        func stops(_ view: NSView) -> [NSView] {
            if view.isHidden { return [] }
            if let text = view as? NSTextView { return text.isEditable ? [text] : [] }
            return view is NSControl ? view.keyStops : view.subviews.flatMap(stops)
        }
        return subviews.flatMap(stops)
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
