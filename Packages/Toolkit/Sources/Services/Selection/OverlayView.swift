import AppKit

/// 一块屏幕上的选区界面。只做两件事：把 `scene` 画出来，把鼠标与按键换算成像素事件交出去。
final class OverlayView: NSView {
    enum Event {
        /// 坐标为该屏像素、左上原点、未取整，拖动时可能在屏幕外。
        case moved(CGPoint), down(CGPoint), dragged(CGPoint), up, left
        case cancel, accept, select
        /// 没有工具栏可去时的 Tab。
        case switchScreen(isBackward: Bool)
        case arrow(Int, Int, resizes: Bool, isCoarse: Bool)
    }
    enum Cursor: Equatable { case arrow, cross, grip(Geometry.Grip) }
    /// 矩形与坐标都是像素。
    struct Scene: Equatable {
        var selection: CGRect?, isAdjustable = false
        /// 指针或键盘所在、尚未选定的窗口。
        var outline: CGRect?
        /// 标签上写的尺寸，窗口伸出屏幕时大于看得见的部分。
        var size: CGSize?
        var loupe: CGPoint?
        var hint: String?
        /// 使用方要说的话，与 `hint` 各占一行。
        var notice: String?
        var showsToolbar = false
        var cursor = Cursor.arrow
        var value = ""
    }
    /// 边缘的感应范围（点）。
    static let reach: CGFloat = 6

    var send: (Event) -> Void = { _ in }
    var picture: CGImage? { didSet { canvas.picture = picture; loupe.picture = picture } }
    var scene = Scene() { didSet { if scene != oldValue { sceneChanged(from: oldValue) } } }
    var toolbar: ToolbarContainer? { didSet { toolbarChanged(from: oldValue) } }

    private let screen: SelectionScreen
    private let canvas = Canvas(), label = Badge(), hint = Badge(), notice = Badge(), loupe = Loupe()
    private var toolbarX: NSLayoutConstraint?, toolbarY: NSLayoutConstraint?

