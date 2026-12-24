import AppKit
import CaptureCommon

/// 编辑窗口左侧的长图概览。图比画布高过 3 倍才占地方，缩略图连标注一起画。
final class OverviewColumn: NSView {
    private let canvas: Canvas, scroll: CanvasScrollView, overview = LongOverview()
    private lazy var width = widthAnchor.constraint(equalToConstant: 0)
    private(set) var isShown = false

    init(_ scroll: CanvasScrollView, canvas: Canvas) {
        self.canvas = canvas; self.scroll = scroll
        super.init(frame: .zero)
        clipsToBounds = true
        width.isActive = true
        overview.isHidden = true
        overview.onMove = { [weak scroll] in scroll?.scroll(toRow: $0) }
        addSubview(overview)
        for (name, view) in [(NSView.boundsDidChangeNotification, scroll.contentView), (NSView.frameDidChangeNotification, scroll.canvasView)] {
            NotificationCenter.default.addObserver(self, selector: #selector(moved), name: name, object: view)
        }
        follow(self) { $0.refresh() }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        overview.frame = CGRect(x: 0, y: 0, width: LongOverview.width, height: bounds.height)
        update()
    }
    /// 按实际大小算图有多高，不看现在缩放到多少，所以缩放时它不会忽隐忽现。
    private func update() {
        let isNeeded = bounds.height > 0 && LongOverview.isNeeded(imageHeight: canvas.area.height / canvas.backdrop.base.scale, visibleHeight: bounds.height)
        if isNeeded != isShown {
            isShown = isNeeded
            width.constant = isNeeded ? LongOverview.width : 0
            overview.isHidden = !isNeeded
            window?.contentMinSize.width = Placement.minimum.width + width.constant   // 画布区仍放得下样式条
            scroll.fitsWidth = isNeeded
            if isNeeded { refresh() }
        }
        moved()
    }
    private func refresh() {
        let area = canvas.area
        needsLayout = true   // 裁剪后可能不够高了，或又够了
        guard isShown else { return }
        overview.imageSize = area.size
        overview.thumbnail = canvas.miniature(canvas.shown, area, CGSize(width: 240, height: 2400), fills: false)
    }
    @objc private func moved() { if isShown { overview.visible = scroll.visibleRows } }
}

extension Canvas {
    /// 缩小后的样子，盖住的内容在这里也是盖住的。
    /// - Parameter fills: 填满 `size` 居中裁掉多余的；否则整张放进去，图多大就多大。
    func miniature(_ document: Document, _ area: CGRect, _ size: CGSize, fills: Bool) -> CGImage? {
        let scale = fills ? max(size.width / area.width, size.height / area.height) : min(1, size.width / area.width, size.height / area.height)
        let size = fills ? size : CGSize(width: max(1, (area.width * scale).rounded()), height: max(1, (area.height * scale).rounded()))
        guard let image = try? backdrop.level(for: scale),
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -area.midX, y: -area.midY)
        Painter(size: backdrop.size, image: image, interpolation: .medium, pixelated: pixelated).draw(document, in: context)
        return context.makeImage()
    }
}
