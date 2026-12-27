import AppKit
import Look
import Words

/// 一块屏上的取景层。画面是活的，不冻结：只压暗、画框，把鼠标与按键换算成像素交给 `Framing`。
final class FramingView: NSView {
    private let framing: Framing, index: Int
    private var screen: LiveScreen { framing.screens[index] }
    private let dim = CAShapeLayer(), chosen = FrameArt(), pointed = FrameArt()
    private let size = LiveBadge(), caution = LiveBadge(), hint = LiveBadge(height: 30, points: 13)
    private let bar: PrepBar, pill: CountPill
    private var strip: StatusStrip?
    private let ring = FocusRing()

    init(_ framing: Framing, screen index: Int) {
        self.framing = framing; self.index = index
        bar = PrepBar(framing)
        pill = CountPill(skip: { framing.send(.skip) }, cancel: { framing.send(.cancel) })
        super.init(frame: CGRect(origin: .zero, size: framing.screens[index].frame.size))
        wantsLayer = true
        // 全透明的地方系统会把点击放给后面的应用，所以范围里面也垫一层看不出来的底。
        dim.fillColor = NSColor.captureDim.cgColor
        dim.fillRule = .evenOdd
        caution.words = .init(main: tr("通知和新窗口也会录进去"), isCaution: true)
        size.run = { [weak self] in self?.chooseScreen(from: $0) }
        for view in [size, caution, hint, bar, pill] { view.isHidden = true; addSubview(view) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel(tr("选择录制范围"))
        setAccessibilityHelp(tr("空格选定，方向键移动区域，Option 加方向键调整大小，再加 Shift 每次 10 像素。Tab 进入准备条，回车开始，Esc 取消。"))
        render()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    /// 图层要插在所有子视图下面，第一次有图层时才加得进去。
    override func makeBackingLayer() -> CALayer {
        let root = CALayer()
        for part in [dim, pointed, chosen] { root.addSublayer(part) }
        return root
    }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var scale: CGFloat { bounds.width > 0 ? screen.limit.width / bounds.width : 1 }
    private func points(_ rect: CGRect) -> CGRect { rect.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)) }
    /// 刘海遮住的部分照样录得到，但控件不能放在那里。
    private var room: CGRect { safeAreaRect.intersection(bounds) }

    // MARK: 呈现

    private var isActive: Bool { framing.active == index }
    func render() {
        let stage = framing.stage
        var counting: (Int, Int)?
        if case .counting(let left, let total) = stage { counting = (left, total) }
        let isPicking = stage == .choosing

        bar.update()
        bar.isHidden = !isActive || !isPicking || framing.isDragging
        showStrip(isActive ? stripContent(stage) : nil)
        pill.isHidden = !isActive || counting == nil
        if let (left, total) = counting { pill.show(left, of: total) }

        let place = framing.chosen(on: index)
        size.isHidden = place == nil || counting != nil
        if place != nil, let text = framing.size {
            switch framing.mode {
            case .region: size.words = .init(main: text)
            case .window: size.words = .init(main: framing.window?.app ?? "", detail: text)
            case .display: size.words = .init(main: screen.name, detail: text, isMenu: framing.screens.count > 1)
            }
        }
        // 窗口目标只录那一扇，别的不会录进去。
        caution.isHidden = size.isHidden || framing.mode == .window || framing.isDragging || framing.plan.trails
        hint.isHidden = !isActive || !isPicking || framing.place != nil || framing.mode == .display
        hint.words = .init(main: framing.mode == .window ? tr("点按窗口") : tr("拖动框选"))
        setAccessibilityValue(framing.size ?? tr("尚未选定"))
        window?.invalidateCursorRects(for: self)
        needsLayout = true
    }
    private func stripContent(_ stage: Framing.Stage) -> StatusStrip.Content? {
        let framing = framing
        return switch stage {
        case .noting(let text): .init(.warning, text, buttons: [.init(tr("返回"), isPrimary: false) { framing.send(.cancel) }, .init(tr("预览")) { framing.proceed() }])
        case .lost: .init(.failure, tr("窗口已关闭"), buttons: [.init(tr("重新选")) { framing.proceed() }, .init(tr("取消"), symbol: "xmark") { framing.send(.cancel) }])
        case .choosing, .counting: nil
        }
    }
    private func showStrip(_ content: StatusStrip.Content?) {
        guard let content else { strip?.removeFromSuperview(); strip = nil; return }
        if let strip, strip.content.text == content.text { return }
        strip?.removeFromSuperview()
        let new = StatusStrip(content)
        addSubview(new)
        strip = new
        if window?.isVisible == true { new.speak() }
    }

