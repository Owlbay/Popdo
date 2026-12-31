import AppKit
import Contracts
import Look
import Observation

/// 校对窗口的显示。流程只认这个协议，测试换成不建窗的替身。
@MainActor protocol ReviewPresenting: AnyObject {
    /// 显示并带到前面。已经开着就只带到前面。
    func show()
    func close()
}

/// 复制走响应链：主菜单的 ⌘C 不论焦点在哪一行、哪个按钮，最终都到这里。
final class ReviewWindow: NSWindow {
    weak var controller: ReviewController?
    @objc func copy(_ sender: Any?) { controller?.model.copy() }
    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(copy(_:)) ? controller?.model.canSend == true : super.validateMenuItem(item)
    }
    /// ⌘⏎ 复制，正在改字时也有效。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard attachedSheet == nil, event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command, [36, 76].contains(event.keyCode) else { return false }
        controller?.model.copy()
        return true
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, controller?.handleFocus(event) == true { return }
        super.sendEvent(event)
    }
}

@MainActor final class ReviewController: NSObject, NSWindowDelegate, ReviewPresenting {
    static let size = CGSize(width: 900, height: 440), minimum = CGSize(width: 640, height: 360)
    let model: ReviewModel, window: ReviewWindow, topBar: ReviewTopBar, body: ReviewBody
    private let onClose: () -> Void, cascade: Int
    private let ring = FocusRing()
    private var focusChanges: NSKeyValueObservation?
    /// 上一次念出来的话。
    private var spoken: String?
    /// 窗口看得见吗。
    lazy var isSeen: () -> Bool = { [window] in window.isVisible }
    /// 让旁白读出来。
    var announce: (String) -> Void = {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: $0, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// - Parameter cascade: 已经开着几扇，后开的往右下错开。
    /// - Parameter onClose: 用户关了窗口。
    init(_ model: ReviewModel, cascade: Int, onClose: @escaping () -> Void) {
        self.model = model; self.onClose = onClose; self.cascade = cascade
        topBar = ReviewTopBar(model); body = ReviewBody(model)
        window = ReviewWindow(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        window.controller = self
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.title = Wording.windowTitle(model.origin)
        window.tabbingMode = .disallowed
        window.isRestorable = false   // 否则系统会把窗口画面存进「已保存的应用程序状态」
        window.collectionBehavior = [.fullScreenPrimary]
        // 空的统一工具栏把红绿灯放到 52 点顶栏的中线上。
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.toolbarStyle = .unified
        window.toolbar = NSToolbar()
        window.contentView = Self.stack(topBar, body)
        window.backgroundColor = .page   // 右栏自己不铺底
        window.contentMinSize = Self.minimum
        body.table.onLeave = { [weak self] in self?.leaveTable($0) }
        // 按钮停用、撤走时系统自己换焦点，不经过 makeFirstResponder，所以盯着属性。
        focusChanges = window.observe(\.firstResponder) { [weak self] _, _ in MainActor.assumeIsolated { self?.focusMoved() } }
        follow()
    }
    static func stack(_ topBar: ReviewTopBar, _ body: ReviewBody) -> NSView {
        let root = NSView(), rule = NSBox()
        rule.boxType = .separator
        for view in [topBar, rule, body] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
            NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: root.leadingAnchor), view.trailingAnchor.constraint(equalTo: root.trailingAnchor)])
        }
        NSLayoutConstraint.activate([topBar.topAnchor.constraint(equalTo: root.topAnchor), topBar.heightAnchor.constraint(equalToConstant: ReviewTopBar.height),
                                     rule.bottomAnchor.constraint(equalTo: topBar.bottomAnchor), rule.heightAnchor.constraint(equalToConstant: 1),
                                     body.topAnchor.constraint(equalTo: topBar.bottomAnchor), body.bottomAnchor.constraint(equalTo: root.bottomAnchor)])
        return root
    }

    /// 读到的状态一变就再来一遍，直到窗口没了。
    private func follow() {
        withObservationTracking { update() } onChange: { [weak self] in Task { @MainActor in self?.follow() } }
    }
    private func update() {
        guard !model.isClosed else { return }
        let table = body.table, hadFocus = window.firstResponder === table || window.firstResponder === window
        topBar.update()
        body.update()
        if hadFocus, let home = body.home, window.firstResponder !== home { window.makeFirstResponder(home) }
        if let focused = model.focused, let row = model.rows.first(where: { $0.id == focused }) { body.original.reveal(row) }
        speak()
    }
    /// 状态换了念一次。进度只有数字在变，不念。窗口显示出来之前不算念过，`show()` 会补上。
    func speak() {
        guard let text = model.spoken else { spoken = nil; return }
        guard text != spoken, isSeen() else { return }
        spoken = text
        announce(text)
    }

    func show() {
        if !window.isVisible {
            let room = NSScreen.main?.visibleFrame ?? CGRect(origin: .zero, size: Self.size), step = CGFloat(cascade % 8) * 24
            let size = CGSize(width: min(Self.size.width, room.width), height: min(Self.size.height, room.height))
            let x = min(room.midX - size.width / 2 + step, room.maxX - size.width), y = max(room.midY - size.height / 2 - step, room.minY)
            window.setFrame(CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: size), display: false)
        }
        NSApp.comeForward()
        window.makeKeyAndOrderFront(nil)
        speak()
    }
    func close() {
        window.delegate = nil
        window.close()
        window.contentView = nil
    }
    func windowWillClose(_ notification: Notification) { onClose() }
    // 全屏时系统把带工具栏的标题栏做成单独一条盖在最上面，会挡住顶栏；这段时间先不要工具栏。
    func windowWillEnterFullScreen(_ notification: Notification) { setFullScreen(true) }
    func windowDidExitFullScreen(_ notification: Notification) { setFullScreen(false) }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { setFullScreen(false) }
    private func setFullScreen(_ isOn: Bool) {
        window.toolbar = isOn ? nil : NSToolbar()
        topBar.hasLights = !isOn
    }

    // MARK: 键盘焦点

    /// 键盘停着的按钮、分段或弹出菜单；在行上或正在打字时没有。
    private var focused: NSControl? {
        guard let control = window.firstResponder as? NSControl, control !== body.table, !(control is NSTextField) else { return nil }
        return control
    }
    private func focusMoved() {
        ring.move(to: focused)
        body.table.update()
    }
    private var stops: [NSView] { [body.home].compactMap(\.self) + body.stops + topBar.stops }
    private func leaveTable(_ isForward: Bool) { move(isForward ? 1 : -1) }
    private func move(_ by: Int) {
        let stops = stops
        guard !stops.isEmpty else { return }
        let at = stops.firstIndex { $0 === window.firstResponder } ?? (by > 0 ? -1 : 0)
        window.makeFirstResponder(stops[(at + by + stops.count) % stops.count])
    }
    /// 系统没开「键盘导航」时也能只用键盘：Tab 在行与各按钮之间轮转，空格、回车执行，Esc 关窗。返回是否已处理。
    func handleFocus(_ event: NSEvent) -> Bool {
        // 焦点在行上、按钮上还是正在改字都一样，先退出缩小范围。系统不会从这些地方送来 cancelOperation。
        if event.keyCode == 53, model.isCropping { model.isCropping = false; return true }
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return false }
        // 正在改字时 Esc 归那一行（回到改之前）和输入法；其余地方没有可退的了，就关窗。按住不放的重复 Esc 不算。
        if event.keyCode == 53, (window.firstResponder as? NSText)?.isFieldEditor != true {
            if window.attachedSheet == nil, !event.isARepeat { window.close() }
            return true
        }
        // 有焦点的按钮停用或撤走后，焦点落在窗口上，按键就没人接。
        guard focused != nil || window.firstResponder === window else { return false }
        switch event.keyCode {
        case 48: move(event.modifierFlags.contains(.shift) ? -1 : 1)
        case 49, 36, 76:
            guard let focused else { return false }
            if event.isARepeat { return true }
            if let segments = focused as? NSSegmentedControl {
                segments.selectedSegment = (segments.selectedSegment + 1) % segments.segmentCount
                segments.sendAction(segments.action, to: segments.target)
            } else { focused.performClick(nil) }
        default: return false
        }
        return true
    }
}
