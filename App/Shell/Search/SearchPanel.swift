import AppKit
import Contracts
import SwiftUI

/// 搜索面板。不激活本应用，因此收起后焦点自然回到原来的应用（HST-03）。
@MainActor final class SearchPanel: NSPanel, NSTextFieldDelegate {
    let model: SearchModel
    let field = NSTextField()
    private let center: any CommandCenter
    /// 只在面板打开期间订阅，收起后零活动。
    private var subscription: Subscription?
    private var isOpen: Bool { subscription != nil }

    init(center: any CommandCenter, sources: [any SearchSource]) {
        self.center = center
        model = SearchModel(sources: sources)
        super.init(contentRect: CGRect(x: 0, y: 0, width: 680, height: 420),
                   styleMask: [.nonactivatingPanel, .titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        title = "搜索命令"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        // 可关闭才能响应主菜单的 ⌘W；按钮本身不显示。
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { standardWindowButton(button)?.isHidden = true }
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        animationBehavior = .utilityWindow

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none   // 输入框是面板里唯一的焦点，光标就是标记
        field.font = .systemFont(ofSize: 22)
        field.placeholderString = "搜索命令"
        field.setAccessibilityLabel("搜索命令")
        field.delegate = self
        let content = NSHostingView(rootView: SearchView(model: model, field: field) { [weak self] in self?.execute() })
        content.sizingOptions = []   // 尺寸由面板定，不随结果数量跳动
        contentView = content
    }
    override var canBecomeKey: Bool { true }

    func present() {
        if !isOpen {
            subscription = center.changes.observe { [weak self] in self?.model.refresh() }
            field.stringValue = ""
            model.open()
            place()
        }
        layoutIfNeeded()   // 首次打开时 SwiftUI 还没把输入框放进窗口，不先布局就聚焦不了
        makeKeyAndOrderFront(nil)
        makeFirstResponder(field)
    }
    func dismiss() {
        guard isOpen else { return }
        subscription = nil
        model.close()
        orderOut(nil)
    }
    /// 放在鼠标所在屏幕偏上的位置，结果区不会落到屏幕外。
    private func place() {
        let mouse = NSEvent.mouseLocation
        guard let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? .main)?.visibleFrame else { return }
        setFrameOrigin(CGPoint(x: (area.midX - frame.width / 2).rounded(), y: max(area.minY, (area.maxY - area.height * 0.2 - frame.height).rounded())))
    }
    private func execute() {
        guard let action = model.pending else { NSSound.beep(); return }
        dismiss()   // 先收起再执行，动作打开的窗口才能拿到焦点
        action.run()
    }

    // MARK: 按键。输入法组词期间一律先交给输入法。

    override func resignKey() { super.resignKey(); dismiss() }
    override func performClose(_ sender: Any?) { dismiss() }
    /// 组词时输入法没用掉的 Esc 会一路传到窗口，默认做法是关窗。
    override func cancelOperation(_ sender: Any?) { if (firstResponder as? NSTextView)?.hasMarkedText() != true { dismiss() } }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let isComposing = (firstResponder as? NSTextView)?.hasMarkedText() == true
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if !isComposing, modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "k" {
            model.toggleActions()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    func controlTextDidChange(_ notification: Notification) { model.type(field.stringValue) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        switch selector {
        case #selector(moveUp(_:)): model.move(-1); announce()
        case #selector(moveDown(_:)): model.move(1); announce()
        case #selector(insertNewline(_:)): execute()
        case #selector(cancelOperation(_:)): if !model.back() { dismiss() }
        default: return false
        }
        return true
    }
    /// 焦点一直在输入框里，旁白不会自己读出列表的变化。
    private func announce() {
        guard let row = model.selected else { return }
        let text = model.actionIndex.map { row.item.actions[$0].title } ?? [row.item.title, model.unavailable].compactMap(\.self).joined(separator: "，")
        AccessibilityNotification.Announcement(text).post()
    }
}
