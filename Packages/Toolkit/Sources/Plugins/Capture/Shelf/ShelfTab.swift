import AppKit
import Look
import QuartzCore
import Words

/// 收起后留在屏幕边上的把手：图标加张数，点一下展开。靠屏幕的一边是直角。
final class ShelfTab: FloatingPlate {
    var onPress: () -> Void = {}
    var count = 0 { didSet { if count != oldValue { showCount() } } }
    /// 贴着哪一边。
    var isOnRight = true { didSet { turn() } }
    private let icon = NSImageView(image: NSImage(systemSymbolName: "tray", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium)) ?? NSImage())
    private let number = NSTextField(labelWithString: "")
    /// 指针移上来、按下时的一层，和来新图时闪的一层。
    private let tint = CALayer(), flash = CALayer()
    private var isHovered = false { didSet { needsDisplay = true } }
    private var isPressed = false { didSet { needsDisplay = true } }

    init() {
        super.init(radius: 8)
        frame.size = ShelfLayout.tab
        for shade in [tint, flash] { shade.cornerRadius = 8; layer?.addSublayer(shade) }
        flash.opacity = 0
        icon.contentTintColor = .labelColor
        number.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold); number.alignment = .center
        for part in [icon, number] { part.setAccessibilityElement(false); part.cell?.setAccessibilityElement(false); addSubview(part) }   // 都由把手自己说
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        turn()
    }
    private func showCount() {
        let name = tr("拖放架，\(count) 张")
        number.stringValue = String(count)
        toolTip = name
        setAccessibilityLabel(name)
        setAccessibilityValue(String(count))
        NSAccessibility.post(element: self, notification: .valueChanged)
    }
    private func turn() {
        let corners: CACornerMask = isOnRight ? [.layerMinXMinYCorner, .layerMinXMaxYCorner] : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        for part in [layer, tint, flash] { part?.maskedCorners = corners }
    }
    override func updateLayer() {
        super.updateLayer()
        layer?.shadowOpacity = 0   // 窗口与底板一样大，阴影交给系统
        CATransaction.begin(); CATransaction.setDisableActions(true)
        tint.backgroundColor = (isPressed ? NSColor.secondarySystemFill : isHovered ? .tertiarySystemFill : .clear).cgColor
        flash.backgroundColor = NSColor.controlAccentColor.cgColor
        CATransaction.commit()
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        tint.frame = bounds; flash.frame = bounds
        CATransaction.commit()
        let size = number.fittingSize
        icon.frame = CGRect(x: 0, y: bounds.midY + 1, width: bounds.width, height: 18)
        number.frame = CGRect(x: 0, y: bounds.midY - 3 - size.height, width: bounds.width, height: size.height)
    }
    /// 来了新图而没展开。只变颜色，不动，「减弱动态效果」开着时也闪。
    func blink() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.7; fade.toValue = 0; fade.duration = 0.7
        flash.add(fade, forKey: "blink")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { isPressed = true }
    override func mouseUp(with event: NSEvent) {
        isPressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { press() }
    }
    private func press() { isHovered = false; onPress() }   // 随即藏起，收不到指针移出
    override func accessibilityPerformPress() -> Bool { press(); return true }
}
