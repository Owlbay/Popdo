import AppKit
import Look
import Words

/// 架子的浮窗。平时不接键盘，原应用始终在前台；用户用命令要了键盘才接。
/// 窗口与内容一样大，阴影交给系统。透明处不接鼠标靠的是系统对透明窗口的默认做法，所以不能给它设 `ignoresMouseEvents`，
/// 设过一次（哪怕设回 false）透明处就也接了：拖出时要让开，让完由 `ShelfFloat` 换一扇新的。
final class ShelfPanel: NSPanel {
    var takesKeys = false
    /// 返回 false 即没用上，照系统的来。
    var onKey: (ShelfKey) -> Bool = { _ in false }
    /// 失去键盘；鼠标按下以后。
    var onBlur: () -> Void = {}, onPress: () -> Void = {}

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        title = tr("拖放架")
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        canHide = false
        isOpaque = false; backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        allowsToolTipsWhenApplicationIsInactive = true   // 用架子时本应用不在前台
        setAccessibilitySubrole(.floatingWindow)
    }
    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func resignKey() { super.resignKey(); onBlur() }
    override func sendEvent(_ event: NSEvent) {
        super.sendEvent(event)
        if event.type == .leftMouseDown || event.type == .rightMouseDown { onPress() }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { press(event) || super.performKeyEquivalent(with: event) }
    override func keyDown(with event: NSEvent) { if !press(event) { super.keyDown(with: event) } }
    /// 按住不放只对换图有用：否则按住 ⌫ 会把架子清空。
    private func press(_ event: NSEvent) -> Bool { takesKeys && event.type == .keyDown && ShelfKey(event).map { event.isARepeat && !$0.isMove || onKey($0) } == true }
}

/// 键盘在架子上时认得的键。清单里的 `shelf` 作用域照这里登记。
enum ShelfKey {
    case up, down, left, right, copy, save, remove, menu, leave
    var isMove: Bool { switch self { case .up, .down, .left, .right: true; default: false } }

    init?(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if modifiers == .command {
            switch event.charactersIgnoringModifiers { case "c": self = .copy; case "s": self = .save; case "k": self = .menu; default: return nil }
        } else if modifiers.isEmpty {
            switch event.keyCode {
            case 126: self = .up
            case 125: self = .down
            case 123: self = .left
            case 124: self = .right
            case 36, 76: self = .copy
            case 51: self = .remove
            case 110: self = .menu   // Windows 键盘上的菜单键
            case 53: self = .leave
            default: return nil
            }
        } else { return nil }
    }
}

/// 压在图上、摆在架子边的小按钮：一块浮条的底，一个图标。名称在悬停提示与旁白里。
final class ShelfTool: FloatingPlate {
    static let size = CGSize(width: 28, height: 24)
    let button: FloatingBarButton

    init(_ name: String, symbol: String, key: String? = nil, run: @escaping () -> Void) {
        button = Face(name, symbol: symbol, key: key, run: run)
        super.init(radius: 7, elevation: .label)
        button.image = button.image?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        button.frame = CGRect(origin: .zero, size: Self.size)
        frame.size = Self.size
        addSubview(button)
    }
    /// 收起整个架子。
    static func fold(_ symbol: String, run: @escaping () -> Void) -> ShelfTool {
        ShelfTool(tr(key: .init("shelf.collapse", defaultValue: "收起", comment: "把展开的拖放架收起来：卡片收成屏幕边的把手，晾衣绳整条收走")), symbol: symbol, run: run)
    }
    private final class Face: FloatingBarButton {
        override var intrinsicContentSize: NSSize { ShelfTool.size }
        override var corner: CGFloat { 7 }
    }
}
