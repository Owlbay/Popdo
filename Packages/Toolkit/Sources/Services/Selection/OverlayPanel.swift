import AppKit
import Words

/// 盖住一整块屏幕的不激活面板：能收键盘，但原应用始终是前台，收起后焦点自然回去。
final class OverlayPanel: NSPanel {
    let overlay: OverlayView
    private let isUnseen: Bool
    init(screen: SelectionScreen, picture: CGImage?, isUnseen: Bool = false) {
        self.isUnseen = isUnseen
        overlay = OverlayView(screen: screen, picture: picture)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = tr("截图选区")
        contentView = overlay
        initialFirstResponder = overlay
        // 高于菜单栏、程序坞和已展开的菜单；与菜单同级，工具栏自己弹出的菜单才能排在它上面。
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        allowsToolTipsWhenApplicationIsInactive = true   // 选区出现时本应用不在前台
    }
    override var canBecomeKey: Bool { true }
    override func orderFrontRegardless() { if !isUnseen { super.orderFrontRegardless() } }
    override func makeKey() { if !isUnseen { super.makeKey() } }
    override func makeKeyAndOrderFront(_ sender: Any?) { if !isUnseen { super.makeKeyAndOrderFront(sender) } }
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let isAccepted = super.makeFirstResponder(responder)
        // 文字框有光标，不另画焦点框。
        if let toolbar = overlay.toolbar { toolbar.focused = (firstResponder as? NSView).flatMap { $0.isDescendant(of: toolbar) && !($0 is NSTextView) ? $0 : nil } }
        return isAccepted
    }
    /// 使用方重排工具栏时，有焦点的按钮可能被撤走，焦点落到窗口上，按键就没人理了。
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, firstResponder === self { _ = makeFirstResponder(overlay) }
        super.sendEvent(event)
    }
    /// 系统默认会把窗口推到菜单栏下面。
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    func dismiss() {
        overlay.send = { _ in }
        overlay.picture = nil
        close()
    }
}
