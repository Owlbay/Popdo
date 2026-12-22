import AppKit
import Contracts

/// 贴图的画面与鼠标操作。拖动任意处移动，拖四角缩放，右键出菜单。
final class PinBoard: NSView {
    enum Body { case image(PinImageView), text(PinTextView) }
    let body: Body
    private let ring = PinRing(), closeButton = NSButton()
    var isHovered = false { didSet { updateChrome() } }
    var isFocused = false { didSet { updateChrome() } }
    private var corner: (start: CGRect, grabbed: CGPoint, anchor: CGPoint)?
    private var pinPanel: PinPanel? { window as? PinPanel }
    private var bodyView: NSView { switch body { case .image(let view): view; case .text(let view): view } }

    init(body: Body, label: String, menu: NSMenu) {
        self.body = body
        super.init(frame: .zero)
        wantsLayer = true
        self.menu = menu
        if case .text = body { layer?.cornerRadius = 8; layer?.masksToBounds = true }
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭贴图")?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .regular).applying(.init(paletteColors: [.white, .black.withAlphaComponent(0.65)])))
        closeButton.isBordered = false; closeButton.imagePosition = .imageOnly
        closeButton.toolTip = "关闭"
        closeButton.refusesFirstResponder = true   // 按键操作的对象始终是贴图本身，Tab 用来换贴图
        closeButton.target = self; closeButton.action = #selector(closePin)
        [bodyView, ring, closeButton].forEach(addSubview)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        updateChrome()

        setAccessibilityElement(true)
        setAccessibilityLabel(label)
        setAccessibilityHelp("方向键移动，Tab 换下一张，⌘K 打开菜单，Esc 交还键盘")
        switch body {
        case .image: setAccessibilityRole(.image)
        case .text(let view): setAccessibilityRole(.staticText); setAccessibilityValue(view.plainText)
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        switch body {
        // 半点的尺寸窗口给不了，按图片自己的尺寸贴左上角，免得原尺寸时被拉伸一个像素而发虚。
        case .image(let view):
            let size = view.natural.scaled(pinPanel?.zoom ?? 1)
            view.frame = CGRect(x: 0, y: bounds.height - size.height, width: size.width, height: size.height)
        case .text(let view): view.frame = bounds; view.tile()   // 只变了缩放、尺寸凑巧相同时也要重排
        }
        ring.frame = bounds
        closeButton.frame = CGRect(x: bounds.width - 24, y: bounds.height - 24, width: 20, height: 20)   // 放右上：左上会盖住第一个字
        updateChrome()
    }
    private func updateChrome() {
        ring.isHidden = !isFocused
        closeButton.isHidden = !(isHovered || isFocused) || bounds.width < 48 || bounds.height < 28
    }
    @objc private func closePin() { pinPanel?.onClose() }
    func clear() { if case .image(let view) = body { view.clear() } }

    // MARK: 鼠标

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// 除了关闭按钮和滚动条，都由这里处理。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton || hit is NSScroller ? hit : self
    }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func mouseDown(with event: NSEvent) {
        guard let panel = pinPanel else { return }
        panel.show()   // 点击会把窗口提到最前；有询问时要立即回到它后面
        let point = convert(event.locationInWindow, from: nil), edge: CGFloat = 10
        let isSide = point.x < edge || point.x > bounds.width - edge, isEnd = point.y < edge || point.y > bounds.height - edge
        guard isSide, isEnd else { return panel.performDrag(with: event) }
        let frame = panel.frame
        corner = (frame, panel.pointer(), CGPoint(x: point.x < edge ? frame.maxX : frame.minX, y: point.y < edge ? frame.maxY : frame.minY))
    }
    override func mouseDragged(with event: NSEvent) {
        guard let corner, let panel = pinPanel else { return }
        let now = panel.pointer()
        let width = corner.start.width + (now.x - corner.grabbed.x) * (corner.anchor.x == corner.start.minX ? 1 : -1)
        let height = corner.start.height + (now.y - corner.grabbed.y) * (corner.anchor.y == corner.start.minY ? 1 : -1)
        panel.stretch(to: CGSize(width: width, height: height), around: corner.anchor)
    }
    override func mouseUp(with event: NSEvent) { corner = nil }

