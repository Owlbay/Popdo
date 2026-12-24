import AppKit
import Look

extension Duration {
    var seconds: Double { self / .seconds(1) }
    /// 「00:42」，满一小时是「1:02:03」。不足一秒的不算。
    public var clockText: String {
        let total = Int(seconds), (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%02d:%02d", minutes, rest)
    }
}

/// 图标加字的按钮；`FloatingBarButton` 只能二选一。
public final class LabeledButton: FloatingBarButton {
    private static let gap: CGFloat = 6, box: CGFloat = 16
    private let icon: NSImage?
    public init(_ title: String, symbol: String, size: CGFloat = 13, isPrimary: Bool, run: @escaping () -> Void) {
        icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .medium))
        super.init(title, isPrimary: isPrimary, run: run)
        toolTip = nil   // 名称已经写在上面
    }
    public override var intrinsicContentSize: NSSize { NSSize(width: super.intrinsicContentSize.width + Self.box + Self.gap, height: super.intrinsicContentSize.height) }
    public override func draw(_ dirtyRect: NSRect) {
        // 系统的「图标加字」留多大空由它定，对不上画板：字往右让出一格，图标自己画。
        super.draw(dirtyRect)
        guard let icon else { return }
        let color = (attributedTitle.length > 0 ? attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil) ?? .labelColor
        let tinted = icon.withSymbolConfiguration(icon.symbolConfiguration.applying(.init(paletteColors: [color]))) ?? icon, size = tinted.size
        tinted.draw(in: CGRect(x: 12 + (Self.box - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height), from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.45,
                    respectFlipped: true, hints: nil)
    }
    public override class var cellClass: AnyClass? { get { Cell.self } set {} }
    private final class Cell: NSButtonCell {
        override func titleRect(forBounds rect: NSRect) -> NSRect { super.titleRect(forBounds: rect).offsetBy(dx: (LabeledButton.box + LabeledButton.gap) / 2, dy: 0) }
    }
}

/// 一行字，数字等宽。
@MainActor func recordLabel(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular, _ color: NSColor = .labelColor) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = .monospacedDigitSystemFont(ofSize: size, weight: weight)
    label.textColor = color
    return label
}
@MainActor func recordIcon(_ symbol: String, _ box: CGFloat, _ color: NSColor = .labelColor, name: String? = nil) -> NSView {
    let image = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: name)?.withSymbolConfiguration(.init(pointSize: box * 0.82, weight: .regular)) ?? NSImage())
    image.contentTintColor = color
    image.widthAnchor.constraint(equalToConstant: box).isActive = true
    if name == nil { image.setAccessibilityElement(false) }
    return image
}
