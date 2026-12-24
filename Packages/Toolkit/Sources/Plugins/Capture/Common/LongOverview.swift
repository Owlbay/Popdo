import AppKit
import Look

/// 长图概览栏：整张缩略图、黄框标出正文正在看的位置、右侧的接缝刻度。点或拖即跳转。
/// 长截图完成窗与编辑窗口共用；编辑窗口不给接缝。
public final class LongOverview: NSView {
    /// 含右侧的分隔线。
    public static let width: CGFloat = 150
    /// 图比可视范围高过 3 倍才需要它。
    public static func isNeeded(imageHeight: CGFloat, visibleHeight: CGFloat) -> Bool { imageHeight > visibleHeight * 3 }
    private static let margin: CGFloat = 22, maxThumbnailWidth: CGFloat = 120, minFrameHeight: CGFloat = 8
    private static let side = NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 41 / 255, green: 41 / 255, blue: 43 / 255, alpha: 1) : NSColor(srgbRed: 242 / 255, green: 242 / 255, blue: 240 / 255, alpha: 1)
    }

    /// 缩略图，尺寸不限，按 `imageSize` 的比例画。
    public var thumbnail: CGImage? { didSet { needsDisplay = true } }
    /// 原图的像素尺寸。下面几个行号都是它的像素行。
    public var imageSize = CGSize.zero { didSet { needsDisplay = true } }
    public var seams: [Int] = [] { didSet { needsDisplay = true } }
    /// 正文里看得见的行。
    public var visible: Range<CGFloat> = 0..<0 { didSet { if visible != oldValue { needsDisplay = true } } }
    /// 用户点或拖到了别处：可见范围新的顶端，已限制在图内。正文滚过去之后再更新 `visible`。
    public var onMove: (CGFloat) -> Void = { _ in }
    /// 按下时指针离可见范围顶端多远，拖动中保持不变。
    private var grip: CGFloat?

    public init() {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("整张长图")
    }
    @available(*, unavailable) public required init?(coder: NSCoder) { fatalError() }
    public override var isFlipped: Bool { true }
    public override var intrinsicContentSize: NSSize { NSSize(width: Self.width, height: NSView.noIntrinsicMetric) }

    /// 缩略图的位置：上下各留 22，宽不超过 120，居中。
    var thumbnailFrame: CGRect {
        let area = CGRect(x: 0, y: 0, width: bounds.width - 1, height: bounds.height)
        guard imageSize.width > 0, imageSize.height > 0, area.height > Self.margin * 2 else { return .zero }
        let scale = min((area.height - Self.margin * 2) / imageSize.height, Self.maxThumbnailWidth / imageSize.width)
        let size = CGSize(width: max(1, (imageSize.width * scale).rounded()), height: max(1, (imageSize.height * scale).rounded()))
        return CGRect(x: ((area.width - size.width) / 2).rounded(), y: ((area.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }
    private var scale: CGFloat { imageSize.height > 0 ? thumbnailFrame.height / imageSize.height : 0 }
    /// 黄框里面那一圈，左右各超出缩略图 3。
    var visibleFrame: CGRect {
        let image = thumbnailFrame, height = min(image.height, max(Self.minFrameHeight, (visible.upperBound - visible.lowerBound) * scale))
        return CGRect(x: image.minX - 3, y: min(image.minY + visible.lowerBound * scale, image.maxY - height), width: image.width + 6, height: height)
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        Self.side.setFill(); bounds.fill()
        NSColor.separatorColor.setFill()
        CGRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill()
        let image = thumbnailFrame
        guard let thumbnail, !image.isEmpty else { return }

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -1), blur: 8, color: CGColor(gray: 0, alpha: 0.25))
        context.setFillColor(.white)
        context.fill(image)
        context.restoreGState()
        context.saveGState()
        context.interpolationQuality = .high
        context.translateBy(x: image.minX, y: image.maxY); context.scaleBy(x: 1, y: -1)
        context.draw(thumbnail, in: CGRect(origin: .zero, size: image.size))
        context.restoreGState()

        NSColor.secondaryLabelColor.setFill()
        for seam in seams { CGRect(x: image.maxX + 3, y: (image.minY + CGFloat(seam) * scale).rounded(), width: 6, height: 2).fill() }
        guard !visible.isEmpty else { return }
        for (inset, width, color) in [(-1, 2, NSColor.brandYellow), (-2.5, 1, .brandInk.withAlphaComponent(0.5))] as [(CGFloat, CGFloat, NSColor)] {
            let ring = NSBezierPath(roundedRect: visibleFrame.insetBy(dx: inset, dy: inset), xRadius: 2 - inset, yRadius: 2 - inset)
            ring.lineWidth = width
            color.setStroke(); ring.stroke()
        }
    }

    // MARK: 点与拖

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override func mouseDown(with event: NSEvent) {
        guard scale > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        // 按在框里就接着拖；按在别处，那里成为正中。
        grip = visibleFrame.contains(point) ? point.y - visibleFrame.minY : visibleFrame.height / 2
        move(to: point)
    }
    public override func mouseDragged(with event: NSEvent) { if grip != nil { move(to: convert(event.locationInWindow, from: nil)) } }
    public override func mouseUp(with event: NSEvent) { grip = nil }
    private func move(to point: CGPoint) {
        let top = (point.y - (grip ?? 0) - thumbnailFrame.minY) / scale
        onMove(max(0, min(top, imageSize.height - (visible.upperBound - visible.lowerBound))))
    }
}
