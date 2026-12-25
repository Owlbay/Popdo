import AppKit
import Contracts
import Look
import RecordCommon
import Words

/// 一行字，数字等宽。
@MainActor private func label(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular, _ color: NSColor = .labelColor) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = .monospacedDigitSystemFont(ofSize: size, weight: weight)
    label.textColor = color
    return label
}

/// 右侧：尺寸、每秒几帧、循环不循环，和做出来有多大。
final class GIFPanel: NSView {
    private static let width: CGFloat = 216
    private let video: VideoFile, onChoose: (GIFOptions) -> Void
    private let edge = GIFControl(.pop, name: tr("尺寸")), rate = GIFControl(.pop, name: tr("每秒")), forever = GIFControl(.segment, name: tr("循环"), words: tr("循环")), once = GIFControl(.segment, name: tr("一次"), words: tr("一次"))
    private let total = label("", 15, .semibold), choices = NSStackView()
    /// 改它不叫 `onChoose`。
    var options = GIFOptions() { didSet { refresh() } }
    /// 「约 3.2 MB」；还不知道时空着。
    var size: String { get { total.stringValue } set { total.stringValue = newValue; total.setAccessibilityLabel(newValue.isEmpty ? "" : tr("大小 \(newValue)")) } }
    var isEnabled = true {
        didSet {
            choices.alphaValue = isEnabled ? 1 : 0.45
            for control in [edge, rate, forever, once] { control.isEnabled = isEnabled }
        }
    }

    init(_ video: VideoFile, onChoose: @escaping (GIFOptions) -> Void) {
        self.video = video; self.onChoose = onChoose
        super.init(frame: .zero)
        edge.run = { [unowned self] in edge.offer(edges.map { edge in (words(edge), edge == current, { [unowned self] in choose { $0.longEdge = edge } }) }) }
        rate.run = { [unowned self] in rate.offer(GIFOptions.rates.map { fps in (tr("\(String(fps)) 帧"), fps == options.fps, { [unowned self] in choose { $0.fps = fps } }) }) }
        forever.run = { [unowned self] in choose { $0.loops = true } }
        once.run = { [unowned self] in choose { $0.loops = false } }
        let playback = tr(key: .init("gif.playback", defaultValue: "播放", comment: "动图循环还是只放一遍"))
        for row in [row(tr("尺寸"), edge), row(tr("每秒"), rate), row(playback, GIFSegments(playback, [forever, once]))] { choices.addArrangedSubview(row) }
        choices.orientation = .vertical; choices.spacing = 12
        let line = NSBox(), sum = row(tr("大小"), total)
        line.boxType = .separator
        for view in [choices, line, sum] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        // 分段控件不收缩，别的语言放不下时整栏加宽。
        NSLayoutConstraint.activate([widthAnchor.constraint(greaterThanOrEqualToConstant: Self.width),
                                     choices.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 17), choices.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),   // 左边多一点是分隔线
                                     choices.topAnchor.constraint(equalTo: topAnchor, constant: 18),
                                     line.leadingAnchor.constraint(equalTo: choices.leadingAnchor), line.trailingAnchor.constraint(equalTo: choices.trailingAnchor), line.bottomAnchor.constraint(equalTo: sum.topAnchor, constant: -12),
                                     sum.leadingAnchor.constraint(equalTo: choices.leadingAnchor), sum.trailingAnchor.constraint(equalTo: choices.trailingAnchor), sum.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18)]
            + choices.arrangedSubviews.map { $0.widthAnchor.constraint(equalTo: choices.widthAnchor) })
        refresh()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) { NSColor.page.setFill(); bounds.fill() }

    private func row(_ title: String, _ control: NSView) -> NSView {
        let row = NSView(), title = label(title, 13, .regular, .quiet)
        for view in [title, control] { view.translatesAutoresizingMaskIntoConstraints = false; row.addSubview(view); view.centerYAnchor.constraint(equalTo: row.centerYAnchor).isActive = true }
        NSLayoutConstraint.activate([row.heightAnchor.constraint(equalToConstant: 28), title.leadingAnchor.constraint(equalTo: row.leadingAnchor), title.trailingAnchor.constraint(lessThanOrEqualTo: control.leadingAnchor, constant: -8), control.trailingAnchor.constraint(equalTo: row.trailingAnchor)])
        return row
    }
    /// 源比某一档小就没有那一档，但总有一个能选：源自己的大小。
    var edges: [Int] {
        let longest = max(video.width, video.height), fitting = GIFOptions.edges.filter { $0 <= longest }
        return longest < GIFOptions.edges[0] ? [longest] + fitting.filter { $0 < longest } : fitting
    }
    private var current: Int { min(options.longEdge, edges[0]) }
    private func words(_ edge: Int) -> String { let size = GIFExport.size(of: video, longEdge: edge); return "\(size.width) × \(size.height)" }
    private func choose(_ change: (inout GIFOptions) -> Void) {
        var chosen = options
        change(&chosen)
        // 选的是源自己的大小：记成比它大的那一档，下次遇到更大的源不会变得莫名地小。
        if !GIFOptions.edges.contains(chosen.longEdge) { chosen.longEdge = GIFOptions.edges.last { $0 >= chosen.longEdge } ?? GIFOptions.edges[0] }
        options = chosen
        onChoose(chosen)
    }
    private func refresh() {
        edge.words = words(current); rate.words = tr("\(String(options.fps)) 帧")
        forever.isOn = options.loops; once.isOn = !options.loops
    }
}

