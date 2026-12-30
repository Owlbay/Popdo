import AppKit
import CaptureCommon
import Contracts
import Look
import Words

/// 完成窗的一扇窗。组件只认它，测试给不显示的替身。
@MainActor protocol DonePresenting: AnyObject {
    /// 显示并拿到键盘；已经开着就回到最前。
    func show()
    /// 收起，不再询问。
    func close()
}
/// 窗口里的按键与关闭按钮要做的事。
@MainActor protocol DoneCommands: AnyObject {
    func save()
    func copyImage()
    /// 用户要关窗；要不要问、最后关不关由它定。
    func requestClose()
}

/// 完成窗里的内容：52 点顶栏、左侧概览、右侧正文，正文下缘浮着一句结果。
final class DoneView: NSView {
    static let size = CGSize(width: 900, height: 560)
    private static let headHeight: CGFloat = 52
    let overview = LongOverview(), page: LongPage
    private let head = NSView(), size: NSTextField, note: NSTextField?, scroll = NSScrollView(), headLine = Fill(.separatorColor)
    private var strip: StatusStrip?

    /// - Parameter note: 写在尺寸旁边的一句，如「超过单张上限，只能分段保存」。
    init(_ picture: LongPicture, owner: Owner, note: String?) {
        page = LongPage(picture, owner: owner)
        let dimensions = picture.format.dimensions(picture.height)
        size = Self.label("\(dimensions.width) × \(dimensions.height)"); self.note = note.map(Self.label)
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        head.setAccessibilityElement(true); head.setAccessibilityRole(.toolbar); head.setAccessibilityLabel(tr("长截图"))
        ([Fill(.topBar), size] + [self.note].compactMap(\.self) + [headLine]).forEach(head.addSubview)
        self.note?.lineBreakMode = .byTruncatingTail
        overview.imageSize = CGSize(width: picture.width, height: picture.height); overview.seams = picture.seams
        overview.onMove = { [weak self] in self?.page.scroll(toRow: $0) }
        page.onScroll = { [weak self] in self?.overview.visible = $0 }
        overview.isHidden = picture.format.horizontal
        scroll.hasHorizontalScroller = picture.format.horizontal
        scroll.hasVerticalScroller = !picture.format.horizontal; scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false   // 系统按标题栏的高度多留一截，顶栏已经让过了
        scroll.backgroundColor = .stage
        scroll.documentView = page
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        [overview, scroll, head].forEach(addSubview)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    @objc private func moved() { page.scrolled() }
    private static func label(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        label.textColor = .quiet
        return label
    }

    /// 顶栏右侧的按钮，从左到右。写字的按钮左边多空一些。
    var buttons: [NSControl] = [] {
        didSet {
            for old in oldValue where !buttons.contains(old) { old.removeFromSuperview() }
            for button in buttons where button.superview !== head { head.addSubview(button) }
            needsLayout = true
        }
    }
    /// 正文上的一句结果。
    var toast: StatusStrip.Content? {
        didSet {
            if let toast, let strip { strip.content = toast; needsLayout = true; return }
            strip?.removeFromSuperview()
            strip = toast.map { StatusStrip($0, kind: .line) }
            if let strip { addSubview(strip); strip.speak() }
            needsLayout = true
        }
    }
    /// 可用键盘停留的，按看到的次序。
    var stops: [NSView] { [page] + (buttons + [strip].compactMap(\.self)).flatMap(\.keyStops) }

    override func layout() {
        super.layout()
        let top = Self.headHeight, side = overview.isHidden ? 0 : LongOverview.width
        head.frame = CGRect(x: 0, y: 0, width: bounds.width, height: top)
        head.subviews[0].frame = head.bounds
        headLine.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 1)
        overview.frame = CGRect(x: 0, y: top, width: side, height: bounds.height - top)
        scroll.frame = CGRect(x: side, y: top, width: bounds.width - side, height: bounds.height - top)
        if overview.isHidden { page.fit(scroll.contentSize.height) }
        else if page.frame.width != scroll.contentSize.width { page.fit(scroll.contentSize.width) } else { page.scrolled() }

        var right = bounds.width - 12
        for button in buttons.reversed() {
            let size = button.intrinsicContentSize
            button.frame = CGRect(x: right - size.width, y: (top - size.height) / 2, width: size.width, height: size.height)
            right -= size.width + (size.width > 36 ? 8 : 2)
        }
        // 全屏时红绿灯不在这一行。
        let lights = window?.styleMask.contains(.fullScreen) == true ? nil : window?.standardWindowButton(.zoomButton)
        var left = lights.map { $0.convert($0.bounds, to: head).maxX + 16 } ?? 16
        for label in [size, note].compactMap(\.self) {
            let fitting = label.fittingSize
            label.frame = CGRect(x: left, y: ((top - fitting.height) / 2).rounded(), width: max(0, min(fitting.width, right - left - 10)), height: fitting.height)
            left += fitting.width + 10
        }
        if let strip {
            strip.limit = bounds.width - side - 24
            let size = strip.intrinsicContentSize
            strip.frame = CGRect(x: side + ((bounds.width - side - size.width) / 2).rounded(), y: bounds.height - 14 - size.height, width: size.width, height: size.height)
        }
    }
    // 顶栏盖在真正的标题栏上，拖动与双击归窗口自己的那一套。
    override var mouseDownCanMoveWindow: Bool { true }

