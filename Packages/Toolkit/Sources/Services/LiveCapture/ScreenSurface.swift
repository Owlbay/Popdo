import AppKit
import Contracts
import Look
import Words

/// 黄框所在的窗口。不接鼠标，跟着目标走。
final class OutlinePanel: NSPanel {
    let art = FrameArt()
    /// 框画在目标外侧，四周留出的地方。
    static let room: CGFloat = 8
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .statusBar   // 录整块屏时框要画在菜单栏上面
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        hasShadow = false; isOpaque = false; backgroundColor = .clear
        animationBehavior = .none
        ignoresMouseEvents = true
        sharingType = .none
        let view = NSView()
        view.wantsLayer = true
        view.layer?.addSublayer(art)
        view.setAccessibilityElement(false)
        contentView = view
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    func show(_ style: LiveFrameStyle, at place: LivePlace, isWindow: Bool) {
        let isWhole = !isWindow && place.rect == place.screen.limit, target = place.global
        setFrame(isWhole ? target : target.insetBy(dx: -Self.room, dy: -Self.room), display: false)
        art.frame = CGRect(origin: .zero, size: frame.size)
        let look: FrameArt.Style? = switch style {
        case .solid: .live(isDashed: false, isWindow: isWindow)
        case .dashed: .live(isDashed: true, isWindow: isWindow)
        case .corners: .corners
        case .hidden: nil
        }
        art.show(look, isWhole ? art.bounds : art.bounds.insetBy(dx: Self.room, dy: Self.room), scale: backingScaleFactor)
    }
}

/// 正式的那一份：真的窗口。
@MainActor final class ScreenSurface: LiveSurface {
    private var panels: [FramingPanel] = [], framing: Framing?, watching: Subscription?
    private var outline: OutlinePanel?, place: LivePlace?
    private var control: (panel: FloatingPanel, anchor: LiveAnchor)?
    private var question: (panel: FloatingPanel, answer: (Bool) -> Void)?
    private var active: Int?, isAside = false

    // MARK: 取景

    func open(_ framing: Framing) {
        self.framing = framing
        panels = framing.screens.indices.map { FramingPanel(framing, screen: $0) }
        watching = framing.changes.observe { [weak self] in self?.render() }
        show()
    }
    private func render() {
        panels.forEach { $0.view.render() }
        // 键盘跟着准备条走。
        if let framing, framing.active != active, !isAside { active = framing.active; panels[framing.active].makeKey() }
    }
    private func show() {
        panels.forEach { $0.orderFrontRegardless() }
        guard let framing else { return }
        active = framing.active
        panels[framing.active].makeKey()
    }
    func setAside(_ isAside: Bool) {
        guard isAside != self.isAside else { return }
        self.isAside = isAside
        if isAside { panels.forEach { $0.orderOut(nil) } } else { show() }
    }
    func closeFraming() {
        watching = nil; framing = nil
        panels.forEach { $0.close() }
        panels = []
    }

    // MARK: 录制中

    func outline(_ style: LiveFrameStyle, at place: LivePlace, isWindow: Bool) {
        let isMoved = self.place != nil && self.place != place
        self.place = place
        let panel = outline ?? OutlinePanel()
        outline = panel
        panel.show(style, at: place, isWindow: isWindow)
        panel.orderFrontRegardless()
        if isMoved { control?.panel.fit(); question?.panel.fit() }
    }
    func attach(_ view: NSView, at anchor: LiveAnchor) {
        control?.panel.close()
        let panel = FloatingPanel(content: view)
        control = (panel, anchor)
        put(panel, anchor)
        if question == nil { panel.show() }
    }
    /// 规则每次现读目标的位置，目标挪了只要 `fit()`；用户自己拖走以后就不再跟。
    private func put(_ panel: FloatingPanel, _ anchor: LiveAnchor) {
        panel.place { [weak self] size in
            guard let place = self?.place else { return CGRect(origin: .zero, size: size) }
            let screen = NSScreen.screens.first { $0.frame == place.screen.frame }
            return FramingGeometry.panel(size, anchor, of: place.global, in: screen?.visibleFrame ?? place.screen.frame)
        }
    }
    func reveal() {
        if framing != nil { if !isAside { show() }; return }
        guard let panel = question?.panel ?? control?.panel else { return }
        panel.orderFrontRegardless()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        panel.alphaValue = 0.25
        NSAnimationContext.runAnimationGroup { $0.duration = 0.35; panel.animator().alphaValue = 1 }
    }
    func confirm(_ size: String) async -> Bool {
        question?.answer(false)
        let (answers, reply) = AsyncStream<Bool>.makeStream()
        let strip = StatusStrip(.init(.symbol("viewfinder", .labelColor), size, buttons: [.init(tr("停止"), isPrimary: false) { reply.yield(false) }, .init(tr("继续")) { reply.yield(true) }]))
        let panel = FloatingPanel(content: strip)
        control?.panel.orderOut(nil)
        question = (panel, { reply.yield($0) })
        put(panel, .below)
        panel.show()
        var answer = false
        for await one in answers { answer = one; break }
        panel.onClose = {}
        panel.close()
        if question?.panel === panel { question = nil; control?.panel.orderFrontRegardless() }
        return answer && !Task.isCancelled
    }
    func close() {
        closeFraming()
        outline?.close(); outline = nil
        question?.answer(false); question = nil
        control?.panel.close(); control = nil
    }
}
