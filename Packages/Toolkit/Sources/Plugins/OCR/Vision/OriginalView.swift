import AppKit
import Contracts
import Look

/// 左边的原图：勾选的行描框，拿不准的行画虚线；点框等于勾选那一行；缩小范围时在上面拖一个矩形。
final class OriginalView: NSView {
    private static let margin: CGFloat = 32
    /// 拿不准的行的虚线框，`#9A5B00`。
    private static let doubt = NSColor(srgbRed: 154 / 255, green: 91 / 255, blue: 0, alpha: 1)
    private let model: ReviewModel
    /// 正在拖的矩形，图内像素。
    private var drag: (start: CGPoint, rect: CGRect)?
    init(_ model: ReviewModel) {
        self.model = model
        super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel(Wording.original)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    /// 随可见范围排版。放得下就整张居中；很长的图按宽度放，上下滚动，否则字小得看不见。
    func fit(_ room: CGSize) {
        guard let picture = model.picture else { return setFrameSize(room) }
        let size = picture.pointSize, margin = min(Self.margin, room.width / 8, room.height / 8)
        let wide = min(1, (room.width - margin * 2) / size.width), whole = min(wide, (room.height - margin * 2) / size.height)
        scale = max(0.01, whole < wide * 0.4 ? wide : whole)
        setFrameSize(CGSize(width: room.width, height: max(room.height, size.height * scale + margin * 2)))
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }
    private var scale: CGFloat = 1
    /// 图在视图里的位置。
    private var area: CGRect {
        guard let size = model.picture?.pointSize else { return .null }
        return CGRect(x: ((bounds.width - size.width * scale) / 2).rounded(), y: ((bounds.height - size.height * scale) / 2).rounded(), width: size.width * scale, height: size.height * scale)
    }
    /// 每个图像像素占几点。
    private var zoom: CGFloat { model.picture.map { scale / $0.scale } ?? 1 }
    private func place(_ rect: CGRect) -> CGRect {
        CGRect(x: area.minX + rect.minX * zoom, y: area.minY + rect.minY * zoom, width: rect.width * zoom, height: rect.height * zoom)
    }
    /// 一行的框，比字略大一圈。
    func box(of row: ReviewModel.Row) -> CGRect? { row.frame.map { place($0).insetBy(dx: -4, dy: -2) } }
    func reveal(_ row: ReviewModel.Row) { if let box = box(of: row) { scrollToVisible(box.insetBy(dx: 0, dy: -20)) } }

    override func draw(_ dirtyRect: NSRect) {
        guard let picture = model.picture, let image = try? picture.cgImage(), let context = NSGraphicsContext.current?.cgContext else { return }
        let area = area
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -2), blur: 14, color: CGColor(gray: 0, alpha: 0.2))
        context.setFillColor(.white)
        context.fill(area)
        context.restoreGState()
        context.interpolationQuality = .high
        context.drawTopLeft(image, in: area)
        // 图的底色与外观、主题都无关，框的颜色也不跟着变。强调色分深浅，取浅色的那个。
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
            for row in model.rows {
                guard let box = box(of: row), box.intersects(dirtyRect) else { continue }
                if row.isDoubtful { stroke(box, Self.doubt, fill: NSColor(srgbRed: 1, green: 0.667, blue: 0, alpha: 0.14), dash: [4, 3]) }
                if row.isOn { stroke(row.isDoubtful ? box.insetBy(dx: -2, dy: -2) : box, .controlAccentColor, fill: .controlAccentColor.withAlphaComponent(0.1)) }
            }
        }
        guard let region = drag?.rect ?? model.region else { return }
        let hole = place(region), shade = NSBezierPath(rect: area)
        shade.append(NSBezierPath(rect: hole))
        shade.windingRule = .evenOdd
        NSColor.captureDim.setFill()
        shade.fill()
        if drag != nil {
            NSColor.brandYellow.setStroke()
            let frame = NSBezierPath(rect: hole.insetBy(dx: -0.75, dy: -0.75))
            frame.lineWidth = 1.5
            frame.stroke()
        }
    }
    private func stroke(_ box: CGRect, _ color: NSColor, fill: NSColor, dash: [CGFloat] = []) {
        let path = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
        path.lineWidth = 1.5
        if !dash.isEmpty { path.setLineDash(dash, count: dash.count, phase: 0) }
        fill.setFill()
        path.fill()
        color.setStroke()
        path.stroke()
    }

    // MARK: 鼠标

    override func resetCursorRects() { if model.isCropping { addCursorRect(visibleRect, cursor: .crosshair) } }
    /// 视图里的一点换成图内像素，夹在图里。
    private func pixel(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil), area = area
        return CGPoint(x: (min(max(point.x, area.minX), area.maxX) - area.minX) / zoom, y: (min(max(point.y, area.minY), area.maxY) - area.minY) / zoom)
    }
    override func mouseDown(with event: NSEvent) {
        guard model.picture != nil else { return }
        if model.isCropping { drag = (pixel(event), .zero); return }
        let point = convert(event.locationInWindow, from: nil)
        // 框可能套着，点中的是最小的那个。
        guard let row = model.rows.filter({ box(of: $0)?.contains(point) == true }).min(by: { $0.frame!.width * $0.frame!.height < $1.frame!.width * $1.frame!.height }) else { return }
        model.focused = row.id
        model.toggle(row.id)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = drag?.start else { return }
        let end = pixel(event)
        drag?.rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        autoscroll(with: event)
        needsDisplay = true
    }
    /// 不在缩小范围了（按了 Esc、换了图），拖到一半的不算。
    func dropDrag() { drag = nil }
    override func mouseUp(with event: NSEvent) {
        guard let rect = drag?.rect else { return }
        drag = nil
        needsDisplay = true
        if model.isCropping { model.crop(to: rect) }
    }
}
