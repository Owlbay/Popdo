import AppKit
import Contracts
import Look
import Words

/// 贴在选区右侧的拼接预览：最近拼上的部分、接缝、屏幕上正是哪一段，以及撤回、取消、完成。
/// 不收键盘：用户可能正用空格或翻页键滚动。
final class SidePreview: FloatingPlate {
    private static let width: CGFloat = 180, inset: CGFloat = 12
    let picture = Shown()
    private let size = NSTextField(labelWithString: ""), undo: FloatingBarButton, cancel: FloatingBarButton, finish: FloatingBarButton
    private lazy var tall = heightAnchor.constraint(equalToConstant: 0)

    init(run: @escaping (ScrollCommand) -> Void) {
        undo = FloatingBarButton(tr("撤回末段"), symbol: "arrow.uturn.backward") { run(.undo) }
        cancel = FloatingBarButton(tr("取消"), symbol: "xmark") { run(.cancel) }
        finish = FloatingBarButton(tr("完成")) { run(.finish) }
        super.init(radius: 14)
        size.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        [picture, size, undo, cancel, finish].forEach(addSubview)
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel(tr("拼接预览"))
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: Self.width), tall])
        update()
    }
    override var isFlipped: Bool { true }

    /// - Parameters:
    ///   - size: 成图现在的像素尺寸。
    ///   - viewport: 选区的像素高，也就是黄框有多高。
    func show(_ size: (width: Int, height: Int), viewport: Int, seams: [Int], canUndo: Bool, isPaused: Bool) {
        picture.size = size; picture.viewport = viewport; picture.seams = seams; picture.isPaused = isPaused
        self.size.stringValue = picture.horizontal ? "\(size.height) × \(size.width)" : "\(size.width) × \(size.height)"
        undo.isEnabled = canUndo
        update()
    }
    private func update() {
        let tall = Self.inset + picture.tall + 10 + 15 + 10 + 32 + 10
        guard tall != self.tall.constant else { return }
        self.tall.constant = tall
        needsLayout = true
        (window as? FloatingPanel)?.fit()
    }
    override func layout() {
        super.layout()
        let inset = Self.inset
        picture.frame = CGRect(x: inset, y: inset, width: Shown.width, height: picture.tall)
        size.frame = CGRect(x: inset - 2, y: picture.frame.maxY + 10, width: Shown.width + 4, height: 15)
        let y = size.frame.maxY + 10, wide = finish.intrinsicContentSize.width
        undo.frame = CGRect(x: inset - 4, y: y, width: 34, height: 32)
        cancel.frame = CGRect(x: undo.frame.maxX, y: y, width: 34, height: 32)
        finish.frame = CGRect(x: bounds.width - inset + 4 - wide, y: y, width: wide, height: 32)
    }

    /// 缩略图本身。底部对齐，放不下时只露出最近的部分。
    final class Shown: NSView {
        static let width: CGFloat = 156, tallest: CGFloat = 330
        /// 每段是从某一行画起的一条，后来的盖住先前的：接缝以上的行不会再变，不必每次整张重画。
        private var pieces: [(start: Int, rows: Int, image: CGImage)] = []
        var size: (width: Int, height: Int) = (1, 0) { didSet { needsDisplay = true } }
        var horizontal = false
        var viewport = 0, seams: [Int] = [], isPaused = false
        private var scale: CGFloat { Self.width / CGFloat(max(1, size.width)) }
        var tall: CGFloat { horizontal ? Self.width : min(Self.tallest, max(1, (CGFloat(size.height) * scale).rounded())) }
        override var isFlipped: Bool { true }
        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.cornerRadius = 4; layer?.masksToBounds = true
            setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel(tr("拼接预览"))
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        /// 从 `row` 起换成这一条；nil 是撤回之后那里没有东西了。
        func replace(from row: Int, with image: CGImage?, rows: Int) {
            pieces.removeAll { $0.start >= row }
            if let image { pieces.append((row, rows, image)) }
            needsDisplay = true
        }
        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext, size.height > 0 else { return }
            if horizontal { context.concatenate(CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)) }
            let scale = scale, top = bounds.height - CGFloat(size.height) * scale
            context.interpolationQuality = .high
            for piece in pieces { context.drawTopLeft(piece.image, in: CGRect(x: 0, y: top + CGFloat(piece.start) * scale, width: bounds.width, height: CGFloat(piece.rows) * scale)) }
            NSColor.brandInk.setFill()
            // 贴着末尾的那条会压在黄框上，不画。
            for seam in seams where size.height - seam > 40 { CGRect(x: bounds.width - 12, y: (top + CGFloat(seam) * scale).rounded(), width: 12, height: 2).fill() }
            let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.5, yRadius: 3.5)
            NSColor.separatorColor.setStroke(); edge.stroke()
            let now = NSBezierPath(rect: CGRect(x: 1, y: bounds.height - CGFloat(viewport) * scale + 1, width: bounds.width - 2, height: CGFloat(viewport) * scale - 2))
            now.lineWidth = 2
            if isPaused { now.setLineDash([6, 4], count: 2, phase: 0) }
            NSColor.brandYellow.setStroke(); now.stroke()
        }
    }
}
