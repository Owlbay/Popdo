import AppKit
import Contracts
import Look
import Words

/// 画布视图：视图坐标就是图像像素，缩放与滚动全交给外层滚动视图。只把鼠标、按键翻译成对 `Canvas` 的操作。
final class CanvasView: NSView, NSTextViewDelegate {
    private enum Gesture {
        case none
        /// 按着但已取消（Esc），松开之前什么也不做。
        case ignored
        case stroke(Mark.ID, [CGPoint])
        /// 由起点、终点决定的对象。`hit` 是按下处已有的对象：没拖动就松开，改为选中它。
        case shape(Mark.ID, from: CGPoint, hit: Mark.ID?, isDragged: Bool)
        case number(Mark.ID)
        case move(Mark, from: CGPoint, isDragged: Bool)
        case resize(Mark, Handle, from: CGPoint)
        case newCrop(from: CGPoint), moveCrop(CGRect, from: CGPoint), resizeCrop(CGRect, Handle)
    }
    let canvas: Canvas
    /// Esc 没有别的可退时，请求关闭窗口。
    var onEscape: () -> Void = {}
    /// 单字母键选得到的工具。
    var tools = Tool.allCases
    private var gesture = Gesture.none
    private var typing: (view: NSTextView, layout: TextLayout, undo: UndoManager)?
    /// 指针停在哪里，只用来放编号的预影；离开画布或按下后为空。
    private var pointer: CGPoint? { didSet { updateGhost() } }
    /// 下一个编号的预影。只画在屏幕上，不进文档。
    private(set) var ghost: Mark?

    init(_ canvas: Canvas) {
        self.canvas = canvas
        super.init(frame: CGRect(origin: .zero, size: canvas.area.size))
        clipsToBounds = true   // macOS 14 起默认不裁剪，对象会画到图像外面
        relayout()
        canvas.redraw = { [weak self] rect in if let self { setNeedsDisplay(rect.insetBy(dx: -margin, dy: -margin)) } }
        canvas.relayout = { [weak self] in self?.relayout() }
        canvas.endTyping = { [weak self] in self?.endTyping() }
        canvas.restyleTyping = { [weak self] in self?.restyleTyping() }
        canvas.updateGhost = { [weak self] in self?.updateGhost() }
        canvas.takeFocus = { [weak self] in if let self { window?.makeFirstResponder(self) } }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(tr("画布"))
        setAccessibilityHelp(tr("Tab 进入工具栏和样式条，空格或回车执行，Esc 回到画布。"))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }   // 新系统的标题栏区域比顶栏高一截，压着画布最上面，不能把画线当成拖窗口
    override func accessibilityValue() -> Any? {
        let tool = canvas.tool.title, count = canvas.document.marks.count
        return canvas.selected.map { tr("当前工具：\(tool)，\(count) 个标注，已选中\($0.title)") } ?? tr("当前工具：\(tool)，\(count) 个标注")
    }

    // MARK: 尺寸
    /// 一个屏幕点等于多少图像像素。把手、虚线据此在任何缩放下看起来一样大。
    private var point: CGFloat { 1 / max(enclosingScrollView?.magnification ?? 1, 0.001) }
    /// 选中框与把手伸出对象的部分。
    private var margin: CGFloat { 10 * point }
    var onLayout: () -> Void = {}
    /// 裁剪后只露出裁剪范围，坐标仍是原图像素，对象不必换算。
    private func relayout() {
        let area = canvas.area
        setFrameSize(area.size)
        setBoundsOrigin(area.origin)
        needsDisplay = true
        onLayout()
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsDisplay = true }

