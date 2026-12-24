import AppKit

/// 浮在别的应用上面的一小块面板。不激活本应用，用户原来的应用始终在前台，收起后焦点自然回去。
/// 给旁白念的名字写在 `title`。
open class FloatingPanel: NSPanel {
    public struct Style: Sendable {
        /// 能收键盘，本应用仍不激活。
        public var takesKeyboard: Bool
        /// 不进截图与录屏。
        public var hidesFromCapture: Bool
        /// 这两项都要能收键盘才有意义。
        public var closesOnEscape: Bool, closesOnResign: Bool
        /// 内容自己带底板（`StatusStrip`、`FloatingBar`）时用内容的圆角。
        public var radius: CGFloat
        public init(takesKeyboard: Bool = false, hidesFromCapture: Bool = true, closesOnEscape: Bool = false, closesOnResign: Bool = false, radius: CGFloat = 14) {
            self.takesKeyboard = takesKeyboard; self.hidesFromCapture = hidesFromCapture
            self.closesOnEscape = closesOnEscape; self.closesOnResign = closesOnResign; self.radius = radius
        }
    }
    /// 除圆角外可随时改，如弹询问窗之前先关掉 `closesOnResign`。
    public var style: Style { didSet { sharingType = style.hidesFromCapture ? .none : .readOnly } }
    /// 不论怎么关的，每次 `show()` 之后只叫一次；在它里面再叫 `close()` 没有影响。从没显示过就关，也叫一次。
    public var onClose: () -> Void = {}
    private var isClosing = false, owesClose = true
    /// 摆放的规则与上次摆好后的左上角。用户拖走以后就不再照它摆。
    private var rule: ((CGSize) -> CGRect)?, placed: CGPoint?

    /// `content` 要靠约束或自身尺寸撑出大小。它不是底板时，这里给它垫一块。
    public init(content: NSView, style: Style = Style()) {
        self.style = style
        let plate = content as? FloatingPlate ?? FloatingPlate(radius: style.radius)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isOpaque = false; backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        allowsToolTipsWhenApplicationIsInactive = true   // 面板出现时本应用多半不在前台
        sharingType = style.hidesFromCapture ? .none : .readOnly
        if plate !== content {
            content.translatesAutoresizingMaskIntoConstraints = false
            plate.addSubview(content)
            NSLayoutConstraint.activate([content.leadingAnchor.constraint(equalTo: plate.leadingAnchor), content.trailingAnchor.constraint(equalTo: plate.trailingAnchor),
                                         content.topAnchor.constraint(equalTo: plate.topAnchor), content.bottomAnchor.constraint(equalTo: plate.bottomAnchor)])
        }
        plate.isPanel = true
        contentView = plate
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSWindow.didResizeNotification, object: self)
        fit()
    }
    open override var canBecomeKey: Bool { style.takesKeyboard }
    open override var canBecomeMain: Bool { false }

    /// 显示。收键盘的面板同时拿到键盘。
    public func show() {
        fit()
        if !isVisible { (contentView as? StatusStrip)?.speak() }
        owesClose = true
        appear()
    }
    /// 真正上屏的一步，测试里换掉。
    func appear() { if style.takesKeyboard { makeKeyAndOrderFront(nil) } else { orderFrontRegardless() } }
    /// 关闭时会失去键盘，那一下不能再关一次。
    open override func close() {
        if isClosing { return }
        isClosing = true
        super.close()
        isClosing = false
        guard owesClose else { return }
        owesClose = false
        onClose()
    }

    // MARK: 摆放

    /// 贴在目标外侧下缘、左边对齐，放不下就贴内侧。`rect` 是全局坐标，左下角为原点。
    public func place(below rect: CGRect, gap: CGFloat = 14) {
        func shared(_ screen: NSScreen) -> CGFloat { let common = screen.frame.intersection(rect); return common.isNull ? 0 : common.width * common.height }
        guard let area = NSScreen.screens.max(by: { shared($0) < shared($1) })?.visibleFrame else { return }
        place { Self.below(rect, size: $0, gap: gap, in: area) }
    }
    /// 与搜索面板同一处：指针所在屏幕，居中偏上。会往下长的面板给出 `tallest`，长到最高也不落到屏幕外。
    public func placeAsPanel(tallest: CGFloat = 0) {
        let mouse = NSEvent.mouseLocation
        guard let area = (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? .main)?.visibleFrame else { return }
        place { Self.asPanel($0, tallest: tallest, in: area) }
    }
    /// 别的位置：给出尺寸，返回放在哪里。内容变大变小时会再问一次。
    public func place(_ rule: @escaping (CGSize) -> CGRect) {
        self.rule = rule
        contentView?.layoutSubtreeIfNeeded()
        settle(rule(contentView?.fittingSize ?? frame.size))
    }
    /// 大小跟上内容，照原来的规则重摆；用户拖走过就只让左上角不动。
    /// SwiftUI 内容与 `StatusStrip` 变了尺寸会自动跟上，别的内容变了以后叫一次。
    public func fit() {
        contentView?.layoutSubtreeIfNeeded()
        guard let size = contentView?.fittingSize else { return }
        if let rule, isInPlace { settle(rule(size)) }
        else if size != frame.size { setFrame(CGRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: isVisible) }
    }
    private func settle(_ frame: CGRect) {
        placed = nil   // 免得改大小时 resized 又摆一遍
        setFrame(frame, display: isVisible)
        placed = CGPoint(x: self.frame.minX, y: self.frame.maxY)
        invalidateShadow()
    }
    /// 比左上角而不是原点：内容撑大窗口时 AppKit 会自己改大小，保持的是左上角。窗口会取整，差不到 1 点不算拖走。
    private var isInPlace: Bool { placed.map { abs($0.x - frame.minX) < 1 && abs($0.y - frame.maxY) < 1 } ?? false }
    @objc private func resized() {
        // 只挪位置。规则给的大小若与内容不合，在这里改大小会和 AppKit 来回争。
        if let rule, isInPlace { setFrameOrigin(rule(frame.size).origin); placed = CGPoint(x: frame.minX, y: frame.maxY) }
        invalidateShadow()
    }

    /// 离屏幕边至少留 10 点。
    public nonisolated static func below(_ target: CGRect, size: CGSize, gap: CGFloat = 14, in area: CGRect) -> CGRect {
        let room = area.insetBy(dx: 10, dy: 10), outside = target.minY - gap - size.height
        let y = outside >= room.minY ? outside : max(target.minY, area.minY) + gap
        return CGRect(x: max(room.minX, min(target.minX, room.maxX - size.width)), y: max(room.minY, min(y, room.maxY - size.height)), width: size.width, height: size.height)
    }
    public nonisolated static func asPanel(_ size: CGSize, tallest: CGFloat = 0, in area: CGRect) -> CGRect {
        let top = max(area.minY + max(tallest, size.height), (area.maxY - area.height * 0.2).rounded())
        return CGRect(x: (area.midX - size.width / 2).rounded(), y: top - size.height, width: size.width, height: size.height)
    }

    // MARK: 收起

    open override func resignKey() { super.resignKey(); if style.closesOnResign { close() } }
    open override func keyDown(with event: NSEvent) { if event.keyCode == 53, style.closesOnEscape { cancelOperation(nil) } else { super.keyDown(with: event) } }
    /// 组词时输入法没用掉的 Esc 也会传到这里。
    open override func cancelOperation(_ sender: Any?) { if style.closesOnEscape, (firstResponder as? NSTextView)?.hasMarkedText() != true { close() } }
}
