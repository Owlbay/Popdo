import AppKit

/// 按 Esc 就关的窗口。控件自己用掉的 Esc（清空查找、收起弹层、取消录入）到不了这里。
class EscapableWindow: NSWindow {
    /// 关窗前先退一层；没有可退的返回 false。
    var stepBack: () -> Bool = { false }

    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return super.keyDown(with: event) }
        cancelOperation(nil)
    }
    /// 焦点在输入框里时，Esc 从这里来。
    override func cancelOperation(_ sender: Any?) { if !stepBack() { leave() } }
    func leave() {
        // 按住不放的重复 Esc 不算，免得清完查找词接着把窗口也关了。组词时输入法没用掉的 Esc 也会传到这里。
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        if (firstResponder as? NSTextView)?.hasMarkedText() != true { close() }
    }
}