    // MARK: 画
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let scale = (window?.backingScaleFactor ?? 2) / point
        // 底图已释放（窗口正在关闭）时什么也不画。
        guard let image = try? canvas.backdrop.level(for: scale) else { return }
        // 一比一时也不平滑：水印里的表情等位图字会被多抹一遍，与导出的不一样。
        let painter = Painter(size: canvas.backdrop.size, image: image, interpolation: scale >= 1 ? .none : .medium, pixelated: canvas.pixelated)
        painter.draw(canvas.shown, omitting: canvas.typing?.id, in: context)
        if let ghost {
            context.saveGState()
            context.setAlpha(0.55)
            context.beginTransparencyLayer(in: ghost.bounds, auxiliaryInfo: nil)   // 圆和数字合在一起变淡，不互相透出来
            painter.draw(ghost, in: context)
            context.endTransparencyLayer()
            context.restoreGState()
        }
        drawControls(in: context)
    }
    private func drawControls(in context: CGContext) {
        let point = point
        if let rect = canvas.cropping { drawCrop(rect, in: context) }
        if let mark = canvas.selected, canvas.typing == nil {
            let handles = handles(of: mark)
            if case .number = mark.shape {
                for (gap, color) in [(1, NSColor.white), (3, NSColor.controlAccentColor)] as [(CGFloat, NSColor)] {
                    context.setStrokeColor(color.cgColor); context.setLineWidth(2 * point)
                    context.strokeEllipse(in: mark.frame.insetBy(dx: -gap * point, dy: -gap * point))
                }
            // 有把手就看得出选中了谁；没有把手的才描一圈，离开笔迹一点，不盖住它。
            } else if handles.isEmpty { outline(mark.bounds.insetBy(dx: -2 * point, dy: -2 * point), in: context) }
            handles.forEach { handle(position(of: $0, on: mark), in: context) }
        }
        if let typing {
            context.setLineDash(phase: 0, lengths: [5 * point, 4 * point])
            outline(typing.view.frame.insetBy(dx: -8 * point, dy: -4 * point), in: context)
        }
    }
    /// 与截图选区的框、角标同一画法：全在范围外侧，不盖要留下的像素；贴着图像边的那一侧收进来，不然看不见。
    private func drawCrop(_ rect: CGRect, in context: CGContext) {
        let point = point
        func around(_ width: CGFloat) -> CGRect { rect.insetBy(dx: -width * point, dy: -width * point).intersection(bounds) }
        func ring(_ outer: CGRect, _ width: CGFloat, _ color: NSColor) {
            context.setStrokeColor(color.cgColor)
            context.stroke(outer.insetBy(dx: width * point / 2, dy: width * point / 2), width: width * point)
        }
        context.setFillColor(NSColor.captureDim.cgColor)
        context.addRect(bounds); context.addRect(rect)
        context.fillPath(using: .evenOdd)
        context.setFillColor(CGColor(srgbRed: 110 / 255, green: 114 / 255, blue: 120 / 255, alpha: 0.5))
        for part in [1, 2] as [CGFloat] {
            context.fill(CGRect(x: rect.minX + rect.width * part / 3, y: rect.minY, width: point, height: rect.height))
            context.fill(CGRect(x: rect.minX, y: rect.minY + rect.height * part / 3, width: rect.width, height: point))
        }
        ring(around(2.5), 1, .brandOutline)
        ring(around(1.5), 1.5, .brandYellow)
        // 描边居中，路径比外缘缩进半个线宽；范围很小时两臂各让一半。
        let outer = around(4), arm = min(26 * point, outer.width / 2, outer.height / 2), middle = outer.insetBy(dx: 2 * point, dy: 2 * point)
        context.setStrokeColor(NSColor.brandYellow.cgColor)
        context.setLineWidth(4 * point)
        for handle in Handle.corners {
            let end = handle.position(in: outer), corner = handle.position(in: middle), right = end.x == outer.minX ? arm : -arm, down = end.y == outer.minY ? arm : -arm
            context.move(to: CGPoint(x: corner.x, y: end.y + down))
            context.addArc(tangent1End: corner, tangent2End: CGPoint(x: end.x + right, y: corner.y), radius: max(0, min(4 * point, arm - 2 * point)))
            context.addLine(to: CGPoint(x: end.x + right, y: corner.y))
            context.strokePath()
        }
    }
    /// 白底加强调色两层线，任何画面上都看得清。
    private func outline(_ rect: CGRect, in context: CGContext) {
        let rect = rect.intersection(bounds.insetBy(dx: point, dy: point))   // 贴着图像边时往里收，不然看不见
        for (width, color) in [(3, NSColor.white.withAlphaComponent(0.8)), (1.5, NSColor.controlAccentColor)] as [(CGFloat, NSColor)] {
            context.setStrokeColor(color.cgColor)
            context.stroke(rect, width: width * point)
        }
    }
    private func handle(_ position: CGPoint, in context: CGContext) {
        let dot = CGRect(x: position.x - 5 * point, y: position.y - 5 * point, width: 10 * point, height: 10 * point)
        context.setFillColor(NSColor.controlAccentColor.cgColor); context.fillEllipse(in: dot)
        context.setFillColor(NSColor.white.cgColor); context.fillEllipse(in: dot.insetBy(dx: 2 * point, dy: 2 * point))
    }
    /// 露在外面、按得到的把手。
    private func handles(of mark: Mark) -> [Handle] { canvas.tool == .select ? mark.handles : mark.quickHandles }
    /// 把手画在哪里就在哪里按：伸到图像外面的收进来。
    private func position(of handle: Handle, on mark: Mark) -> CGPoint { mark.position(of: handle).clamped(to: bounds.insetBy(dx: 5 * point, dy: 5 * point)) }

    // MARK: 编号预影
    private func updateGhost() {
        var next: Mark?
        if let pointer, canvas.tool == .number {
            // 摆在指针左上，边缘挨着它，不挡住要点的地方。
            let away = canvas.styles[.number].size * canvas.unit / 2 * 0.7 + 3 * point, center = CGPoint(x: pointer.x - away, y: pointer.y - away)
            next = canvas.make([center, center])
            if let ghost { next?.id = ghost.id }
        }
        guard next != ghost else { return }
        [ghost, next].compactMap(\.self).forEach { setNeedsDisplay($0.bounds.insetBy(dx: -point, dy: -point)) }
        ghost = next
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let window { NotificationCenter.default.addObserver(self, selector: #selector(windowDidResignKey), name: NSWindow.didResignKeyNotification, object: window) }
    }
    /// 切到别的窗口后收不到指针移动，预影不留在原处。
    @objc private func windowDidResignKey() { pointer = nil }

    // MARK: 鼠标
    private func location(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    private var tolerance: CGFloat { 5 * point }
    private func nearest(_ handles: [Handle], to location: CGPoint, position: (Handle) -> CGPoint) -> Handle? {
        handles.map { ($0, (position($0) - location).length) }.filter { $0.1 <= 9 * point }.min { $0.1 < $1.1 }?.0
    }
    /// 裁剪框的四角优先，其余整条边都能拖，感应范围与截图选区一样是 6 点。
    private func cropHandle(at location: CGPoint, on rect: CGRect) -> Handle? {
        nearest(Handle.corners, to: location, position: { $0.position(in: rect) }) ?? rect.edge(at: location, reach: 6 * point)
    }
    /// 文字工具点在文字上就是接着改它。
    private func isText(_ mark: Mark, at location: CGPoint) -> Bool {
        if canvas.tool == .text, case .text = mark.shape { mark.contains(location, tolerance: tolerance) } else { false }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pointer = nil
        // 点在输入框外面只是结束这段文字，不顺手再建一个。
        if typing != nil { endTyping(); gesture = .ignored; return }
        let at = location(event), inside = at.clamped(to: canvas.area)
        if let rect = canvas.cropping {
            if let handle = cropHandle(at: at, on: rect) { gesture = .resizeCrop(rect, handle) }
            else if rect != canvas.full, rect.contains(at) { gesture = .moveCrop(rect, from: at) }
            else { gesture = .newCrop(from: inside) }
            return
        }
        if let mark = canvas.selected {
            if let handle = nearest(handles(of: mark), to: at, position: { position(of: $0, on: mark) }) { gesture = .resize(mark, handle, from: at); return }
            // 别的工具下选中的是刚画完的那个，没按在把手上就是接着画新的。
            if canvas.tool != .select { canvas.select(nil as Mark.ID?) }
        }
        let hit = canvas.mark(at: at, tolerance: tolerance)
        switch canvas.tool {
        case .select:
            if event.clickCount == 2, let hit, case .text = hit.shape { return startTyping(hit) }
            canvas.select(hit?.id)
            gesture = hit.map { .move($0, from: at, isDragged: false) } ?? .ignored
        case .erase, .removeWatermark: gesture = .ignored
        case .text:
            if let hit, case .text = hit.shape { startTyping(hit) } else { startTyping(canvas.newText(at: inside)) }
        case .number:
            guard let mark = canvas.make([inside, inside]) else { return }
            gesture = .number(mark.id)
            canvas.preview(mark)
        case .pen, .highlight: startStroke(at)
        case .mosaic where canvas.styles[.mosaic].isBrush: startStroke(at)
        default: gesture = .shape(UUID(), from: inside, hit: hit?.id, isDragged: false)
        }
    }
    private func startStroke(_ at: CGPoint) {
        guard let mark = canvas.make([at, at]) else { return }
        gesture = .stroke(mark.id, [at, at])
        canvas.preview(mark)
    }
    override func mouseDragged(with event: NSEvent) {
        autoscroll(with: event)
        let at = location(event), inside = at.clamped(to: canvas.area)
        func isFar(_ start: CGPoint) -> Bool { (at - start).length > 3 * point }
        switch gesture {
        case .none, .ignored: break
        case .stroke(let id, var points):
            points.append(at)
            gesture = .stroke(id, points)
            guard var mark = canvas.make(points) else { return }
            mark.id = id
            // 曲线只有最后几点附近变了，长笔画因此不会越画越慢。
            canvas.preview(mark, dirty: points.suffix(4).box.insetBy(dx: -mark.size / 2 - 1, dy: -mark.size / 2 - 1))
        case .shape(let id, let start, let hit, let isDragged):
            guard isDragged || isFar(start) else { return }
            gesture = .shape(id, from: start, hit: hit, isDragged: true)
            // 又拖回起点就是作罢，松手不留下看不见的空对象。
            guard isFar(start), var mark = canvas.make([start, inside]) else { return canvas.preview(nil) }
            mark.id = id
            canvas.preview(mark)
        case .number(let id):
            guard var mark = canvas.make([inside, inside]) else { return }
            mark.id = id
            canvas.preview(mark)
        case .move(let mark, let start, let isDragged):
            guard isDragged || isFar(start) else { return }
            gesture = .move(mark, from: start, isDragged: true)
            canvas.preview(mark.moved(by: at - start, keepingWithin: canvas.area, margin: canvas.reach))
        case .resize(let mark, let handle, let start):
            // 按在字上手抖一点仍算点它，松手就去改字。
            if canvas.draft == nil, isText(mark, at: start), !isFar(start) { return }
            canvas.preview(mark.dragging(handle, to: inside, smallest: canvas.reach))
        case .newCrop(let start): if isFar(start) { canvas.previewCrop(CGRect(from: start, to: inside)) }
        case .moveCrop(let rect, let start): canvas.previewCrop(Self.shifted(rect, by: at - start, within: canvas.full))
        case .resizeCrop(let rect, let handle): canvas.previewCrop(rect.dragging(handle, to: inside))
        }
    }
    override func mouseUp(with event: NSEvent) {
        let ended = gesture
        gesture = .none
        switch ended {
        case .shape(_, _, let hit, isDragged: false): if let hit { canvas.select(hit) }
        // 很短的字整个落在把手的范围里：没拖动就松开，与点在字上一样。
        case .resize(let mark, _, let start) where canvas.draft == nil && isText(mark, at: start): startTyping(mark)
        case .stroke, .shape, .number, .move, .resize: canvas.commitDraft()
        default: break
        }
        updateCursor(at: location(event))
    }
    private static func shifted(_ rect: CGRect, by offset: CGVector, within area: CGRect) -> CGRect {
        rect.offsetBy(dx: min(max(offset.dx, area.minX - rect.minX), area.maxX - rect.maxX), dy: min(max(offset.dy, area.minY - rect.minY), area.maxY - rect.maxY))
    }
    var isDragging: Bool { if case .none = gesture { false } else { true } }

    // MARK: 指针形状
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) {
        let at = location(event)
        updateCursor(at: at)
        pointer = !isDragging && visibleRect.contains(at) ? at : nil
    }
    override func mouseExited(with event: NSEvent) { pointer = nil }
    override func cursorUpdate(with event: NSEvent) { updateCursor(at: location(event)) }
    private func updateCursor(at location: CGPoint) {
        guard !isDragging, visibleRect.contains(location), typing?.view.frame.contains(location) != true else { return }
        cursor(at: location).set()
    }
    private func cursor(at location: CGPoint) -> NSCursor {
        if let rect = canvas.cropping {
            if let handle = cropHandle(at: location, on: rect) { return Self.cursor(for: handle) }
            return rect != canvas.full && rect.contains(location) ? .openHand : .crosshair
        }
        if let mark = canvas.selected, let handle = nearest(handles(of: mark), to: location, position: { position(of: $0, on: mark) }) { return Self.cursor(for: handle) }
        switch canvas.tool {
        case .select: return canvas.mark(at: location, tolerance: tolerance) == nil ? .arrow : .openHand
        case .text: return .iBeam
        case .watermark, .erase, .removeWatermark: return .arrow   // 在图上拖不出东西
        default: return .crosshair
        }
    }
    private static func cursor(for handle: Handle) -> NSCursor {
        let position: NSCursor.FrameResizePosition = switch handle {
        case .topLeft: .topLeft; case .top: .top; case .topRight: .topRight; case .left: .left; case .right: .right
        case .bottomLeft: .bottomLeft; case .bottom: .bottom; case .bottomRight: .bottomRight
        case .start, .end: .top
        }
        return handle == .start || handle == .end ? .crosshair : .frameResize(position: position, directions: .all)
    }

    // MARK: 按键
    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift]), isPlain = modifiers.isSubset(of: .shift)
        if isDragging, event.keyCode != 53 { return }
        switch event.keyCode {
        case 53 where modifiers.isEmpty: escape(isRepeat: event.isARepeat)
        case 36, 76:
            if canvas.cropping != nil { canvas.applyCrop() }
            else if let mark = canvas.selected, case .text = mark.shape { startTyping(mark) }
            else { super.keyDown(with: event) }
        case 51, 117: if canvas.selection == nil { super.keyDown(with: event) } else { canvas.deleteSelection() }
        case 123...126:
            let step: CGFloat = modifiers.contains(.shift) ? 10 : 1
            let offset = switch event.keyCode { case 123: CGVector(dx: -step, dy: 0); case 124: CGVector(dx: step, dy: 0); case 125: CGVector(dx: 0, dy: step); default: CGVector(dx: 0, dy: -step) }
            if let rect = canvas.cropping {
                // 与截图选区相同：方向键移动，加 ⌥ 移动右、下边。
                canvas.previewCrop(modifiers.contains(.option)
                    ? CGRect(origin: rect.origin, size: CGSize(width: max(1, rect.width + offset.dx), height: max(1, rect.height + offset.dy)))
                    : Self.shifted(rect, by: offset, within: canvas.full))
            } else if canvas.selection != nil, isPlain { canvas.nudge(offset) } else { super.keyDown(with: event) }
        default:
            if isPlain, let key = event.charactersIgnoringModifiers?.uppercased(), let tool = tools.first(where: { $0.key.name == key }) { canvas.select(tool) }
            else { super.keyDown(with: event) }
        }
        window?.invalidateCursorRects(for: self)
    }
    /// 一次只退一层：正在画的一笔、文字输入、裁剪、选中，最后才是关闭。按住不放产生的连发不算关闭。
    func escape(isRepeat: Bool) {
        if isDragging {
            if case .ignored = gesture { return }
            let cancelled = gesture
            gesture = .ignored
            switch cancelled {
            case .moveCrop(let rect, _), .resizeCrop(let rect, _): canvas.previewCrop(rect)
            case .newCrop: canvas.previewCrop(canvas.document.crop ?? canvas.full)
            default: canvas.preview(nil)
            }
        } else if let typing {
            // 输入法有候选字时自己会用掉 Esc；到了这里说明它没用。只撤掉没上屏的拼音，不当成结束输入。
            if typing.view.hasMarkedText() {
                typing.view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                typing.view.inputContext?.discardMarkedText()
                typedTextChanged()
            } else { endTyping() }
        } else if canvas.cropping != nil { canvas.cancelCrop() }
        else if canvas.selection != nil { canvas.select(nil as Mark.ID?) }
        else if !isRepeat { onEscape() }
    }

    // MARK: 文字输入
    private func startTyping(_ mark: Mark) {
        guard case .text(let block) = mark.shape else { return }
        gesture = .none
        let layout = TextLayout(block, size: mark.size, ink: mark.ink), view = TypingView(frame: CGRect(origin: block.origin, size: .zero), textContainer: layout.container)
        view.isRichText = false; view.importsGraphics = false; view.allowsUndo = true; view.drawsBackground = false
        view.isVerticallyResizable = false; view.isHorizontallyResizable = false; view.textContainerInset = .zero
        // 截图里常是代码、账号与命令，不替用户改引号、横线和拼写。
        view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticDashSubstitutionEnabled = false; view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false; view.isContinuousSpellCheckingEnabled = false
        view.inlinePredictionType = .no; view.writingToolsBehavior = .none
        view.insertionPointColor = .controlAccentColor
        view.delegate = self
        view.setAccessibilityLabel(tr("标注文字"))
        typing = (view, layout, UndoManager())
        canvas.startTyping(mark)
        restyleTyping()
        view.setSelectedRange(NSRange(location: layout.storage.length, length: 0))
        addSubview(view)
        window?.makeFirstResponder(view)
    }
    private func restyleTyping() {
        guard let typing, let mark = canvas.typing else { return }
        let attributes = TextLayout.attributes(size: mark.size, ink: mark.ink)
        // 组字途中改样式会打断输入法，等上屏后由 `typedTextChanged` 统一。
        if !typing.view.hasMarkedText() { typing.layout.storage.setAttributes(attributes, range: NSRange(location: 0, length: typing.layout.storage.length)) }
        typing.view.typingAttributes = attributes
        fitTyping()
    }
    /// 输入框只占文字实际的大小，点旁边即可结束输入。
    private func fitTyping() {
        guard let typing, let mark = canvas.typing, case .text(let block) = mark.shape else { return }
        let used = typing.layout.used, old = typing.view.frame
        typing.view.frame = CGRect(x: block.origin.x, y: block.origin.y, width: max(used.width, mark.size / 2) + 2 * point, height: max(used.height, mark.size))
        setNeedsDisplay(old.union(typing.view.frame).insetBy(dx: -margin, dy: -margin))
    }
    func textDidChange(_ notification: Notification) { typedTextChanged() }
    private func typedTextChanged() {
        guard let typing else { return }
        // 组字中的拼音不算内容，上屏后系统会再通知一次。
        if typing.view.hasMarkedText() { return fitTyping() }
        canvas.type(typing.view.string)
        // 刚上屏的、撤销回来的字可能还带着旧样式。
        restyleTyping()
    }
    func undoManager(for view: NSTextView) -> UndoManager? { typing?.undo }
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        escape(isRepeat: false)
        return true
    }
    /// 结束输入，已输入的字都留下。组到一半的按原样上屏，不丢。
    private func endTyping() {
        guard let typing else { return }
        if typing.view.hasMarkedText() { typing.view.unmarkText() }
        canvas.type(typing.view.string)
        self.typing = nil
        let hadFocus = window?.firstResponder === typing.view
        typing.view.delegate = nil
        typing.view.removeFromSuperview()
        if hadFocus { window?.makeFirstResponder(self) }
        setNeedsDisplay(typing.view.frame.insetBy(dx: -margin, dy: -margin))
        canvas.finishTyping()
    }
    /// 正在输入文字时，撤销先作用于刚打的字；没有可撤的就结束输入。返回是否已处理。
    func undoTyping(redo: Bool) -> Bool {
        guard let typing else { return false }
        if redo { if typing.undo.canRedo { typing.undo.redo() } } else if typing.undo.canUndo { typing.undo.undo() } else { endTyping() }
        return true
    }
    var typingView: NSTextView? { typing?.view }
}

