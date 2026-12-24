import Carbon.HIToolbox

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
    @MainActor public var keyText: String { Self.named[Int(keyCode)] ?? layoutText.map { Self.isKeypad(keyCode) ? "小键盘 \($0)" : $0 } ?? "键 \(keyCode)" }

    /// 查找时认得的叫法，小写、不含空格：界面显示的、旁白念的，以及常见的中英文别名。
    @MainActor public var searchNames: Set<String> {
        let code = Int(keyCode)
        return Set(([keyText, Self.spoken[code]].compactMap(\.self) + (Self.aliases[code] ?? [])).map { $0.lowercased().filter { !$0.isWhitespace } })
    }
    /// 有专门名称的键，不会与命令名称里的字母混淆。
    public var isNamedKey: Bool { Self.named[Int(keyCode)] != nil }

    private static func isKeypad(_ keyCode: UInt16) -> Bool { (UInt16(kVK_ANSI_KeypadDecimal)...UInt16(kVK_ANSI_Keypad9)).contains(keyCode) }
    private static let named: [Int: String] = [
        kVK_Return: "⏎", kVK_ANSI_KeypadEnter: "⌤", kVK_Escape: "Esc", kVK_Tab: "Tab", kVK_Space: "空格", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]
    private static let spoken: [Int: String] = [
        kVK_Return: "回车", kVK_ANSI_KeypadEnter: "小键盘回车", kVK_Delete: "删除", kVK_ForwardDelete: "向后删除",
        kVK_LeftArrow: "左箭头", kVK_RightArrow: "右箭头", kVK_UpArrow: "上箭头", kVK_DownArrow: "下箭头",
        kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "上翻页", kVK_PageDown: "下翻页",
    ]
    private static let aliases: [Int: [String]] = [
        kVK_Return: ["↩", "return", "enter"], kVK_ANSI_KeypadEnter: ["enter"], kVK_Escape: ["⎋", "escape"], kVK_Tab: ["⇥"], kVK_Space: ["space"],
        kVK_Delete: ["退格", "delete", "backspace"], kVK_ForwardDelete: ["forward delete", "delete"],
        kVK_LeftArrow: ["方向键", "left"], kVK_RightArrow: ["方向键", "right"], kVK_UpArrow: ["方向键", "up"], kVK_DownArrow: ["方向键", "down"],
        kVK_PageUp: ["page up"], kVK_PageDown: ["page down"],
    ]
    /// 中文输入法自身没有布局表，因此取它背后的拉丁布局。
    @MainActor private var layoutText: String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes {
            UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress, keyCode, UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, characters.count, &length, &characters)
        }
        guard status == noErr, length > 0, characters[0] > 0x20, characters[0] != 0x7F else { return nil }   // 清除键等只给控制字符
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}
