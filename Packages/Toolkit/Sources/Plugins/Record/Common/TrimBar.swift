import AppKit
import Look
import Words

/// 取段条：一排画面缩略图，黄色的两头框住要留的一段，中间一根播放头。三者都能拖，也都能用旁白和方向键调。
public final class TrimBar: NSControl {
    public enum Handle: CaseIterable, Sendable { case start, end, playhead }
    public let duration: Duration
    /// 选中的一段。改它不叫 `onChange`。
    public var range: Range<Duration> { didSet { if range != oldValue { refresh() } } }
    public var playhead: Duration = .zero { didSet { if playhead != oldValue { refresh() } } }
    /// 从左到右均匀铺开。
    public var frames: [CGImage] = [] { didSet { needsDisplay = true } }
    /// 用户拖了两头。
    public var onChange: (Range<Duration>) -> Void = { _ in }
    /// 用户拖了播放头，或点了条上某处。
    public var onSeek: (Duration) -> Void = { _ in }
    private let longest: Duration, shortest: Duration
    private var dragged: Handle?
    private var chosen = Handle.playhead { didSet { needsDisplay = true } }
    private lazy var parts = Handle.allCases.map { Part(self, $0) }

    /// - Parameters:
    ///   - longest: 至多选多长，拖过头时另一端跟着走。
    ///   - shortest: 至少选多长。
    public init(duration: Duration, longest: Duration = .seconds(30), shortest: Duration = .milliseconds(100)) {
        self.duration = max(duration, .milliseconds(1)); self.longest = longest; self.shortest = min(shortest, self.duration)
        range = .zero..<min(self.duration, longest)
        super.init(frame: .zero)
        setAccessibilityElement(false)
        refresh()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    public override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 56) }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override var mouseDownCanMoveWindow: Bool { false }

    // MARK: 位置

    private static let grip: CGFloat = 13
    /// 缩略图那一条；两头的把手与播放头伸在外面。
    private var strip: CGRect { CGRect(x: Self.grip, y: (bounds.height - 42) / 2, width: max(1, bounds.width - Self.grip * 2), height: 42) }
    private func x(_ time: Duration) -> CGFloat { strip.minX + strip.width * CGFloat(time / duration) }
    private func time(at x: CGFloat) -> Duration { duration * Double(max(0, min(1, (x - strip.minX) / strip.width))) }
    private func rect(_ handle: Handle) -> CGRect {
        switch handle {
        case .start: CGRect(x: x(range.lowerBound) - Self.grip, y: strip.minY - 3, width: Self.grip, height: 48)
        case .end: CGRect(x: x(range.upperBound), y: strip.minY - 3, width: Self.grip, height: 48)
        case .playhead: CGRect(x: x(playhead) - 1.5, y: strip.minY - 7, width: 3, height: 56)
        }
    }

    // MARK: 改

    /// 把一头放到某处：不越界、不短于最短、不长于最长。
    func move(_ handle: Handle, to time: Duration) {
        let time = max(.zero, min(time, duration))
        switch handle {
        case .playhead: playhead = time; onSeek(time); return
        case .start:
            let start = min(time, range.upperBound - shortest)
            range = max(.zero, start)..<min(range.upperBound, max(.zero, start) + longest)
        case .end:
            let end = max(time, range.lowerBound + shortest)
            range = max(range.lowerBound, end - longest)..<end
        }
        onChange(range)
    }
    fileprivate func nudge(_ handle: Handle, by step: Duration) { move(handle, to: value(handle) + step) }
    fileprivate func value(_ handle: Handle) -> Duration { switch handle { case .start: range.lowerBound; case .end: range.upperBound; case .playhead: playhead } }
    private func refresh() {
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        dragged = [Handle.start, .end].first { rect($0).insetBy(dx: -4, dy: -4).contains(point) } ?? .playhead
        chosen = dragged!
        if dragged == .playhead { move(.playhead, to: time(at: point.x)) }
    }
    public override func mouseDragged(with event: NSEvent) { if let dragged { move(dragged, to: time(at: convert(event.locationInWindow, from: nil).x)) } }
    public override func mouseUp(with event: NSEvent) { dragged = nil }
    /// 上下换把手，左右挪 0.1 秒，加 ⇧ 挪 1 秒。
    public override func keyDown(with event: NSEvent) {
        let step = Duration.milliseconds(event.modifierFlags.contains(.shift) ? 1000 : 100), all: [Handle] = [.start, .playhead, .end], at = all.firstIndex(of: chosen)!
        switch event.specialKey {
        case .leftArrow: nudge(chosen, by: .zero - step)
        case .rightArrow: nudge(chosen, by: step)
        case .upArrow: chosen = all[max(0, at - 1)]
        case .downArrow: chosen = all[min(2, at + 1)]
        default: super.keyDown(with: event)
        }
    }
    public override func resetCursorRects() { for handle in [Handle.start, .end] { addCursorRect(rect(handle), cursor: .resizeLeftRight) } }

    // MARK: 画

    public override func draw(_ dirtyRect: NSRect) {
        let strip = strip, chosenPart = CGRect(x: x(range.lowerBound), y: strip.minY, width: x(range.upperBound) - x(range.lowerBound), height: strip.height)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: strip, xRadius: 5, yRadius: 5).addClip()
        NSColor.controlStrong.setFill(); strip.fill()
        for (index, frame) in frames.enumerated() {
            let cell = CGRect(x: strip.minX + strip.width * CGFloat(index) / CGFloat(frames.count), y: strip.minY, width: strip.width / CGFloat(frames.count), height: strip.height)
            NSGraphicsContext.saveGraphicsState()
            cell.clip()
            // 铺满一格，多出的裁掉。
            let scale = max(cell.width / CGFloat(frame.width), cell.height / CGFloat(frame.height)), size = CGSize(width: CGFloat(frame.width) * scale, height: CGFloat(frame.height) * scale)
            NSImage(cgImage: frame, size: size).draw(in: CGRect(x: cell.midX - size.width / 2, y: cell.midY - size.height / 2, width: size.width, height: size.height))
            NSGraphicsContext.restoreGraphicsState()
        }
        NSColor.page.withAlphaComponent(0.72).setFill()
        for outside in [CGRect(x: strip.minX, y: strip.minY, width: chosenPart.minX - strip.minX, height: strip.height), CGRect(x: chosenPart.maxX, y: strip.minY, width: strip.maxX - chosenPart.maxX, height: strip.height)] where outside.width > 0 {
            NSBezierPath(rect: outside).fill()   // `fill()` 直接铺会盖掉底下的图
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor.brandYellow.setFill()
        CGRect(x: chosenPart.minX, y: chosenPart.minY - 3, width: chosenPart.width, height: 3).fill()
        CGRect(x: chosenPart.minX, y: chosenPart.maxY, width: chosenPart.width, height: 3).fill()
        for handle in [Handle.start, .end] {
            let grip = rect(handle), isStart = handle == .start, path = NSBezierPath()
            NSColor.brandYellow.setFill()
            // 只圆外侧两个角。
            path.append(NSBezierPath(roundedRect: grip, xRadius: 6, yRadius: 6))
            path.append(NSBezierPath(rect: CGRect(x: isStart ? grip.midX : grip.minX, y: grip.minY, width: grip.width / 2, height: grip.height)))
            path.windingRule = .nonZero
            path.fill()
            NSColor.brandInk.setFill()
            NSBezierPath(roundedRect: CGRect(x: grip.midX - 1, y: grip.midY - 7, width: 2, height: 14), xRadius: 1, yRadius: 1).fill()
        }
        let head = rect(.playhead)
        NSColor.page.setFill(); NSBezierPath(roundedRect: head.insetBy(dx: -1, dy: -1), xRadius: 2.5, yRadius: 2.5).fill()
        NSColor.labelColor.setFill(); NSBezierPath(roundedRect: head, xRadius: 1.5, yRadius: 1.5).fill()
        if window?.firstResponder === self {
            NSColor.keyboardFocusIndicatorColor.setStroke()
            let ring = NSBezierPath(roundedRect: rect(chosen).insetBy(dx: -2, dy: -1), xRadius: 5, yRadius: 5)
            ring.lineWidth = 2; ring.stroke()
        }
    }
    public override func becomeFirstResponder() -> Bool { needsDisplay = true; return super.becomeFirstResponder() }
    public override func resignFirstResponder() -> Bool { needsDisplay = true; return super.resignFirstResponder() }

    // MARK: 旁白

    public override func accessibilityChildren() -> [Any]? { parts }
    private final class Part: NSAccessibilityElement {
        private weak var bar: TrimBar?
        private let handle: Handle
        init(_ bar: TrimBar, _ handle: Handle) {
            self.bar = bar; self.handle = handle
            super.init()
            setAccessibilityRole(.slider)
            let name = switch handle { case .start: tr("起点"); case .end: tr("终点"); case .playhead: tr("播放位置") }
            setAccessibilityLabel(name)
            setAccessibilityParent(bar)
        }
        // 旁白只在主线程上问。
        private func onBar<Value: Sendable>(_ body: @MainActor (TrimBar, Handle) -> Value) -> Value? { let bar = bar, handle = handle; return MainActor.assumeIsolated { bar.map { body($0, handle) } } }
        override func accessibilityFrame() -> NSRect { onBar { bar, handle in bar.window?.convertToScreen(bar.convert(bar.rect(handle), to: nil)) ?? .zero } ?? .zero }
        override func accessibilityValue() -> Any? { let text = onBar { bar, handle in tr("\(bar.value(handle).seconds.formatted(.number.precision(.fractionLength(1)).grouping(.never).locale(Words.locale))) 秒") }; return text }
        override func accessibilityPerformIncrement() -> Bool { onBar { $0.nudge($1, by: .milliseconds(100)); return true } ?? false }
        override func accessibilityPerformDecrement() -> Bool { onBar { $0.nudge($1, by: .milliseconds(-100)); return true } ?? false }
    }
}