    override func layout() {
        super.layout()
        let place = framing.chosen(on: index).map(points), scale = window?.backingScaleFactor ?? 2
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for part in [dim, chosen, pointed] { part.frame = bounds; part.contentsScale = scale }
        let shade = CGMutablePath()
        let outline = framing.outline(on: index).map(points)
        if framing.mode != .display {
            shade.addRect(bounds)
            // 两扇窗口可能重叠，奇偶相抵会把重叠处重新压暗，所以指着别的时只挖选定的那个。
            if let hole = place ?? outline { let radius = framing.mode == .window ? min(11, hole.width / 2, hole.height / 2) : 0; shade.addRoundedRect(in: hole, cornerWidth: radius, cornerHeight: radius) }
        }
        dim.path = shade
        dim.backgroundColor = framing.mode == .display ? nil : NSColor.captureDim.withAlphaComponent(0.01).cgColor
        CATransaction.commit()
        let style: FrameArt.Style = switch framing.mode { case .region: .region; case .window: .window; case .display: .display }
        chosen.show(place == nil ? nil : style, place ?? .zero, scale: scale)
        pointed.show(outline == nil ? nil : .window, outline ?? .zero, scale: scale)

        bar.fit(room.width - 2 * FramingGeometry.margin)
        let front: NSView = strip ?? bar
        let barSize = strip.map(\.intrinsicContentSize) ?? bar.fittingSize, badges = [size, caution].filter { !$0.isHidden }.map(\.fittingSize)
        let row = CGSize(width: badges.map(\.width).reduce(0, +) + CGFloat(max(0, badges.count - 1)) * 8, height: 26)
        let trails = framing.plan.trails && strip == nil
        let spots = if let place, framing.mode != .display { FramingGeometry.layout(bar: barSize, badges: row, beside: place, trails: trails, in: room) } else { FramingGeometry.layout(bar: barSize, badges: row, in: room) }
        front.frame = spots.bar
        var x = spots.badges.minX
        for badge in [size, caution] where !badge.isHidden { badge.frame = CGRect(origin: CGPoint(x: x, y: spots.badges.minY), size: badge.fittingSize); x += badge.frame.width + 8 }
        let words = hint.fittingSize
        hint.frame = CGRect(x: (bounds.midX - words.width / 2).rounded(), y: room.minY + 50, width: words.width, height: words.height)
        if !pill.isHidden { pill.frame = FramingGeometry.pill(pill.fittingSize, on: place ?? bounds, in: room) }
    }
    private func chooseScreen(from badge: LiveBadge) {
        let framing = framing
        PrepBar.menu(framing.screens.enumerated().map { index, screen in
            LiveMenuItem("\(screen.name) \(Framing.text(screen.limit.size))", isOn: index == framing.active) { framing.choose(screen: index) }
        }).popUp(positioning: nil, at: CGPoint(x: 0, y: badge.bounds.height + 6), in: badge)
    }

    // MARK: 鼠标