    init(screen: SelectionScreen, picture: CGImage?) {
        self.screen = screen; self.picture = picture
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        wantsLayer = true
        canvas.frame = bounds
        canvas.autoresizingMask = [.width, .height]
        canvas.picture = picture; loupe.picture = picture
        for view in [canvas, label, hint, notice, loupe] { addSubview(view) }
        for view in [label, hint, notice, loupe] { view.isHidden = true }
        label.setAccessibilityElement(false)   // 尺寸已在选区自己的值里
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect], owner: self))

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("截图选区，画面已冻结")
        setAccessibilityHelp("空格从中央开始选择。方向键移动或切换，Option 加方向键调整大小，再加 Shift 每次 10 像素。选定后 Tab 进入工具栏；截取区域且有多块屏幕时，选定前 Tab 换屏幕。回车确认，Esc 取消。")
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: 点与像素，只在这里换算

    private var scale: CGFloat { bounds.width > 0 ? screen.limit.width / bounds.width : 1 }
    func pixels(_ points: CGFloat) -> CGFloat { points * scale }
    func pixel(at point: CGPoint) -> CGPoint { CGPoint(x: point.x * scale, y: point.y * scale) }
    private func points(_ rect: CGRect) -> CGRect { rect.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)) }

    // MARK: 呈现

    private func sceneChanged(from old: Scene) {
        label.text = scene.size.map(ActiveSelection.text) ?? ""
        hint.text = scene.hint ?? ""
        notice.text = scene.notice ?? ""
        canvas.show(selection: scene.selection.map(points), isAdjustable: scene.isAdjustable, outline: scene.outline.map(points))
        loupe.point = scene.loupe
        if scene.cursor != old.cursor { setCursor() }
        setAccessibilityValue(scene.value)
        needsLayout = true
    }
    private func toolbarChanged(from old: ToolbarContainer?) {
        if old !== toolbar, old?.superview === self { old?.removeFromSuperview() }
        guard let toolbar else { return }
        addSubview(toolbar)
        let x = toolbar.leftAnchor.constraint(equalTo: leftAnchor), y = toolbar.topAnchor.constraint(equalTo: topAnchor)
        NSLayoutConstraint.activate([x, y])
        toolbarX = x; toolbarY = y
        toolbar.isHidden = true
        needsLayout = true
    }
    /// 刘海遮住的部分照样截得到，但控件不能放在那里。
    private var room: CGRect { safeAreaRect.intersection(bounds) }

    override func layout() {
        super.layout()
        var taken: [CGRect] = []
        let anchor = (scene.selection ?? scene.outline).map(points)
        if let toolbar, toolbar.superview === self {
            let isShown = scene.showsToolbar && anchor != nil
            if let anchor, isShown {
                // 内容由使用方增减，这里只读它排好后的尺寸。
                let frame = Geometry.toolbar(toolbar.frame.size, beside: anchor, in: room)
                if toolbar.frame.origin != frame.origin {
                    toolbarX?.constant = frame.minX; toolbarY?.constant = frame.minY
                    super.layout()   // 当场到位，不让它在旧位置闪一帧
                }
                taken.append(frame)
            }
            if toolbar.isHidden == isShown { toolbar.setShown(isShown); if !isShown { window?.makeFirstResponder(self) } }
        }
        label.isHidden = label.text.isEmpty || anchor == nil
        if let anchor, !label.isHidden {
            label.frame = Geometry.label(label.fittingSize, beside: anchor, avoiding: taken, in: room)
            taken.append(label.frame)
        }
        loupe.isHidden = scene.loupe == nil || picture == nil
        if let point = scene.loupe, !loupe.isHidden {
            loupe.frame = Geometry.loupe(Loupe.size, at: CGPoint(x: point.x / scale, y: point.y / scale), avoiding: taken, in: room)
            taken.append(loupe.frame)
        }
        hint.isHidden = hint.text.isEmpty
        if !hint.isHidden { hint.frame = Geometry.hint(hint.fittingSize, avoiding: taken, in: room); taken.append(hint.frame) }
        notice.isHidden = notice.text.isEmpty
        if !notice.isHidden { notice.frame = Geometry.notice(notice.fittingSize, beside: hint.isHidden ? nil : hint.frame, avoiding: taken, in: room) }
    }
    /// 键盘微调不移动焦点，旁白要靠这个通知才会读出新的尺寸。
    func announceValue() { NSAccessibility.post(element: self, notification: .valueChanged) }

    // MARK: 鼠标

    private func pixel(of event: NSEvent) -> CGPoint { pixel(at: convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) { send(.moved(pixel(of: event))) }
    override func mouseEntered(with event: NSEvent) { send(.moved(pixel(of: event))) }
    override func mouseExited(with event: NSEvent) { send(.left) }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); send(.down(pixel(of: event))) }
    override func mouseDragged(with event: NSEvent) { send(.dragged(pixel(of: event))) }
    override func mouseUp(with event: NSEvent) { send(.up); send(.moved(pixel(of: event))) }
    override func cursorUpdate(with event: NSEvent) { setCursor() }
    private func setCursor() {
        switch scene.cursor {
        case .arrow: NSCursor.arrow.set()
        case .cross: NSCursor.crosshair.set()
        case .grip(.inside): NSCursor.openHand.set()
        case .grip(.edges(let edges)):
            let position: NSCursor.FrameResizePosition = switch edges {
            case [.left, .top]: .topLeft
            case [.right, .top]: .topRight
            case [.left, .bottom]: .bottomLeft
            case [.right, .bottom]: .bottomRight
            case .left: .left
            case .right: .right
            case .top: .top
            default: .bottom
            }
            NSCursor.frameResize(position: position, directions: .all).set()
        }
    }

    // MARK: 按键。工具栏按钮有焦点时，它不处理的键沿响应链到这里，所以回车、Esc、方向键始终有效。

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags, coarse = modifiers.contains(.shift), resizes = modifiers.contains(.option)
        if modifiers.contains(.command) || modifiers.contains(.control) { return super.keyDown(with: event) }
        switch event.keyCode {
        case 53: send(.cancel)
        case 36, 76: if !event.isARepeat { send(.accept) }
        case 49:
            if event.isARepeat { return }
            // 用户没开「键盘导航」时，按钮即使有焦点也不理会空格，这里替它按下（已实测）。
            if let toolbar, let control = window?.firstResponder as? NSControl, control.isDescendant(of: toolbar) { control.performClick(nil) } else { send(.select) }
        case 48: focusToolbar(backward: coarse)
        case 123: send(.arrow(-1, 0, resizes: resizes, isCoarse: coarse))
        case 124: send(.arrow(1, 0, resizes: resizes, isCoarse: coarse))
        case 125: send(.arrow(0, 1, resizes: resizes, isCoarse: coarse))
        case 126: send(.arrow(0, -1, resizes: resizes, isCoarse: coarse))
        default: super.keyDown(with: event)
        }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, event.charactersIgnoringModifiers == "." { send(.cancel); return true }
        return super.performKeyEquivalent(with: event)
    }
    /// 系统默认只让 Tab 停在文本框上，按钮要用户另开「键盘导航」。选区里必须只用键盘也能点到工具栏，所以自己轮转。
    private func focusToolbar(backward: Bool) {
        guard let toolbar, !toolbar.isHidden else { return send(.switchScreen(isBackward: backward)) }
        let stops: [NSView] = [self] + toolbar.controls
        let at = stops.firstIndex { $0 === window?.firstResponder } ?? 0
        window?.makeFirstResponder(stops[(at + (backward ? -1 : 1) + stops.count) % stops.count])
    }
}