/// 标注文字的输入框。没有选中文字时 ⌘C 仍是复制整张图，不会因为正在打字就按了没反应。
private final class TypingView: NSTextView {
    override func copy(_ sender: Any?) {
        if selectedRange().length > 0 { super.copy(sender) } else { NSApp.sendAction(#selector(copy(_:)), to: window, from: sender) }
    }
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(copy(_:)) || super.validateUserInterfaceItem(item)
    }
}

/// 滚动与缩放。双指开合、滚轮由系统处理；小图居中。
final class CanvasScrollView: NSScrollView {
    /// 随窗口自动缩到放得下，直到用户自己缩放。
    private(set) var isFitting = true
    var onZoom: (CGFloat) -> Void = { _ in }
    private let content: CanvasView
    /// 图像每点的像素数。放大率 1/scale 即实际大小。
    private let scale: CGFloat
    /// 图像四周的留白：上面放得下样式条，下面放得下缩放条与提示。换工具时不变，图像不会跳。
    static let margins = NSEdgeInsets(top: 70, left: 20, bottom: 60, right: 20)
    fileprivate let margins: NSEdgeInsets
    /// 固定的放大率。盖在贴图上时用：图像从左上角起与贴图重合，不留白、不滚动、不缩放。
    private let fixed: CGFloat?
    var canvasView: CanvasView { content }

