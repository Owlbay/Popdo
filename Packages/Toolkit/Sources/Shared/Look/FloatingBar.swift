import AppKit
import Words

/// 浮在画面上的底板，跟随浅色、深色。阴影画在边界以外，放它的窗口四周要留出地方，外层也不能裁切。
open class FloatingPlate: NSView {
    /// 离底下的画面有多高。
    public enum Elevation {
        /// 工具栏与状态浮条。
        case bar
        /// 尺寸标签这类小牌子。
        case label
        /// 编辑窗口的画布本身是浅色，阴影淡，靠描边分开。
        case canvas
        /// 贴在窗口里，不浮起来：卡片的底，没有阴影。
        case flat

        var shadow: (drop: CGFloat, blur: CGFloat, opacity: Float) {
            switch self { case .bar: (8, 28, 0.35); case .label: (2, 10, 0.25); case .canvas: (4, 18, 0.18); case .flat: (0, 0, 0) }
        }
    }
    private let elevation: Elevation
    /// 系统里打开了「降低透明度」或「增强对比度」。底色自己也看当前样子，两边有一个说要实就做实。
    var isSolid = FloatingPlate.wantsSolid { didSet { needsDisplay = true } }
    /// 它就是一扇 `FloatingPanel` 的底：阴影由窗口画，内容裁到圆角，靠描边与后面分开。
    var isPanel = false { didSet { needsDisplay = true } }
    static var wantsSolid: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    public init(radius: CGFloat = 12, elevation: Elevation = .bar) {
        self.elevation = elevation
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(optionsChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    @available(*, unavailable) public required init?(coder: NSCoder) { fatalError() }
    @objc private func optionsChanged() { isSolid = Self.wantsSolid }

    open override var wantsUpdateLayer: Bool { true }
    open override func updateLayer() {
        guard let layer else { return }
        let shadow = elevation.shadow, look = LookState.current
        layer.backgroundColor = elevation == .flat ? NSColor.card.cgColor : isSolid ? NSColor.plate.cgColor.copy(alpha: 1) : NSColor.plate.cgColor
        layer.borderColor = (look.increasesContrast ? NSColor.strongOutline : .separatorColor).cgColor
        layer.borderWidth = (elevation == .flat ? look.increasesContrast : isSolid || look.isSolid || isPanel || elevation == .canvas) ? 1 : 0
        layer.masksToBounds = isPanel
        layer.shadowColor = .black
        layer.shadowOpacity = isPanel ? 0 : shadow.opacity
        layer.shadowRadius = shadow.blur / 2
        // AppKit 让图层的上下与视图自己一致，外层翻不翻转都不影响。
        layer.shadowOffset = CGSize(width: 0, height: isFlipped ? shadow.drop : -shadow.drop)
    }
    open override func layout() {
        super.layout()
        guard let layer else { return }
        let radius = min(layer.cornerRadius, bounds.width / 2, bounds.height / 2)
        layer.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
}

/// 浮条：底板加四周留白。里面放什么由使用方定，一排按钮用 `row`。
open class FloatingBar: FloatingPlate {
    public static let height: CGFloat = 44, inset: CGFloat = 6

    public init(_ content: NSView, elevation: Elevation = .bar) {
        super.init(radius: 12, elevation: elevation)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: Self.height),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset), trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: Self.inset),
            content.topAnchor.constraint(equalTo: topAnchor, constant: Self.inset), bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: Self.inset),
        ])
    }
    /// 按条内间距排成一行。
    public static func row(_ views: [NSView] = []) -> NSStackView {
        let row = NSStackView(views: views)
        row.spacing = 2
        row.alignment = .centerY
        return row
    }
}

/// 条内的竖线，左右留白已算在自己的宽度里。
public final class FloatingBarSeparator: NSView {
    public init() { super.init(frame: .zero); setAccessibilityElement(false) }
    @available(*, unavailable) public required init?(coder: NSCoder) { fatalError() }
    public override var intrinsicContentSize: NSSize { NSSize(width: 9, height: 20) }
    public override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        CGRect(x: 4, y: (bounds.height - 20) / 2, width: 1, height: 20).fill()
    }
}

