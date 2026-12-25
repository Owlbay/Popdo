import AppKit
import Look

/// 准备条上的按钮。选中是灰底而不是强调色：强调色只留给「开始」，所以不用 `FloatingBarButton`。
final class PrepButton: NSButton {
    enum Look: Equatable {
        case segment(isPicked: Bool)
        case icon(isPicked: Bool)
        /// 点了出菜单，尾部有上下箭头。`isFilled` 是打开着的声音，倒计时没有底。
        case pop(isFilled: Bool)
        case plain, start
    }
    private let look: Look, name: String, words: String?, symbol: String?, run: (PrepButton) -> Void
    private var isHovered = false { didSet { needsDisplay = true } }

    /// - Parameter name: 旁白与悬停提示里的名称。
    init(_ look: Look, name: String, words: String? = nil, symbol: String? = nil, id: String, run: @escaping (PrepButton) -> Void) {
        self.look = look; self.name = name; self.words = words; self.symbol = symbol; self.run = run
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(id)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        target = self; action = #selector(tapped)
        cell?.setAccessibilityLabel(name)
        cell?.setAccessibilityIdentifier(id)
        switch look {
        case .segment(let isPicked), .icon(let isPicked): cell?.setAccessibilitySubrole(.toggle); cell?.setAccessibilityValue(isPicked ? 1 : 0)
        case .pop: cell?.setAccessibilityRole(.popUpButton)
        case .plain, .start: break
        }
        if words == nil { toolTip = name }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    @objc private func tapped() { run(self) }

    // MARK: 尺寸

    private var insets: (left: CGFloat, right: CGFloat) {
        switch look { case .segment: (12, 12); case .icon: (9, 9); case .pop(let isFilled): (isFilled ? 9 : 10, 6); case .plain: (8, 8); case .start: (words ?? "").count > 2 ? (12, 12) : (16, 16) }
    }
    private static let gap: CGFloat = 6, icon: CGFloat = 18, arrows: CGFloat = 14
    /// 写的是应用或麦克风的名称。
    var isNamed: Bool { look == .pop(isFilled: true) }
    private var isPop: Bool { if case .pop = look { true } else { false } }
    /// 条上的字全写出来有多宽。
    var wordsWidth: CGFloat { ceil(label.size().width) }
    /// 字最宽多少，再长就从末尾截断，全名放进悬停提示。
    var limit: CGFloat = .infinity {
        didSet {
            guard limit != oldValue else { return }
            toolTip = wordsWidth > limit ? name : nil
            invalidateIntrinsicContentSize(); needsDisplay = true
        }
    }
    private var label: NSAttributedString {
        let weight: NSFont.Weight = switch look { case .segment(true), .plain, .start: .medium; default: .regular }
        let color: NSColor = if look == .start { isEnabled ? .alternateSelectedControlTextColor : .quiet } else { .labelColor }
        return NSAttributedString(string: words ?? "", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: weight), .foregroundColor: color])
    }
    override var intrinsicContentSize: NSSize {
        if case .icon = look { return NSSize(width: 36, height: 32) }
        let inner = [symbol == nil ? nil : Self.icon, words == nil ? nil : min(wordsWidth, limit), isPop ? Self.arrows : nil].compactMap(\.self)
        let height: CGFloat = if case .segment = look { 28 } else { 32 }
        return NSSize(width: insets.left + insets.right + inner.reduce(0, +) + Self.gap * CGFloat(max(0, inner.count - 1)), height: height)
    }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    // MARK: 画

    private var shape: NSBezierPath {
        let radius: CGFloat = switch look { case .segment: 6; case .icon: 8; case .pop(let isFilled): isFilled ? 8 : 7; case .plain, .start: 7 }
        return NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { shape.fill() }
    override func draw(_ dirtyRect: NSRect) {
        switch look {
        case .segment(true):
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(0.2); shadow.shadowBlurRadius = 3; shadow.shadowOffset = CGSize(width: 0, height: -1)
            shadow.set()
            NSColor.segment.setFill(); shape.fill()
            NSGraphicsContext.restoreGraphicsState()
        case .icon(true), .pop(true): NSColor.controlStrong.setFill(); shape.fill()
        case .start: (isEnabled ? NSColor.controlAccentColor : .controlStrong).setFill(); shape.fill()
        default: break
        }
        if isEnabled, isHighlighted || isHovered { (isHighlighted ? NSColor.secondarySystemFill : .tertiarySystemFill).setFill(); shape.fill() }
        var x = insets.left
        if let symbol { Self.mark(symbol, .labelColor, in: CGRect(x: x, y: 0, width: Self.icon, height: bounds.height)); x += Self.icon + Self.gap }
        if words != nil {
            let label = label, size = label.size(), width = min(ceil(size.width), limit)
            label.draw(with: CGRect(x: x, y: ((bounds.height - size.height) / 2).rounded(), width: width, height: ceil(size.height)), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            x += width + Self.gap
        }
        if isPop { Self.mark("chevron.up.chevron.down", .labelColor, points: 9, in: CGRect(x: x, y: 0, width: Self.arrows, height: bounds.height)) }
    }
    /// 居中画一个系统图标。
    static func mark(_ symbol: String, _ color: NSColor, points: CGFloat = 14, in rect: CGRect) {
        // 单色而不用调色板：调色板会把「全屏」那样的图标里面填实。
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: points, weight: .regular).applying(.preferringMonochrome())) else { return }
        let size = image.size
        let tinted = NSImage(size: size, flipped: false) { bounds in
            image.draw(in: bounds)
            color.set()
            bounds.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// 「视频｜动图」这样的分段。
final class PrepSegments: NSStackView {
    init(label: String, _ options: [LiveBarItem.Option], selected: String, run: @escaping (String) -> Void) {
        super.init(frame: .zero)
        spacing = 2
        edgeInsets = NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2)
        for option in options {
            addArrangedSubview(PrepButton(.segment(isPicked: option.id == selected), name: option.title, words: option.title, id: option.id) { _ in if option.id != selected { run(option.id) } })
        }
        wantsLayer = true
        layer?.cornerRadius = 8
        setAccessibilityElement(true); setAccessibilityRole(.radioGroup); setAccessibilityLabel(label)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.control.cgColor }
}

/// 点了执行闭包的菜单项。
final class LiveMenuItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, isOn: Bool = false, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(tapped), keyEquivalent: "")
        target = self
        state = isOn ? .on : .off
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @objc private func tapped() { run() }
}
