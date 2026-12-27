import Carbon.HIToolbox
import Words

extension KeyCombo {
    /// 当前键盘布局下的显示文字，如 ⌃⌘J。修饰键次序与系统菜单一致。
    @MainActor public var displayText: String {
        let marks: [(Modifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return marks.filter { modifiers.contains($0.0) }.map(\.1).joined() + keyText
    }
    /// 供旁白朗读，修饰键念名称而不是符号。
    @MainActor public var spokenText: String {
        let names: [(Modifiers, String)] = [(.control, "Control"), (.option, "Option"), (.shift, "Shift"), (.command, "Command")]
        return (names.filter { modifiers.contains($0.0) }.map(\.1) + [Self.spoken[Int(keyCode)] ?? keyText]).joined(separator: " ")
    }
    /// 不带修饰键的那个键。
    @MainActor public var keyText: String { Self.named[Int(keyCode)] ?? layoutText.map { Self.isKeypad(keyCode) ? tr("小键盘 \($0)") : $0 } ?? tr("键 \(String(keyCode))") }

    /// 查找时认得的叫法，小写、不含空格。是固定的一份中英文，不取自界面显示与旁白念的：那些会跟着界面语言变，用户打的字不会。
    @MainActor public var searchNames: Set<String> {
        let names = Self.typed[Int(keyCode)] ?? [layoutText.map { Self.isKeypad(keyCode) ? "小键盘\($0)" : $0 } ?? "键\(keyCode)"]   // 不译：用户输入
        return Set(names.map { $0.lowercased().filter { !$0.isWhitespace } })
    }
    /// 有专门名称的键，不会与命令名称里的字母混淆。
    public var isNamedKey: Bool { Self.named[Int(keyCode)] != nil }

    private static func isKeypad(_ keyCode: UInt16) -> Bool { (UInt16(kVK_ANSI_KeypadDecimal)...UInt16(kVK_ANSI_Keypad9)).contains(keyCode) }
    private static let function: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]
    private static let named: [Int: String] = [
        kVK_Return: "⏎", kVK_ANSI_KeypadEnter: "⌤", kVK_Escape: "Esc", kVK_Tab: "Tab", kVK_Space: tr("空格"), kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ].merging(function) { named, _ in named }
    /// 只有测试会换它。
    @MainActor static var spoken: [Int: String] = [
        kVK_Return: tr("回车"), kVK_ANSI_KeypadEnter: tr("小键盘回车"), kVK_Delete: tr("删除"), kVK_ForwardDelete: tr("向后删除"),
        kVK_LeftArrow: tr("左箭头"), kVK_RightArrow: tr("右箭头"), kVK_UpArrow: tr("上箭头"), kVK_DownArrow: tr("下箭头"),
        kVK_Home: "Home", kVK_End: "End", kVK_PageUp: tr("上翻页"), kVK_PageDown: tr("下翻页"),
    ]
    /// 有专门名称的键，用户会怎样打它。
    private static let typed: [Int: [String]] = [
        kVK_Return: ["⏎", "↩", "回车", "return", "enter"], kVK_ANSI_KeypadEnter: ["⌤", "小键盘回车", "enter"],                  // 不译：用户输入
        kVK_Escape: ["⎋", "esc", "escape"], kVK_Tab: ["⇥", "tab"], kVK_Space: ["空格", "space"],                                // 不译：用户输入
        kVK_Delete: ["⌫", "删除", "退格", "delete", "backspace"], kVK_ForwardDelete: ["⌦", "向后删除", "forward delete", "delete"],   // 不译：用户输入
        kVK_LeftArrow: ["←", "左箭头", "方向键", "left"], kVK_RightArrow: ["→", "右箭头", "方向键", "right"],                   // 不译：用户输入
        kVK_UpArrow: ["↑", "上箭头", "方向键", "up"], kVK_DownArrow: ["↓", "下箭头", "方向键", "down"],                         // 不译：用户输入
        kVK_Home: ["↖", "home"], kVK_End: ["↘", "end"], kVK_PageUp: ["⇞", "上翻页", "page up"], kVK_PageDown: ["⇟", "下翻页", "page down"],   // 不译：用户输入
    ].merging(function.mapValues { [$0] }) { typed, _ in typed }
    @MainActor private var layoutText: String? { KeyLayout.text(for: keyCode)?.uppercased() }
}
