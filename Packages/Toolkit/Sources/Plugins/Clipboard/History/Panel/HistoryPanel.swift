import AppKit
import Contracts
import Look
import SwiftUI
import Words

/// 组件只经它开关面板；测试换成不显示的。
@MainActor protocol HistoryPanelShowing: AnyObject {
    var onClose: () -> Void { get set }
    func show()
    func close()
}

/// 窗口壳：摆放、焦点与按键。不激活本应用，收起后焦点自然回到原来的应用。
final class HistoryPanel: FloatingPanel, HistoryPanelShowing, NSTextFieldDelegate {
    private let model: HistoryPanelModel
    let field: NSTextField

    init(_ model: HistoryPanelModel) {
        self.model = model
        field = Self.makeField()
        super.init(content: NSHostingView(rootView: HistoryPanelView(model: model, field: field)), style: Style(takesKeyboard: true, closesOnResign: true, radius: HistoryLayout.radius))
        title = tr("剪贴板历史")
        field.delegate = self
        placeAsPanel(tallest: HistoryLayout.tallest)
    }
    static func makeField() -> NSTextField {
        let field = NSTextField()
        field.isBordered = false; field.drawsBackground = false
        field.focusRingType = .none   // 面板里唯一的焦点，光标就是标记
        field.font = .systemFont(ofSize: 20)
        field.cell?.isScrollable = true
        field.setPlaceholder(tr("搜索"))
        field.setAccessibilityLabel(tr("搜索剪贴板历史")); field.cell?.setAccessibilityLabel(tr("搜索剪贴板历史"))   // 旁白读的是 cell
        return field
    }
    override func becomeKey() {
        super.becomeKey()
        if field.currentEditor() == nil { makeFirstResponder(field) }
    }

    // MARK: 按键。输入法组词期间一律先交给输入法。

    /// 刚按下的键带没带 ⇧。`doCommandBy` 只给选择器，⏎ 与 ⇧⏎ 在那里是同一个。
    private var isShifted = false
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown { isShifted = event.modifierFlags.contains(.shift) }
        super.sendEvent(event)
    }
    private var isComposing: Bool { (firstResponder as? NSTextView)?.hasMarkedText() == true }
    override func performClose(_ sender: Any?) { close() }
    override func cancelOperation(_ sender: Any?) { if !isComposing, !model.back() { close() } }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, !isComposing, event.modifierFlags.contains(.command), let key = Self.key(event), model.run(key) { return true }
        return super.performKeyEquivalent(with: event)
    }
    private static func key(_ event: NSEvent) -> KeyCombo? {
        var modifiers = KeyCombo.Modifiers()
        for (flag, modifier) in [(NSEvent.ModifierFlags.command, KeyCombo.Modifiers.command), (.option, .option), (.control, .control), (.shift, .shift)] where event.modifierFlags.contains(flag) { modifiers.insert(modifier) }
        return KeyCombo(event.keyCode, modifiers)
    }
    func controlTextDidChange(_ notification: Notification) { model.type(field.stringValue) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        switch selector {
        case #selector(moveUp(_:)): model.move(-1); announce()
        case #selector(moveDown(_:)): model.move(1); announce()
        case #selector(insertNewline(_:)):
            if isShifted { _ = model.run(HistoryComponent.Keys.copyPlain) } else { model.runSelected() }
        case #selector(cancelOperation(_:)): cancelOperation(nil)
        default: return false
        }
        return true
    }
    /// 焦点一直在输入框里，旁白不会自己读出列表的变化。
    private func announce() {
        guard let row = model.selected else { return }
        let time = RowText.time(row.copiedAt, now: model.now)
        let line = row.isFavorite ? tr("\(row.title)，收藏，\(time)") : tr("\(row.title)，\(time)")
        let text = model.actionIndex.map { model.actions[$0].title } ?? line
        AccessibilityNotification.Announcement(text).post()
    }
}