    private func pixel(_ event: NSEvent) -> CGPoint { let at = convert(event.locationInWindow, from: nil); return CGPoint(x: at.x * scale, y: at.y * scale) }
    override func mouseMoved(with event: NSEvent) { point(event); setCursor() }
    override func mouseEntered(with event: NSEvent) { point(event) }
    /// 指着条或牌子时，后面的窗口不算被指到。
    private func point(_ event: NSEvent) { if hitTest(convert(event.locationInWindow, from: nil)) === self { framing.moved(pixel(event), on: index) } else { framing.left() } }
    override func mouseExited(with event: NSEvent) { framing.left() }
    override func mouseDown(with event: NSEvent) { focus(nil); framing.pressed(pixel(event), on: index); setCursor() }
    override func mouseDragged(with event: NSEvent) { framing.dragged(pixel(event)) }
    override func mouseUp(with event: NSEvent) { framing.released(); point(event); setCursor() }
    override func cursorUpdate(with event: NSEvent) { setCursor() }
    private func setCursor() {
        // 指针在条上时由条自己管。
        if let window, let hit = hitTest(convert(window.mouseLocationOutsideOfEventStream, from: nil)), hit !== self { return NSCursor.arrow.set() }
        switch framing.cursor(on: index) {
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

    // MARK: 按键。条上的按钮有焦点时，它不处理的键沿响应链到这里，所以回车、Esc、方向键始终有效。

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags, step = modifiers.contains(.shift) ? 10 : 1, resizes = modifiers.contains(.option)
        if modifiers.contains(.command) || modifiers.contains(.control) { return super.keyDown(with: event) }
        switch event.keyCode {
        case 53: framing.send(.cancel)
        case 36, 76: if !event.isARepeat { accept() }
        case 49: if !event.isARepeat { if let button = window?.firstResponder as? NSButton, button.isDescendant(of: self) { button.performClick(nil) } else { framing.pick() } }
        case 48: turn(backward: modifiers.contains(.shift))
        case 123: framing.nudge(-step, 0, resizes: resizes)
        case 124: framing.nudge(step, 0, resizes: resizes)
        case 125: framing.nudge(0, step, resizes: resizes)
        case 126: framing.nudge(0, -step, resizes: resizes)
        default: super.keyDown(with: event)
        }
    }
    private func accept() {
        switch framing.stage {
        case .choosing: framing.send(.start)
        case .noting, .lost: framing.proceed()
        case .counting: break
        }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, event.charactersIgnoringModifiers == "." { framing.send(.cancel); return true }
        return super.performKeyEquivalent(with: event)
    }
    /// 系统默认只让 Tab 停在文本框上，按钮要用户另开「键盘导航」，所以自己轮转。
    private func turn(backward: Bool) {
        let stops: [NSView?] = [nil] + ([bar, strip, pill] as [NSView?]).compactMap(\.self).filter { !$0.isHidden }.flatMap(\.keyStops)
        let at = stops.firstIndex { $0 === window?.firstResponder } ?? 0
        focus(stops[(at + (backward ? -1 : 1) + stops.count) % stops.count] as? NSControl)
    }
    private func focus(_ control: NSControl?) {
        window?.makeFirstResponder(control ?? self)
        ring.move(to: control)
    }
}

/// 盖住一整块屏的不激活面板：能收键盘，但原应用始终是前台，收起后焦点自然回去。
final class FramingPanel: NSPanel {
    let view: FramingView
    init(_ framing: Framing, screen index: Int) {
        view = FramingView(framing, screen: index)
        super.init(contentRect: framing.screens[index].frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = tr("选择录制范围")
        contentView = view
        initialFirstResponder = view
        // 与菜单同级：高于菜单栏与程序坞，条上弹出的菜单仍能排在它上面。
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        allowsToolTipsWhenApplicationIsInactive = true
        sharingType = .none
    }
    override var canBecomeKey: Bool { true }
    /// 系统默认会把窗口推到菜单栏下面。
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    /// 条重建时有焦点的按钮可能被撤走，焦点落到窗口上，按键就没人理了。
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, firstResponder === self { makeFirstResponder(view) }
        super.sendEvent(event)
    }
}
