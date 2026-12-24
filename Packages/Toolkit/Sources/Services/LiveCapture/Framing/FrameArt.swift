import AppKit
import Look

/// 各种黄框。只画边，不画压暗；坐标是视图的点，左上原点。
final class FrameArt: CALayer {
    enum Style: Equatable {
        /// 取景：区域细框加角标，窗口粗框，整块屏贴着边的一圈。
        case region, window, display
        /// 录制中：外扩的一圈，暂停时是虚线。
        case live(isDashed: Bool, isWindow: Bool)
        /// 细框加角标，长截图用。
        case corners
    }
    private let ink = CAShapeLayer(), gold = CAShapeLayer(), marks = CAShapeLayer()
    override init() {
        super.init()
        for part in [ink, gold, marks] { part.fillColor = nil; addSublayer(part) }
        for part in [gold, marks] { part.strokeColor = NSColor.brandYellow.cgColor }
        marks.lineWidth = 4; marks.lineJoin = .round
    }
    override init(layer: Any) { super.init(layer: layer) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// `rect` 是要录的范围；整块屏时传屏幕，框画在里侧。
    func show(_ style: Style?, _ rect: CGRect, scale: CGFloat) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        for part in [ink, gold, marks] { part.frame = bounds; part.contentsScale = scale }
        guard let style else { for part in [ink, gold, marks] { part.path = nil }; return }
        /// 离范围边多远画一圈多粗的线，`out` 是线的内缘。
        func ring(_ layer: CAShapeLayer, out: CGFloat, _ width: CGFloat, radius: CGFloat = 0) {
            layer.lineWidth = width
            let line = rect.insetBy(dx: -(out + width / 2), dy: -(out + width / 2)), radius = min(radius, line.width / 2, line.height / 2)
            layer.path = CGPath(roundedRect: line, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        var shade: CGFloat = 0.55, dashes: [NSNumber]?
        marks.path = nil
        switch style {
        case .region: ring(gold, out: 0, 1.5); ring(ink, out: 1.5, 1); marks.path = Self.marks(rect)
        case .corners: ring(gold, out: 0, 2); ring(ink, out: 2, 1); marks.path = Self.marks(rect)
        case .window: ring(gold, out: 0, 4, radius: 13); ring(ink, out: 4, 1, radius: 15.5)
        case .display,
             .live(_, isWindow: false) where rect == bounds:
            // 外侧没有地方，往里收 6 点。
            let isDashed = style == .live(isDashed: true, isWindow: false)
            ring(gold, out: -4.5, 3, radius: 6); ring(ink, out: -5.5, 5, radius: 6)
            shade = isDashed ? 0.4 : 0.6; dashes = isDashed ? [12, 8] : nil
        case .live(let isDashed, let isWindow):
            let radius: CGFloat = isWindow ? 13 : 6
            ring(gold, out: 1.5, 3, radius: radius); ring(ink, out: 0.5, 5, radius: radius)
            shade = isDashed ? 0.4 : 0.6; dashes = isDashed ? [12, 8] : nil
        }
        gold.lineDashPattern = dashes
        ink.strokeColor = NSColor.brandInk.withAlphaComponent(shade).cgColor
    }
    /// 四个角标，线宽 4、外角圆 6。范围小时缩短，同一条边上的两段不连成一片。
    private static func marks(_ rect: CGRect) -> CGPath {
        let path = CGMutablePath(), line = rect.insetBy(dx: -2, dy: -2), radius: CGFloat = 4
        let across = min(24, max(radius, line.width / 3)), down = min(24, max(radius, line.height / 3))
        for (x, dx) in [(line.minX, 1), (line.maxX, -1)] as [(CGFloat, CGFloat)] {
            for (y, dy) in [(line.minY, 1), (line.maxY, -1)] as [(CGFloat, CGFloat)] {
                path.move(to: CGPoint(x: x + dx * across, y: y))
                path.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x, y: y + dy * down), radius: radius)
                path.addLine(to: CGPoint(x: x, y: y + dy * down))
            }
        }
        return path
    }
}