/// 下拉与分段里的一格。选中是白底而不是强调色，所以不用 `FloatingBarButton`；自己开菜单，空格与回车按它才有反应。
final class GIFControl: NSButton {
    enum Kind { case pop, segment }
    private let kind: Kind, name: String
    private var isHovered = false { didSet { needsDisplay = true } }
    var run: () -> Void = {}
    var words: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true; if kind == .pop { cell?.setAccessibilityValue(words) } } }
    /// 分段里选中的那一格。
    var isOn = false { didSet { cell?.setAccessibilityValue(isOn ? 1 : 0); needsDisplay = true } }

    init(_ kind: Kind, name: String, words: String = "") {
        self.kind = kind; self.name = name; self.words = words
        super.init(frame: .zero)
        isBordered = false; title = ""
        setButtonType(.momentaryChange)
        target = self; action = #selector(tapped)
        cell?.setAccessibilityLabel(name)
        cell?.setAccessibilityRole(kind == .pop ? .popUpButton : .radioButton)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    @objc private func tapped() { run() }
    private(set) var offered: [(title: String, isOn: Bool, run: () -> Void)] = []
    /// 测试换掉它，不弹真的菜单。
    static var present: @MainActor (NSMenu, NSView) -> Void = { $0.popUp(positioning: $0.items.first { $0.state == .on }, at: CGPoint(x: 0, y: 0), in: $1) }
    /// 就地展开几项，正选着的那项对齐在按钮上。
    func offer(_ items: [(title: String, isOn: Bool, run: () -> Void)]) {
        offered = items
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (index, item) in items.enumerated() {
            let entry = menu.addItem(withTitle: item.title, action: #selector(picked), keyEquivalent: "")
            entry.target = self; entry.tag = index; entry.state = item.isOn ? .on : .off
        }
        Self.present(menu, self)
    }
    @objc private func picked(_ item: NSMenuItem) { offered[item.tag].run() }

    private static let gap: CGFloat = 6, arrows: CGFloat = 14
    private var text: NSAttributedString {
        NSAttributedString(string: words, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: kind == .segment && isOn ? .medium : .regular), .foregroundColor: NSColor.labelColor])
    }
    override var intrinsicContentSize: NSSize {
        // 选中的字粗一点；两格都按粗的算，切换时不会动。
        let width = ceil(NSAttributedString(string: words, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: kind == .segment ? .medium : .regular)]).size().width)
        return kind == .pop ? NSSize(width: 10 + width + Self.gap + Self.arrows + 6, height: 26) : NSSize(width: width + 20, height: 24)
    }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    private var shape: NSBezierPath { let radius: CGFloat = kind == .pop ? 7 : 6; return NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius) }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { shape.fill() }
    override func draw(_ dirtyRect: NSRect) {
        if kind == .pop { NSColor.control.setFill(); shape.fill() } else if isOn {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(0.2); shadow.shadowBlurRadius = 3; shadow.shadowOffset = CGSize(width: 0, height: -1)
            shadow.set()
            NSColor.segment.setFill(); shape.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        if isEnabled, isHighlighted || isHovered { (isHighlighted ? NSColor.secondarySystemFill : .tertiarySystemFill).setFill(); shape.fill() }
        let text = text, size = text.size()
        text.draw(at: CGPoint(x: kind == .pop ? 10 : ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded()))
        let look = NSImage.SymbolConfiguration(pointSize: 9, weight: .regular).applying(.init(paletteColors: [.labelColor]))
        guard kind == .pop, let arrows = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
        arrows.draw(in: CGRect(x: bounds.maxX - 6 - Self.arrows / 2 - arrows.size.width / 2, y: (bounds.height - arrows.size.height) / 2, width: arrows.size.width, height: arrows.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
/// 分段的槽。
private final class GIFSegments: NSStackView {
    init(_ name: String, _ parts: [GIFControl]) {
        super.init(frame: .zero)
        parts.forEach(addArrangedSubview)
        spacing = 2
        edgeInsets = NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2)
        wantsLayer = true
        layer?.cornerRadius = 8
        setAccessibilityElement(true); setAccessibilityRole(.radioGroup); setAccessibilityLabel(name)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.control.cgColor }
}

/// 底部：播放、取段条、取了多长。
final class GIFFoot: NSView {
    static let height: CGFloat = 76
    let trim: TrimBar
    private let play: FloatingBarButton, stop: FloatingBarButton, length = label("", 13), row: NSStackView
    var isPlaying = false {
        didSet {
            guard isPlaying != oldValue else { return }
            let from = isPlaying ? play : stop, to = isPlaying ? stop : play, isFocused = window?.firstResponder === from
            play.isHidden = isPlaying; stop.isHidden = !isPlaying
            if isFocused { window?.makeFirstResponder(to) }   // 换了图标的是另一个按钮，焦点跟过去
        }
    }
    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            row.alphaValue = isEnabled ? 1 : 0.45
            if !isEnabled, (window?.firstResponder as? NSView)?.isDescendant(of: self) == true { window?.makeFirstResponder(nil) }
            for control in [play, stop, trim] as [NSControl] { control.isEnabled = isEnabled }
        }
    }

    init(_ duration: Duration, toggle: @escaping () -> Void, onChange: @escaping (Range<Duration>) -> Void, onSeek: @escaping (Duration) -> Void) {
        play = FloatingBarButton(tr("播放"), symbol: "play.fill", key: tr("空格"), run: toggle)
        stop = FloatingBarButton(tr("暂停"), symbol: "pause.fill", key: tr("空格"), run: toggle)
        trim = TrimBar(duration: duration, longest: GIFExport.longest, shortest: .milliseconds(500))
        let isLong = duration > GIFExport.longest, words = NSStackView(views: [length] + (isLong ? [label(tr("最长 30 秒"), 12, .regular, .quiet)] : []))
        row = NSStackView(views: [play, stop, trim, words])
        super.init(frame: .zero)
        stop.isHidden = true
        words.orientation = .vertical; words.alignment = .trailing; words.spacing = 0
        words.widthAnchor.constraint(greaterThanOrEqualToConstant: isLong ? 84 : 56).isActive = true
        length.alignment = .right
        trim.onChange = onChange; trim.onSeek = onSeek
        trim.setContentHuggingPriority(.init(1), for: .horizontal)
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 16)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor), row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor)])
        show(trim.range)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { isEnabled ? super.hitTest(point) : nil }   // 取段条自己不看能不能用
    func show(_ range: Range<Duration>) {
        let seconds = ((range.upperBound - range.lowerBound) / .seconds(1)).formatted(.number.precision(.fractionLength(1)).grouping(.never).locale(Words.locale))
        length.stringValue = tr("\(seconds) 秒")
    }
}

