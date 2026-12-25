import AppKit
import Contracts
import LiveCapture
import Look
import Words

/// 录制控制条，经 `session.attach(_:at: .below)` 贴在目标下方。状态变了改 `content`；时长自己走，定时器只在录制中才有。
public final class RecordBar: FloatingBar {
    public enum Phase: Equatable, Sendable {
        case recording, paused
        /// 取景变了，写明变的是什么，如「窗口大小变了」。
        case reframed(String)
    }
    public struct Content: Equatable {
        public var phase: Phase, clock: SessionClock
        /// 实际录着的声音，nil 即没有这一路。
        public var audio: LiveAudio
        /// 空间快满时还能录几分钟。
        public var minutes: Int?
        /// 有上限的（动图 30 秒）显示进度圆环。
        public var limit: Duration?
        public init(_ phase: Phase, clock: SessionClock = SessionClock(), audio: LiveAudio = LiveAudio(), minutes: Int? = nil, limit: Duration? = nil) {
            self.phase = phase; self.clock = clock; self.audio = audio; self.minutes = minutes; self.limit = limit
        }
    }
    public enum Command: Sendable { case pause, resume, discard, stop, reconfirm }

    public var content: Content { didSet { if content != oldValue { rebuild(from: oldValue) } } }
    /// 麦克风音量，0 到 1。
    public var level: Float = 0 { didSet { meter.level = level } }
    private let run: (Command) -> Void, row: NSStackView
    private let time = recordLabel("", 14, .medium), ring = Ring(), meter = Meter()
    private var timer: Timer?

    public init(_ content: Content, run: @escaping (Command) -> Void) {
        self.content = content; self.run = run
        row = Self.row()
        super.init(row)
        setAccessibilityElement(true); setAccessibilityRole(.toolbar); setAccessibilityLabel(tr("录制"))
        time.setContentHuggingPriority(.required, for: .horizontal)
        rebuild(from: nil)
    }

    private func rebuild(from old: Content?) {
        tick()
        var looks = content, before = old
        looks.clock = SessionClock(); before?.clock = SessionClock()   // 只是时间对了一下，按钮与焦点都不动
        guard looks != before else { return }
        let focused = (window?.firstResponder as? NSView).flatMap { $0.isDescendant(of: self) ? $0.identifier : nil }
        row.views.forEach { $0.removeFromSuperview() }
        arrange()
        if let focused, let back = keyStops.first(where: { $0.identifier == focused }) { window?.makeFirstResponder(back) }
        (window as? FloatingPanel)?.fit()
    }
    private func arrange() {
        switch content.phase {
        case .recording:
            let elapsed: NSView = content.limit == nil ? Dot() : ring
            if let minutes = content.minutes {
                add([group([elapsed, time]), group([recordIcon("exclamationmark.triangle", 17, .warning), recordLabel(tr("还能录约 \(minutes) 分钟"), 13)]), icon(tr("暂停"), "pause.fill", .pause), stop(isPrimary: true)])
            } else {
                var sounds: [NSView] = []
                if let name = content.audio.system { sounds.append(recordIcon("speaker.wave.2", 17, name: tr("系统声音：\(name)"))) }
                if let name = content.audio.microphone { sounds += [recordIcon("mic", 17, name: tr("麦克风：\(name)")), meter] }
                add([group([elapsed, time])] + (sounds.isEmpty ? [] : [FloatingBarSeparator(), group(sounds, spacing: 10)])
                    + (content.limit == nil ? [FloatingBarSeparator()] : []) + [icon(tr("暂停"), "pause.fill", .pause), icon(tr("放弃"), "trash", .discard), stop(isPrimary: true)])
            }
        case .paused:
            let play = LabeledButton(tr("继续"), symbol: "play.fill", size: 11, isPrimary: true) { [run] in run(.resume) }
            play.identifier = .init("resume")
            add([group([time, recordLabel(tr("已暂停"), 13, .regular, .quiet)]), FloatingBarSeparator(), icon(tr("放弃"), "trash", .discard), stop(isPrimary: false), play], beforeLast: 6)
        case .reframed(let what):
            let end = FloatingBarButton(tr("停止"), isPrimary: false) { [run] in run(.stop) }, again = FloatingBarButton(tr("重新预览")) { [run] in run(.reconfirm) }
            end.identifier = .init("stop"); again.identifier = .init("reconfirm")
            add([group([recordIcon("exclamationmark.triangle", 17, .warning), recordLabel(tr("\(what)，已暂停"), 13)]), end, again], beforeLast: 6)
        }
    }
    private func add(_ views: [NSView], beforeLast: CGFloat = 2) {
        views.forEach(row.addArrangedSubview)
        for (view, next) in zip(views, views.dropFirst()) where next.identifier?.rawValue == "stop" && view.identifier != nil { row.setCustomSpacing(6, after: view) }
        if beforeLast > 2, views.count > 1 { row.setCustomSpacing(beforeLast + 2, after: views[views.count - 2]) }
    }
    private func group(_ views: [NSView], spacing: CGFloat = 9) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.spacing = spacing
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        stack.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return stack
    }
    private func icon(_ name: String, _ symbol: String, _ command: Command) -> NSView {
        let button = FloatingBarButton(name, symbol: symbol) { [run] in run(command) }
        button.identifier = .init("\(command)")
        return button
    }
    private func stop(isPrimary: Bool) -> NSView {
        let button = LabeledButton(tr("停止"), symbol: "stop.fill", size: 10, isPrimary: isPrimary) { [run] in run(.stop) }
        button.identifier = .init("stop")
        return button
    }

    // MARK: 时长

    /// 到现在录了多久。
    private var elapsed: Duration { content.clock.elapsed + (content.clock.runningSince?.duration(to: .now) ?? .zero) }
    /// 写上现在的时长，录制中再约下一个整秒。
    private func tick() {
        let elapsed = elapsed, text = elapsed.clockText
        if let limit = content.limit {
            time.stringValue = tr("\(String(min(Int(elapsed.seconds), Int(limit.seconds)))) / \(String(Int(limit.seconds))) 秒")
            ring.fraction = elapsed / limit
        } else if time.stringValue != text {
            let isWider = text.count != time.stringValue.count
            time.stringValue = text
            if isWider { (window as? FloatingPanel)?.fit() }   // 满一小时
        }
        timer?.invalidate(); timer = nil
        guard content.phase == .recording, content.clock.runningSince != nil, window != nil else { return }
        let next = Timer(timeInterval: 1 - elapsed.seconds.truncatingRemainder(dividingBy: 1) + 0.01, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(next, forMode: .common)   // 菜单开着时也走
        timer = next
    }
    var isTicking: Bool { timer != nil }
    public override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); tick() }
}

