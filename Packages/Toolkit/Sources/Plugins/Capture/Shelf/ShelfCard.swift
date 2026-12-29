import AppKit
import Contracts
import Look
import Words

/// 架子上的一张缩略图，两种摆法共用。按住拖出文件；指针移上来出「移除」「更多」；右键、⌘K 与旁白用同一份菜单。单击不做事。
final class ShelfCard: NSView {
    static let radius: CGFloat = 8
    /// 再小的图也放得下两个按钮。
    private static let least = CGSize(width: 76, height: 36)

    let item: ShelfItem
    private weak var shelf: ShelfComponent?
    /// 移出架子时那边会放掉，这里留到这张卡撤下。
    private let picture: CGImage?, pictureSize: CGSize, isLong: Bool
    private var drag: ShelfDrag?
    /// 真的拖起来了；拖动结束了。
    var onLift: () -> Void = {}, onDrop: () -> Void = {}
    /// 菜单收起后，指针多半已经不在原处。
    var onMenuClosed: () -> Void = {}

    private(set) lazy var removeTool = ShelfTool(tr("移除"), symbol: "xmark", key: "⌫") { [weak self] in if let self { self.shelf?.remove(self.item) } }
    private(set) lazy var moreTool: ShelfTool = {
        let tool = ShelfTool(tr("更多"), symbol: "ellipsis", key: "⌘K") { [weak self] in if let self { self.openMenu(at: CGPoint(x: 0, y: -4), in: self.moreTool) } }
        tool.button.cell?.setAccessibilityRole(.menuButton)
        return tool
    }()
    private var wait: FloatingPlate?

    var isHovered = false { didSet { if isHovered != oldValue { removeTool.isHidden = !isHovered; moreTool.isHidden = !isHovered } } }
    /// 键盘选中的那张。
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    /// 按住了，文件还没备好。
    private(set) var isWaiting = false { didSet { if isWaiting != oldValue { showWait() } } }

    init(_ item: ShelfItem, on shelf: ShelfComponent) {
        self.item = item; self.shelf = shelf
        picture = item.thumbnail?.picture; pictureSize = item.thumbnail?.size ?? Self.least; isLong = item.thumbnail?.isLong ?? false
        // 缩放算出来的 168 可能多出一点点，不能因此进成 169。
        super.init(frame: CGRect(x: 0, y: 0, width: max(Self.least.width, (pictureSize.width - 0.01).rounded(.up)), height: max(Self.least.height, (pictureSize.height - 0.01).rounded(.up))))
        wantsLayer = true
        focusRingType = .none
        for tool in [removeTool, moreTool] { tool.isHidden = true; addSubview(tool) }
        if !shelf.canMakeFiles { toolTip = tr("没有地方存临时图片，不能拖出") }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(Self.name(of: item))
        setAccessibilityHelp(tr("按住拖到别处。用键盘时，⌘K 打开菜单，用「复制为文件」或「保存…」代替拖动，Esc 交还键盘"))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    static func name(of item: ShelfItem) -> String { tr("截图 \(Words.date(item.arrivedAt, .dateTime.hour().minute()))（\(String(item.width)) × \(String(item.height))）") }

    // MARK: 样子

    override func layout() {
        super.layout()
        let top = bounds.height - 6 - ShelfTool.size.height
        removeTool.setFrameOrigin(CGPoint(x: 6, y: top))
        moreTool.setFrameOrigin(CGPoint(x: bounds.width - 6 - ShelfTool.size.width, y: top))
        wait?.frame = CGRect(x: (bounds.midX - 16).rounded(), y: (bounds.midY - 16).rounded(), width: 32, height: 32)
    }
    /// 图在卡里的位置：差不到一点的补满，免得露出一条底色。
    private var pictureRect: CGRect {
        let width = bounds.width - pictureSize.width < 1 ? bounds.width : pictureSize.width, height = bounds.height - pictureSize.height < 1 ? bounds.height : pictureSize.height
        return CGRect(x: ((bounds.width - width) / 2).rounded(), y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let shape = NSBezierPath(roundedRect: bounds, xRadius: Self.radius, yRadius: Self.radius)
        context.saveGState()
        shape.addClip()
        NSColor.stage.setFill(); bounds.fill()   // 小图、细长的图四周，和透明的图后面
        if let picture {
            context.interpolationQuality = .high
            context.draw(picture, in: pictureRect)
        }
        // 只取了顶上一段：底边渐隐，看得出下面还有。
        if isLong { NSGradient(starting: .stage, ending: .stage.withAlphaComponent(0))?.draw(in: CGRect(x: 0, y: 0, width: bounds.width, height: 36), angle: 90) }
        context.restoreGState()
        if isSelected || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            let line: CGFloat = isSelected ? 2 : 1, edge = NSBezierPath(roundedRect: bounds.insetBy(dx: line / 2, dy: line / 2), xRadius: Self.radius - line / 2, yRadius: Self.radius - line / 2)
            (isSelected ? NSColor.controlAccentColor : .separatorColor).setStroke()
            edge.lineWidth = line; edge.stroke()
        }
    }
    private func showWait() {
        wait?.removeFromSuperview(); wait = nil
        guard isWaiting else { return }
        let plate = FloatingPlate(radius: Self.radius, elevation: .label), circle = NSProgressIndicator(frame: CGRect(x: 8, y: 8, width: 16, height: 16))
        circle.style = .spinning; circle.controlSize = .small
        circle.startAnimation(nil)
        plate.addSubview(circle)
        addSubview(plate)
        wait = plate; needsLayout = true
    }
    /// 新来的一张轻轻浮上来。
    func appear(then done: @escaping () -> Void) {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated(done) }
        let fade = CABasicAnimation(keyPath: "opacity"), rise = CABasicAnimation(keyPath: "transform.translation.y"), both = CAAnimationGroup()
        fade.fromValue = 0; rise.fromValue = -8
        both.animations = [fade, rise]; both.duration = 0.18; both.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(both, forKey: "appear")
        CATransaction.commit()
    }

