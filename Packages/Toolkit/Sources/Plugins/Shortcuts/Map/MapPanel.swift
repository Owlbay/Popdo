import AppKit
import Contracts
import Look
import SwiftUI

/// 面板。外壳管显示、摆放与失焦收起，这里只补查找框和按键。
class MapPanel: FloatingPanel, NSTextFieldDelegate {
    let model: MapModel
    let field = NSTextField()

    init(model: MapModel) {
        self.model = model
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none   // 查找框是面板里唯一的焦点，光标就是标记
        field.font = .systemFont(ofSize: 22)
        field.cell?.isScrollable = true
        field.placeholderString = "动作或按键"
        field.setAccessibilityLabel("动作或按键")
        super.init(content: NSHostingView(rootView: MapView(model: model, field: field)),
                   style: Style(takesKeyboard: true, hidesFromCapture: false, closesOnEscape: false, closesOnResign: true, radius: 16))
        title = "全部快捷键"
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        field.delegate = self
    }
    func open() {
        placeAsPanel(tallest: MapLayout.tallest)
        show()
        makeFirstResponder(field)
    }

    // MARK: 按键。输入法组词期间一律先交给输入法。

    private var isComposing: Bool { (firstResponder as? NSTextView)?.hasMarkedText() == true }
    /// 先清空，再收起。
    private func escape() {
        if field.stringValue.isEmpty { return close() }
        field.stringValue = ""
        model.type("")
    }
    override func cancelOperation(_ sender: Any?) { if !isComposing { escape() } }
    /// 外壳没有标题栏，系统的「关闭」对它不起作用。
    override func performClose(_ sender: Any?) { close() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "w" { close(); return true }
        // 与登记、提示同一个键码：比字母的话，R 不在这个位置的键盘布局上会对不上。
        if modifiers == .command, KeyCombo(event.keyCode, .command) == MapComponent.retryKey, model.unfinished != nil { model.retry(); return true }
        return super.performKeyEquivalent(with: event)
    }
    func controlTextDidChange(_ notification: Notification) { model.type(field.stringValue) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        switch selector {
        case #selector(moveUp(_:)): model.move(-1); announce()
        case #selector(moveDown(_:)): model.move(1); announce()
        // 框里有字时左右键归光标。
        case #selector(moveLeft(_:)) where field.stringValue.isEmpty: if model.fold(open: false) { announce() }
        case #selector(moveRight(_:)) where field.stringValue.isEmpty: if model.fold(open: true) { announce() }
        case #selector(insertNewline(_:)): model.go()
        case #selector(cancelOperation(_:)): escape()
        default: return false
        }
        return true
    }
    /// 焦点一直在查找框里，旁白不会自己读出列表的变化。
    private func announce() {
        guard let item = model.selected else { return }
        let text = switch item.body {
        case .title(let name, _, let isOpen, _): "\(name)，\(isOpen ? "已展开" : "已收起")"
        case .row(let row, _): ([row.spoken] + [row.detail, model.destination?.title ?? ""].filter { !$0.isEmpty }).joined(separator: "，")
        case .tail: ""
        }
        AccessibilityNotification.Announcement(text).post()
    }
}