    init(_ content: CanvasView, fixed: CGFloat? = nil) {
        self.content = content; self.fixed = fixed
        scale = content.canvas.backdrop.base.scale
        margins = fixed == nil ? Self.margins : NSEdgeInsets()
        super.init(frame: .zero)
        contentView = fixed == nil ? CenteringClipView() : NSClipView()
        drawsBackground = false   // 底色与图像的阴影在它后面，不跟着缩放
        hasVerticalScroller = fixed == nil; hasHorizontalScroller = fixed == nil; autohidesScrollers = true
        automaticallyAdjustsContentInsets = false
        contentInsets = margins
        scrollerInsets = NSEdgeInsets(top: -margins.top, left: -margins.left, bottom: -margins.bottom, right: -margins.right)   // 滚动条仍贴着窗口边
        allowsMagnification = fixed == nil
        maxMagnification = max(16 / scale, fixed ?? 0)
        minMagnification = min(0.02 / scale, fixed ?? .infinity)
        documentView = content
        content.onLayout = { [weak self] in self?.contentDidResize() }
        for name in [NSScrollView.willStartLiveMagnifyNotification, NSScrollView.didEndLiveMagnifyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(magnified), name: name, object: self)
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    @objc private func magnified() { isFitting = false; report() }
    private func report() { onZoom(magnification * scale); content.needsDisplay = true }
    override func scrollWheel(with event: NSEvent) { if fixed == nil { super.scrollWheel(with: event) } }
    override func magnify(with event: NSEvent) { if fixed == nil { super.magnify(with: event) } }
    override func smartMagnify(with event: NSEvent) { if fixed == nil { super.smartMagnify(with: event) } }

    /// 四周留白（contentInsets）那一圈系统不当成内容，放大后露在那里的图像会点不到，这里补上。
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit == nil || hit is NSScroller || hit?.isDescendant(of: content) == true { return hit }
        return content.hitTest(contentView.convert(point, from: superview)) ?? hit
    }
    /// 长图只管放下宽度：连高一起放下就细得看不清了。
    var fitsWidth = false { didSet { if isFitting, fitsWidth != oldValue { refit() } } }
    /// 刚好放下整张图，最多到实际大小。
    private var fitted: CGFloat {
        if let fixed { return fixed }
        let room = CGSize(width: frame.width - margins.left - margins.right, height: frame.height - margins.top - margins.bottom), size = content.frame.size
        return max(minMagnification, min(1 / scale, room.width / size.width, fitsWidth ? .infinity : room.height / size.height))
    }
    /// 样式条与缩放条之间看得见的行，从画出来的那一块的顶端数起。
    var visibleRows: Range<CGFloat> {
        let point = 1 / max(magnification, 0.001), seen = contentView.bounds, end = content.frame.height
        let top = max(0, min(seen.minY + margins.top * point, end))
        return top..<max(top, min(seen.maxY - margins.bottom * point, end))
    }
    /// 让这一行到可见范围的顶端。
    func scroll(toRow row: CGFloat) {
        var bounds = contentView.bounds
        bounds.origin.y = row - margins.top / max(magnification, 0.001)
        contentView.scroll(to: contentView.constrainBoundsRect(bounds).origin)
        reflectScrolledClipView(contentView)
    }
    override func layout() { super.layout(); if isFitting { refit() } }
    private func contentDidResize() {
        if isFitting { refit() } else { contentView.scroll(to: contentView.constrainBoundsRect(contentView.bounds).origin); reflectScrolledClipView(contentView) }
    }
    /// 系统缩放时守着正中，长图因此会跳到半截；守着顶上那一行。
    private func refit() {
        let row = visibleRows.lowerBound, old = magnification
        apply(fitted)
        if fitsWidth, magnification != old { scroll(toRow: row) }
    }
    private func apply(_ magnification: CGFloat) {
        if self.magnification != magnification { self.magnification = magnification }
        report()
    }
    func fit() { isFitting = true; refit() }
    /// - Parameter zoom: 1 即实际大小。
    func zoom(to zoom: CGFloat) { isFitting = false; apply(min(max(zoom / scale, minMagnification), maxMagnification)) }
    func zoomIn() { zoom(to: magnification * scale * 1.25) }
    func zoomOut() { zoom(to: magnification * scale / 1.25) }
}
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let content = documentView?.frame, let margins = (superview as? CanvasScrollView)?.margins, frame.width > 0 else { return rect }
        // 居中的是去掉留白之后的那一块，上下留白不一样宽。
        let point = rect.width / frame.width
        if rect.width - (margins.left + margins.right) * point >= content.width { rect.origin.x = content.midX - (rect.width + (margins.left - margins.right) * point) / 2 }
        if rect.height - (margins.top + margins.bottom) * point >= content.height { rect.origin.y = content.midY - (rect.height + (margins.top - margins.bottom) * point) / 2 }
        return rect
    }
}