    /// 铺一种颜色，跟随外观。
    private final class Fill: NSView {
        private let color: NSColor
        init(_ color: NSColor) { self.color = color; super.init(frame: .zero); setAccessibilityElement(false) }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override func draw(_ dirtyRect: NSRect) { color.setFill(); bounds.fill() }
    }
}

/// 正式的窗口：900 × 560，顶栏与红绿灯同一行。⌘S 保存、⌘C 复制、⌘W 与 Esc 关闭，Tab 在正文与按钮间轮转。
final class DoneWindow: NSWindow, NSWindowDelegate, DonePresenting {
    private weak var commands: (any DoneCommands)?
    private let view: DoneView, ring = FocusRing()
    private var focusChanges: NSKeyValueObservation?

    init(_ view: DoneView, commands: any DoneCommands) {
        self.view = view; self.commands = commands
        super.init(contentRect: CGRect(origin: .zero, size: DoneView.size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        title = tr("长截图")
        delegate = self
        isReleasedWhenClosed = false
        isRestorable = false   // 否则系统会把画面存进「已保存的应用程序状态」
        tabbingMode = .disallowed
        titlebarAppearsTransparent = true; titleVisibility = .hidden; titlebarSeparatorStyle = .none
        toolbarStyle = .unified; toolbar = NSToolbar()   // 空的统一工具栏把红绿灯放到 52 点顶栏的中线上
        isMovableByWindowBackground = true
        contentView = view
        contentMinSize = CGSize(width: 640, height: 420)
        initialFirstResponder = view.page
        focusChanges = observe(\.firstResponder) { [weak self] _, _ in MainActor.assumeIsolated { self?.ring.move(to: self?.firstResponder as? NSControl) } }
    }
    func show() {
        if !isVisible {
            center()
            // 几扇一起开时错开，看得出有几扇。
            let others = NSApp.windows.count { $0 is DoneWindow && $0 !== self && $0.isVisible }
            setFrameOrigin(CGPoint(x: frame.minX + CGFloat(others % 8) * 24, y: frame.minY - CGFloat(others % 8) * 24))
        }
        if isMiniaturized { deminiaturize(nil) }
        NSApp.comeForward()
        makeKeyAndOrderFront(nil)
    }
    override func close() { focusChanges = nil; super.close() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { commands?.requestClose(); return false }
    // 全屏时系统把带工具栏的标题栏单独盖在最上面，会挡住顶栏。
    func windowWillEnterFullScreen(_ notification: Notification) { toolbar = nil }
    func windowDidExitFullScreen(_ notification: Notification) { toolbar = NSToolbar(); view.needsLayout = true }

    /// 主菜单的「拷贝」。
    @objc func copy(_ sender: Any?) { commands?.copyImage() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil, event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
            switch event.charactersIgnoringModifiers {
            case "s": commands?.save(); return true
            case "c": commands?.copyImage(); return true
            case "w": commands?.requestClose(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
    override func sendEvent(_ event: NSEvent) {
        // 在分发之前接：没开「键盘导航」时按钮会把这几个键吞掉。
        if event.type == .keyDown, handle(event) { return }
        super.sendEvent(event)
    }
    private func handle(_ event: NSEvent) -> Bool {
        guard attachedSheet == nil, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return false }
        switch event.keyCode {
        case 48:
            let stops = view.stops, back = event.modifierFlags.contains(.shift), at = stops.firstIndex { $0 === firstResponder } ?? 0
            makeFirstResponder(stops[(at + (back ? -1 : 1) + stops.count) % stops.count])
        case 49, 36, 76:
            guard let focused = firstResponder as? NSControl else { return false }   // 在正文上，空格由它翻页
            if !event.isARepeat { focused.sendAction(focused.action, to: focused.target) }
        case 53: if !event.isARepeat { commands?.requestClose() }
        default: return false
        }
        return true
    }
}