/// 顶栏里的导出进度；在排队时写明等的是什么。
final class GIFProgress: NSView {
    private let percent = label("0%", 12)
    /// nil 即还在排队。
    var part: Double? { didSet { refresh() } }
    private let locale: Locale, box: CGFloat
    init(locale: Locale = Words.locale) {
        self.locale = locale
        // 有的地区百分号前有空格（「100 %」），比画板定的 38 宽。
        box = max(38, ceil(label(Self.words(1, locale), 12).fittingSize.width))
        super.init(frame: .zero)
        addSubview(percent); percent.alignment = .right; refresh()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    private static let bar: CGFloat = 150, gap: CGFloat = 4
    private static func words(_ part: Double, _ locale: Locale) -> String { part.formatted(.percent.precision(.fractionLength(0)).rounded(rule: .down).locale(locale)) }
    override var intrinsicContentSize: NSSize { NSSize(width: part == nil ? ceil(percent.fittingSize.width) : Self.bar + Self.gap + box, height: 32) }
    private func refresh() {
        percent.stringValue = part.map { Self.words($0, locale) } ?? tr("另一个动图正在导出")
        percent.textColor = part == nil ? .quiet : .labelColor
        setAccessibilityElement(true)
        setAccessibilityRole(part == nil ? .staticText : .progressIndicator)
        setAccessibilityLabel(part == nil ? percent.stringValue : tr("正在导出"))
        setAccessibilityValue(part.map { NSNumber(value: $0) })
        invalidateIntrinsicContentSize(); needsLayout = true; needsDisplay = true
    }
    override func layout() {
        super.layout()
        let height = percent.fittingSize.height
        percent.frame = CGRect(x: part == nil ? 0 : Self.bar + Self.gap, y: ((bounds.height - height) / 2).rounded(), width: part == nil ? bounds.width : box, height: height)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let part else { return }
        let track = CGRect(x: 0, y: (bounds.height - 6) / 2, width: Self.bar, height: 6)
        NSColor.controlStrong.setFill(); NSBezierPath(roundedRect: track, xRadius: 3, yRadius: 3).fill()
        guard part > 0 else { return }
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: CGRect(x: 0, y: track.minY, width: max(6, track.width * part), height: 6), xRadius: 3, yRadius: 3).fill()
    }
}
