import AppKit
import Look
import Words

/// 结果窗的一扇窗。组件只认它，测试给不显示的替身。
@MainActor public protocol ResultPresenting: AnyObject {
    /// 显示并拿到键盘；已经开着就回到最前。
    func show()
    /// 收起，不再询问。
    func close()
}
/// 窗口里的按键与关闭按钮要做的事。
@MainActor public protocol ResultCommands: AnyObject {
    func save()
    func togglePlay()
    /// 用户要关窗；要不要问、最后关不关由它定。
    func requestClose()
}

/// 结果窗的骨架：顶栏、画布、可有可无的右侧栏、底部一条，画布下缘浮着一句结果。录屏与录动图各填自己的内容。
public final class ResultView: NSView {
    public static let headHeight: CGFloat = 52
    private let head = NSView(), title: NSTextField, detail: NSTextField, stage: NSView, canvas = NSView(), foot: NSView, side: NSView?, footHeight: CGFloat
    /// 画面的宽高比与最宽多少；两样都由内容定。
    private let ratio: CGFloat, widest: CGFloat
    private var toastView: StatusStrip?
    private var lines: [NSView] = []

    /// - Parameters:
    ///   - stage: 画面，按 `ratio`（宽除以高）居中，至多 `widest` 宽。
    ///   - side: 右侧栏，自己定宽。
    ///   - foot: 底部的播放条或取段条。
    public init(title: String, detail: String, stage: NSView, ratio: CGFloat, widest: CGFloat = 600, side: NSView? = nil, foot: NSView, footHeight: CGFloat = PlaybackBar.height) {
        self.title = recordLabel(title, 13, .semibold); self.detail = recordLabel(detail, 12, .regular, .quiet)
        self.stage = stage; self.ratio = ratio; self.widest = widest; self.side = side; self.foot = foot; self.footHeight = footHeight
        super.init(frame: CGRect(x: 0, y: 0, width: 900, height: 530))
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.22); shadow.shadowBlurRadius = 14; shadow.shadowOffset = CGSize(width: 0, height: -2)
        stage.wantsLayer = true; stage.shadow = shadow
        lines = (0..<3).map { _ in Fill(.separatorColor) }
        [Fill(.stage)].forEach(canvas.addSubview)
        canvas.addSubview(stage)
        canvas.clipsToBounds = true
        head.setAccessibilityElement(true); head.setAccessibilityRole(.toolbar); head.setAccessibilityLabel(tr("录制结果"))
        [Fill(.topBar), self.title, self.detail].forEach(head.addSubview)
        self.detail.lineBreakMode = .byTruncatingTail
        ([canvas, head, footPlate, foot] + [side].compactMap(\.self) + lines).forEach(addSubview)
    }
    @available(*, unavailable) public required init?(coder: NSCoder) { fatalError() }
    private let footPlate: NSView = Fill(.topBar)
    public override var isFlipped: Bool { true }

    public var detailText: String { get { detail.stringValue } set { detail.stringValue = newValue; needsLayout = true } }
    /// 顶栏右侧的按钮，从左到右。写字的按钮左边多空一些。
    public var buttons: [NSView] = [] {
        didSet {
            for old in oldValue where !buttons.contains(old) { old.removeFromSuperview() }
            for button in buttons where button.superview !== head { head.addSubview(button) }
            needsLayout = true
        }
    }
    /// 画布上的一句结果。
    public var toast: StatusStrip.Content? {
        didSet {
            toastView?.removeFromSuperview()
            toastView = toast.map { StatusStrip($0, kind: .line) }
            if let toastView { canvas.addSubview(toastView); toastView.speak() }
            needsLayout = true
        }
    }
    /// 可用键盘停留的，按看到的次序。
    public var stops: [NSControl] { (buttons + [toastView, side, foot].compactMap(\.self)).flatMap(\.keyStops) }

    public override func layout() {
        super.layout()
        let width = bounds.width, bottom = bounds.height - footHeight, sideWidth = side?.fittingSize.width ?? 0
        head.frame = CGRect(x: 0, y: 0, width: width, height: Self.headHeight)
        canvas.frame = CGRect(x: 0, y: Self.headHeight, width: width - sideWidth, height: bottom - Self.headHeight)
        side?.frame = CGRect(x: width - sideWidth, y: Self.headHeight, width: sideWidth, height: bottom - Self.headHeight)
        foot.frame = CGRect(x: 0, y: bottom, width: width, height: footHeight)
        footPlate.frame = foot.frame
        lines[0].frame = CGRect(x: 0, y: Self.headHeight - 1, width: width, height: 1)
        lines[1].frame = CGRect(x: 0, y: bottom, width: width, height: 1)
        lines[2].frame = CGRect(x: width - sideWidth, y: Self.headHeight, width: sideWidth > 0 ? 1 : 0, height: bottom - Self.headHeight)
        for plate in head.subviews.prefix(1) + canvas.subviews.prefix(1) { plate.frame = plate.superview!.bounds }

        var right = width - 12
        for button in buttons.reversed() {
            let size = button.intrinsicContentSize
            button.frame = CGRect(x: right - size.width, y: (head.bounds.height - size.height) / 2, width: size.width, height: size.height)
            right -= size.width + (size.width > 36 ? 10 : 4)
        }
        // 全屏时红绿灯不在这一行。
        let lights = window?.styleMask.contains(.fullScreen) == true ? nil : window?.standardWindowButton(.zoomButton)
        let left = lights.map { $0.convert($0.bounds, to: head).maxX + 20 } ?? 16, name = title.fittingSize, note = detail.fittingSize
        title.frame = CGRect(x: left, y: ((head.bounds.height - name.height) / 2).rounded(), width: name.width, height: name.height)
        detail.frame = CGRect(x: title.frame.maxX + 10, y: ((head.bounds.height - note.height) / 2).rounded(), width: max(0, min(note.width, right - title.frame.maxX - 20)), height: note.height)

        // 画面四周至少留 24 点，按比例居中。
        let room = canvas.bounds.insetBy(dx: 24, dy: 24), fit = min(widest, room.width, room.height * ratio)
        stage.frame = CGRect(x: ((canvas.bounds.width - fit) / 2).rounded(), y: ((canvas.bounds.height - fit / ratio) / 2).rounded(), width: fit.rounded(), height: (fit / ratio).rounded())
        if let toastView {
            toastView.limit = canvas.bounds.width - 24
            let size = toastView.fittingSize
            toastView.frame = CGRect(x: ((canvas.bounds.width - size.width) / 2).rounded(), y: 12, width: size.width, height: size.height)
        }
    }
    /// 铺一种颜色，跟随外观。
    private final class Fill: NSView {
        private let color: NSColor
        init(_ color: NSColor) { self.color = color; super.init(frame: .zero); setAccessibilityElement(false) }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override func draw(_ dirtyRect: NSRect) { color.setFill(); bounds.fill() }
    }
}