    // MARK: 鼠标

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        guard let shelf, shelf.canMakeFiles else { return }
        let drag = ShelfDrag(event)
        self.drag = drag
        isWaiting = item.png == nil   // 写文件只要一瞬，不必转圈
        drag.preparation = shelf.acts.prepare(item) { [weak self, weak drag] result in
            guard let self, let drag, self.drag === drag else { return }
            isWaiting = false
            guard window != nil else { self.drag = nil; return }   // 按着的时候图被移走，或整个架子藏起了
            switch result {
            case .success(let file): drag.file = file
            case .failure(let error): self.drag = nil; self.shelf?.report(error, on: item)
            }
        }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let drag, let file = drag.file, drag.isPulled(to: event), window != nil, let shelf else { return }
        self.drag = nil
        drag.lift(file, picture: NSImage(size: bounds.size, flipped: false) { [picture, pictureRect] _ in
            if let picture { NSGraphicsContext.current?.cgContext.draw(picture, in: pictureRect) }
            return true
        }, frame: bounds, from: self, by: shelf.environment.hands, onEnd: onDrop)
        onLift()
    }
    override func mouseUp(with event: NSEvent) { drag = nil; isWaiting = false }
    override func rightMouseDown(with event: NSEvent) { openMenu(at: convert(event.locationInWindow, from: nil), in: self) }

    /// 键盘打开时弹在左上角。
    func openMenu() { openMenu(at: CGPoint(x: 8, y: bounds.height - 8), in: self) }
    private func openMenu(at point: CGPoint, in view: NSView) {
        guard let shelf else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.items = shelf.acts.menu(for: item)
        shelf.use(.menu, true)
        shelf.environment.hands.popUp(menu, point, view)
        shelf.use(.menu, false)
        onMenuClosed()
    }

    // MARK: 旁白

    /// 两个小按钮只给指针用，要做的事都在自定义操作里。
    override func accessibilityChildren() -> [Any]? { [] }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        shelf?.acts.menu(for: item).compactMap { $0 as? ShelfMenuItem }.filter(\.isEnabled).map { item in NSAccessibilityCustomAction(name: item.title) { item.run(); return true } }
    }
    override func accessibilityPerformShowMenu() -> Bool { openMenu(); return true }
}
