import AppKit
import Contracts
import Look
import TranslateCommon
import Words

/// 一扇面板窗在组件眼里的样子。测试换成不开窗的替身。
@MainActor package protocol PanelSurface: TranslationStage {
    func bringForward()
    func close()
}
/// 窗口要告诉组件的事。
@MainActor package struct PanelEvents {
    package var onFront: () -> Void, onResize: (CGSize) -> Void, onClose: () -> Void
}

final class PanelWindow: NSWindow {
    weak var controller: PanelController?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil, [36, 76].contains(event.keyCode), event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
            controller?.translate()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func sendEvent(_ event: NSEvent) {
        // 在分发之前接：没开「键盘导航」时按钮会把这几个键吞掉，文本框会把 Tab 当成字。
        if event.type == .keyDown, controller?.handleFocus(event) == true { return }
        super.sendEvent(event)
    }
}

@MainActor final class PanelController: NSObject, NSWindowDelegate, PanelSurface {
    private let model: PanelModel, events: PanelEvents
    let panel: PanelWindow, view: PanelView
    private let ring = FocusRing()
    private var focusChanges: NSKeyValueObservation?, isClosed = false
    var window: NSWindow? { isClosed ? nil : panel }

    init(_ model: PanelModel, size: CGSize, events: PanelEvents) {
        self.model = model; self.events = events
        view = PanelView(model)
        panel = PanelWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        panel.controller = self
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.title = tr("文字翻译")
        panel.tabbingMode = .disallowed
        panel.isRestorable = false   // 否则系统会把窗口画面存盘，里面有原文
        panel.collectionBehavior = [.fullScreenPrimary]
        // 空的统一工具栏把红绿灯放到 52 点顶栏的中线上，不必去挪它们。
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.titlebarSeparatorStyle = .none
        panel.toolbarStyle = .unified
        panel.toolbar = NSToolbar()
        panel.contentView = view
        panel.setContentSize(size)
        panel.contentMinSize = PanelLayout.minimum
        panel.initialFirstResponder = view.source.text
        focusChanges = panel.observe(\.firstResponder) { [weak self] _, _ in MainActor.assumeIsolated { self?.placeRing() } }
    }
    /// - Parameter cascade: 已经开着几扇，新的往右下错开。
    func show(cascade: Int) {
        panel.center()
        let shift = CGFloat(cascade % 8) * 24
        panel.setFrameOrigin(CGPoint(x: panel.frame.minX + shift, y: panel.frame.minY - shift))
        bringForward()
        view.focusSource()
    }
    func bringForward() {
        NSApp.comeForward()
        panel.makeKeyAndOrderFront(nil)
    }
    func close() { if !isClosed { panel.close() } }

    // MARK: 引擎借用窗口
    func mount(_ view: NSView) -> @MainActor () -> Void {
        self.view.addSubview(view)
        return { [weak view] in view?.removeFromSuperview() }
    }
    func stepAside() -> @MainActor () -> Void { {} }

    // MARK: 键盘
    func translate() { model.translate() }
    private var focused: NSControl? { panel.firstResponder as? NSControl }
    private func placeRing() { ring.move(to: focused) }
    /// Tab 在原文与各按钮之间轮转，空格、回车执行，Esc 先回原文、再关窗。返回是否已处理。
    func handleFocus(_ event: NSEvent) -> Bool {
        // 有焦点的按钮撤走后，焦点落在窗口上，按键就没人接。
        if panel.firstResponder === panel { view.focusSource() }
        let home = view.source.text
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]), !home.hasMarkedText() else { return false }
        switch event.keyCode {
        case 48:
            let stops = view.stops, at = stops.firstIndex { $0 === panel.firstResponder } ?? 0
            panel.makeFirstResponder(stops[(at + (event.modifierFlags.contains(.shift) ? -1 : 1) + stops.count) % stops.count])
        case 49, 36, 76:
            guard let focused else { return false }
            if !event.isARepeat { focused.sendAction(focused.action, to: focused.target) }
        case 53:
            // 按住不放的重复 Esc 不算，免得从按钮上一路退到关窗。
            if panel.attachedSheet != nil || event.isARepeat { return true }
            if focused != nil { view.focusSource() } else { close() }
        default: return false
        }
        return true
    }

    // MARK: 窗口
    func windowDidBecomeKey(_ notification: Notification) { events.onFront() }
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        // 变窄后要多一行语言选择，最小高度跟着变。
        let content = PanelLayout.clamp(sender.contentRect(forFrameRect: CGRect(origin: .zero, size: frameSize)).size)
        return sender.frameRect(forContentRect: CGRect(origin: .zero, size: content)).size
    }
    func windowDidEndLiveResize(_ notification: Notification) { events.onResize(view.frame.size) }
    // 全屏时系统把带工具栏的标题栏做成单独一条盖在最上面，会挡住顶栏；这段时间先不要工具栏。
    func windowWillEnterFullScreen(_ notification: Notification) { setFullScreen(true) }
    func windowDidExitFullScreen(_ notification: Notification) { setFullScreen(false) }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { setFullScreen(false) }
    private func setFullScreen(_ isOn: Bool) {
        panel.toolbar = isOn ? nil : NSToolbar()
        view.bar.hasLights = !isOn
    }
    func windowWillClose(_ notification: Notification) {
        if isClosed { return }
        isClosed = true
        focusChanges = nil
        events.onClose()
        panel.contentView = nil   // 收起开着的菜单，放开视图
    }
}
