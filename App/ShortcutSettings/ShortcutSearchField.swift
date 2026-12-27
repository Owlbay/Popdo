import AppKit
import AppWords
import Look
import SwiftUI

/// 快捷键页的查找框。
struct ShortcutSearchField: View {
    @Binding var text: String
    /// 变大一次就取得焦点。
    let focusRequests: Int
    /// 下箭头、回车、Esc：回到列表。
    let leave: () -> Void
    var body: some View { SearchBox(text: $text, focusRequests: focusRequests, leave: leave).themedSearchField() }
}

/// 用 AppKit 的而不是 SwiftUI 的：要能判断输入法是否正在组词，组词时方向键、回车、Esc 都属于候选框。
private struct SearchBox: NSViewRepresentable {
    @Binding var text: String
    let focusRequests: Int, leave: () -> Void

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.controlSize = .large
        field.setPlaceholder(tr("动作或按键"))
        field.setAccessibilityLabel(tr("查找快捷键")); field.cell?.setAccessibilityLabel(tr("查找快捷键"))   // 旁白读的是 cell
        field.delegate = context.coordinator
        return field
    }
    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        // 组词期间两边一定相同；不同只会是别处清空了查找词。
        if field.stringValue != text { field.stringValue = text }
        if context.coordinator.handled != focusRequests {
            context.coordinator.handled = focusRequests
            field.window?.makeFirstResponder(field)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchBox
        var handled: Int
        init(_ parent: SearchBox) { self.parent = parent; handled = parent.focusRequests }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.text = field.stringValue }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if textView.hasMarkedText() { return false }
            switch selector {
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)): parent.leave()
            case #selector(NSResponder.cancelOperation(_:)): parent.text = ""; parent.leave()
            default: return false
            }
            return true
        }
    }
}