/// 停下以后封装文件的那一会儿。控制条已随会话收起，另开一条摆回原来的地方。
@MainActor public enum RecordFinishing {
    /// 多半一眨眼就完，等一小会儿还没完才说；直到 Task 取消。
    /// - Parameters:
    ///   - place: 控制条最后在哪里；从没显示过就不说。
    ///   - appear: 上屏的那一步，测试换掉。
    public static func show(at place: CGRect?, appear: @MainActor (FloatingPanel) -> Void = { $0.show() }) async {
        guard let place, (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
        let panel = FloatingPanel(content: StatusStrip(.init(.busy, tr("正在生成视频"))))
        panel.place { size in CGRect(x: place.midX - size.width / 2, y: place.minY, width: size.width, height: size.height) }
        appear(panel)
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)) }
        panel.close()
    }
}

/// 正在录制的红点。
private final class Dot: NSView {
    init() { super.init(frame: .zero); setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel(tr("正在录制")) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: 10, height: 10) }
    override func draw(_ dirtyRect: NSRect) { NSColor.failure.setFill(); NSBezierPath(ovalIn: CGRect(x: (bounds.width - 10) / 2, y: (bounds.height - 10) / 2, width: 10, height: 10)).fill() }
}
/// 离上限还有多远。
private final class Ring: NSView {
    var fraction = 0.0 { didSet { needsDisplay = true; setAccessibilityValue(Int(min(1, fraction) * 100)) } }
    init() { super.init(frame: .zero); setAccessibilityElement(true); setAccessibilityRole(.progressIndicator); setAccessibilityLabel(tr("录制进度")) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: 18, height: 18) }
    override func draw(_ dirtyRect: NSRect) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY), track = NSBezierPath(), done = NSBezierPath()
        track.appendArc(withCenter: center, radius: 7, startAngle: 0, endAngle: 360)
        done.appendArc(withCenter: center, radius: 7, startAngle: 90, endAngle: 90 - 360 * min(1, max(0, fraction)), clockwise: true)
        for (path, color) in [(track, NSColor.controlStrong), (done, .failure)] { path.lineWidth = 3; color.setStroke(); path.stroke() }
    }
}
/// 麦克风音量，五条。
private final class Meter: NSView {
    private static let shape: [CGFloat] = [6, 12, 16, 9, 5]
    var level: Float = 0 { didSet { needsDisplay = true; setAccessibilityValue(Int(min(1, level) * 100)) } }
    init() { super.init(frame: .zero); setAccessibilityElement(true); setAccessibilityRole(.levelIndicator); setAccessibilityLabel(tr("麦克风音量")) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: 23, height: 18) }
    override func draw(_ dirtyRect: NSRect) {
        // 按分贝走，平常说话约在一半以上；没有声音时缩成一排点。
        let scale = CGFloat(max(0, min(1, (20 * log10(max(level, 1e-4)) + 50) / 40)))
        NSColor.labelColor.setFill()
        for (index, full) in Self.shape.enumerated() {
            let height = max(3, full * scale)
            NSBezierPath(roundedRect: CGRect(x: CGFloat(index) * 5, y: (bounds.height - height) / 2, width: 3, height: height), xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
}