/// 正式的窗口：900 × 530，顶栏与红绿灯同一行。⌘S 保存、空格播放、⌘W 与 Esc 关闭，Tab 在控件间轮转。
public final class ResultWindow: NSWindow, NSWindowDelegate, ResultPresenting {
    private weak var commands: (any ResultCommands)?
    private let view: ResultView, ring = FocusRing()
    private var focusChanges: NSKeyValueObservation?

    public init(_ view: ResultView, title: String, commands: any ResultCommands) {
        self.view = view; self.commands = commands
        super.init(contentRect: CGRect(x: 0, y: 0, width: 900, height: 530), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        self.title = title
        delegate = self
        isReleasedWhenClosed = false
        isRestorable = false   // 否则系统会把画面存进「已保存的应用程序状态」
        tabbingMode = .disallowed
        titlebarAppearsTransparent = true; titleVisibility = .hidden; titlebarSeparatorStyle = .none
        toolbarStyle = .unified; toolbar = NSToolbar()   // 空的统一工具栏把红绿灯放到 52 点顶栏的中线上
        isMovableByWindowBackground = true
        contentView = view
        contentMinSize = CGSize(width: 640, height: 420)
        focusChanges = observe(\.firstResponder) { [weak self] _, _ in MainActor.assumeIsolated { self?.placeRing() } }
    }
    private func placeRing() { ring.move(to: firstResponder as? NSControl) }

    public func show() {
        if !isVisible {
            center()
            // 几扇一起开时错开，看得出有几扇。
            let others = NSApp.windows.count { $0 is ResultWindow && $0 !== self && $0.isVisible }
            setFrameOrigin(CGPoint(x: frame.minX + CGFloat(others % 8) * 24, y: frame.minY - CGFloat(others % 8) * 24))
        }
        NSApp.comeForward()
        makeKeyAndOrderFront(nil)
    }
    public override func close() { focusChanges = nil; super.close() }
    public func windowShouldClose(_ sender: NSWindow) -> Bool { commands?.requestClose(); return false }
    // 全屏时系统把带工具栏的标题栏单独盖在最上面，会挡住顶栏。
    public func windowWillEnterFullScreen(_ notification: Notification) { toolbar = nil }
    public func windowDidExitFullScreen(_ notification: Notification) { toolbar = NSToolbar(); view.needsLayout = true }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil, event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
            switch event.charactersIgnoringModifiers {
            case "s": commands?.save(); return true
            case "w": commands?.requestClose(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
    public override func sendEvent(_ event: NSEvent) {
        // 在分发之前接：没开「键盘导航」时按钮会把这几个键吞掉。
        if event.type == .keyDown, handle(event) { return }
        super.sendEvent(event)
    }
    private func handle(_ event: NSEvent) -> Bool {
        guard attachedSheet == nil, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return false }
        // 空格与回车只替能按的控件按下。滑块与取段条按不得：前者的 `action` 是改位置，后者没有。
        let focused = firstResponder as? NSControl, pressed = focused.flatMap { $0 is NSSlider || $0.action == nil ? nil : $0 }
        switch event.keyCode {
        case 48:
            let stops = view.stops
            guard !stops.isEmpty else { return false }
            let back = event.modifierFlags.contains(.shift), at = stops.firstIndex { $0 === focused }
            makeFirstResponder(stops[at.map { ($0 + (back ? -1 : 1) + stops.count) % stops.count } ?? (back ? stops.count - 1 : 0)])
        case 49:
            if event.isARepeat { return true }
            if let pressed { pressed.sendAction(pressed.action, to: pressed.target) } else { commands?.togglePlay() }
        case 36, 76:
            guard let pressed, !event.isARepeat else { return false }
            pressed.sendAction(pressed.action, to: pressed.target)
        case 53: if !event.isARepeat { commands?.requestClose() }
        default: return false
        }
        return true
    }
}
