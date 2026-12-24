import AppKit

// 系统没开「键盘导航」时，Tab 只停在文本框上，按钮有了焦点也没有焦点框、不理会空格（都已实测）。
// 常用操作必须只用键盘也能做，所以这样的窗口自己在按钮间轮转焦点，共用的两样放在这里。

extension NSView {
    /// 里面看得见、可用的控件，按摆放的次序。
    public var keyStops: [NSControl] {
        if isHidden { return [] }
        if let control = self as? NSControl, control.acceptsFirstResponder { return control.isEnabled ? [control] : [] }
        return subviews.flatMap(\.keyStops)
    }
}

/// 补画的焦点框。贴在有焦点的控件里面，因此跟着它移动、改大小和消失。
public final class FocusRing: NSView {
    private static let width: CGFloat = 3
    public init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.borderWidth = Self.width
        autoresizingMask = [.width, .height]
    }
    @available(*, unavailable) public required init?(coder: NSCoder) { fatalError() }
    /// - Parameter control: nil 即收起。开了「键盘导航」由系统画，这里也收起，免得画两个。
    public func move(to control: NSControl?) {
        let isNeeded = !NSApp.isFullKeyboardAccessEnabled
        control?.focusRingType = isNeeded ? .none : .default
        guard let control, isNeeded else { return removeFromSuperview() }
        if superview === control { return }
        frame = control.bounds.insetBy(dx: -Self.width, dy: -Self.width)
        layer?.cornerRadius = ((control as? FloatingBarButton)?.corner ?? 6) + Self.width
        control.addSubview(self)
    }
    public override var wantsUpdateLayer: Bool { true }
    public override func updateLayer() { layer?.borderColor = NSColor.keyboardFocusIndicatorColor.withAlphaComponent(1).cgColor }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