    override func resetCursorRects() {
        let side: CGFloat = 10
        for (x, y, position) in [(0, 0, NSCursor.FrameResizePosition.bottomLeft), (bounds.width - side, 0, .bottomRight),
                                 (0, bounds.height - side, .topLeft), (bounds.width - side, bounds.height - side, .topRight)] {
            addCursorRect(CGRect(x: x, y: y, width: side, height: side), cursor: .frameResize(position: position, directions: .all))
        }
    }
    override func magnify(with event: NSEvent) { zoom(by: 1 + event.magnification) }
    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            zoom(by: 1 + max(-0.5, min(0.5, event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.005 : 0.05))))
        } else if case .text(let view) = body { view.scrollWheel(with: event) }
    }
    private func zoom(by factor: CGFloat) {
        guard let panel = pinPanel else { return }
        panel.zoom(by: factor, around: panel.pointer())
    }
}

extension CGSize {
    func scaled(_ factor: CGFloat) -> CGSize { CGSize(width: width * factor, height: height * factor) }
}

/// 图片交给图层显示，由显卡缩放。不用 `draw(_:)`：那样每扇窗要另备一份与窗口等大的位图，放大后比图本身还大。
/// 图层里的就是账上那一份，关闭时与引用一起清掉。
final class PinImageView: NSView {
    let natural: CGSize
    private let image: ImageRef
    init(_ image: ImageRef) {
        self.image = image; natural = image.pointSize
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        needsDisplay = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.contentsGravity = .resize
        layer?.minificationFilter = .trilinear   // 缩小后文字仍能辨认
        layer?.contents = try? image.cgImage()   // 已释放时为 nil
    }
    func clear() { layer?.contents = nil }
}

/// 键盘正在操作的那张。
private final class PinRing: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.borderWidth = 3; layer?.borderColor = NSColor.controlAccentColor.cgColor }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 文字与双语。窗口多宽就按多宽折行，放不下的滚动查看。
final class PinTextView: NSScrollView {
    private final class Sheet: NSView {
        var page: TextPage, zoom: CGFloat = 1
        init(_ page: TextPage) { self.page = page; super.init(frame: .zero) }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.scaleBy(x: zoom, y: zoom)
            page.draw(in: CGRect(x: dirtyRect.minX / zoom, y: dirtyRect.minY / zoom, width: dirtyRect.width / zoom, height: dirtyRect.height / zoom))
        }
    }
    private let rows: [TextPage.Row], sheet: Sheet
    private var zoom: CGFloat { (window as? PinPanel)?.zoom ?? 1 }
    var page: TextPage { sheet.page }
    var plainText: String { rows.flatMap { [$0.text, $0.translation].compactMap(\.self) }.joined(separator: "\n") }

    init(_ rows: [TextPage.Row]) {
        self.rows = rows
        sheet = Sheet(TextPage(rows, width: TextPage.naturalWidth(rows)))
        super.init(frame: .zero)
        documentView = sheet
        hasVerticalScroller = true; autohidesScrollers = true
        backgroundColor = .textBackgroundColor
        automaticallyAdjustsContentInsets = false
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func tile() {
        super.tile()
        let width = contentView.bounds.width
        guard width > 0 else { return }
        if sheet.zoom != zoom || abs(sheet.page.size.width - width / zoom) > 0.01 {
            sheet.page = TextPage(rows, width: width / zoom); sheet.zoom = zoom
            sheet.needsDisplay = true
        }
        sheet.setFrameSize(CGSize(width: width, height: max(contentView.bounds.height, sheet.page.size.height * zoom)))
    }
}