/// 条内的按钮。
open class FloatingBarButton: NSButton {
    public enum Kind { case icon, primary, plain }
    private let kind: Kind, size: NSSize, run: () -> Void
    private var isHovered = false { didSet { needsDisplay = true } }
    /// 正在用的工具：强调色底。
    public var isOn = false {
        didSet {
            cell?.setAccessibilitySubrole(.toggle)
            cell?.setAccessibilityValue(isOn ? 1 : 0)
            tint()
        }
    }

    /// 只有图标的按钮，36 × 32。名称在旁白与悬停提示里，`key` 是写在提示里的按键，如「画笔（P）」。
    public init(_ name: String, symbol: String, key: String? = nil, run: @escaping () -> Void) {
        kind = .icon; size = NSSize(width: 36, height: 32); self.run = run
        super.init(frame: .zero)
        image = (NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage(systemSymbolName: "bolt", accessibilityDescription: nil))?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        imagePosition = .imageOnly
        setUp(name, key)
    }
    /// 写字的按钮。`title` 里可以带按键（「复制 ⏎」），旁白仍念 `name`。首层的主按钮高 32，状态浮条里的高 28。
    public init(_ name: String, title: String? = nil, isPrimary: Bool = true, height: CGFloat = 32, key: String? = nil, run: @escaping () -> Void) {
        kind = isPrimary ? .primary : .plain; self.run = run
        let font = NSFont.systemFont(ofSize: 13, weight: .medium), title = title ?? name
        size = NSSize(width: ceil(NSAttributedString(string: title, attributes: [.font: font]).size().width) + 24, height: height)
        super.init(frame: .zero)
        self.title = title
        self.font = font
        imagePosition = .noImage
        setUp(name, key)
    }
    @available(*, unavailable) public required init?(coder: NSCoder) { fatalError() }

    private func setUp(_ name: String, _ key: String?) {
        isBordered = false
        setButtonType(.momentaryChange)
        target = self; action = #selector(tapped)
        // 旁白读的是 cell，写在视图上不起作用（已实测）。
        cell?.setAccessibilityLabel(name)
        toolTip = key.map { tr("\(name)（\($0)）") } ?? name
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
        tint()
    }
    private var isAccented: Bool { isOn || kind == .primary }
    private func tint() {
        let color: NSColor = isAccented ? .alternateSelectedControlTextColor : .labelColor   // 停用时的变淡由 AppKit 做，这里再换浅色就淡两遍
        contentTintColor = color
        if kind != .icon { attributedTitle = NSAttributedString(string: title, attributes: [.font: font!, .foregroundColor: color]) }
        needsDisplay = true
    }

    open override var intrinsicContentSize: NSSize { size }
    open override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }   // 否则随图标外形变，各按钮高低不齐
    open override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    open override func mouseEntered(with event: NSEvent) { isHovered = true }
    open override func mouseExited(with event: NSEvent) { isHovered = false }
    open override var focusRingMaskBounds: NSRect { bounds }
    open override func drawFocusRingMask() { shape.fill() }
    /// 底色与焦点框的圆角。
    open var corner: CGFloat { kind == .icon ? 8 : 7 }
    private var shape: NSBezierPath { NSBezierPath(roundedRect: bounds, xRadius: corner, yRadius: corner) }
    open override func draw(_ dirtyRect: NSRect) {
        if isAccented { NSColor.controlAccentColor.withAlphaComponent(isEnabled ? 1 : 0.45).setFill(); shape.fill() }
        else if kind == .plain {
            NSColor.control.setFill(); shape.fill()
            if LookState.current.increasesContrast { NSColor.strongOutline.setStroke(); NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: corner - 0.5, yRadius: corner - 0.5).stroke() }
        }
        if isEnabled, isHighlighted || isHovered { (isHighlighted ? NSColor.secondarySystemFill : .tertiarySystemFill).setFill(); shape.fill() }
        super.draw(dirtyRect)
    }
    @objc private func tapped() { run() }
}
