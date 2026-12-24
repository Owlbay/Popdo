import Carbon.HIToolbox

/// 键盘布局只在这里读：键码换成字符，字符换回键码与要不要 ⇧。包内共用，不是给组件的契约。
package struct KeyLayout: Sendable {
    package struct Key: Sendable, Hashable {
        package var code: UInt16, shift: Bool
        package init(code: UInt16, shift: Bool) { self.code = code; self.shift = shift }
    }
    private let plain: [UInt16: String], shifted: [UInt16: String], keys: [String: Key]
    /// 先查主键区，再查其余：小键盘的数字、日文键盘的「_」在别的布局里也有值，不能抢在主键区前面。
    private static let areas: [ClosedRange<UInt16>] = [0...UInt16(kVK_ANSI_Grave), UInt16(kVK_ANSI_Grave) + 1...0x7F]

    /// - Parameter text: 某个键在按住或没按住 ⇧ 时打出的字。
    package init(_ text: (_ keyCode: UInt16, _ shift: Bool) -> String?) {
        func table(_ shift: Bool) -> [UInt16: String] {
            (0...0x7F).reduce(into: [:]) { $0[$1] = text($1, shift)?.lowercased() }
        }
        let plain = table(false), shifted = table(true)
        var keys: [String: Key] = [:]
        for area in Self.areas {
            for (shift, texts) in [(false, plain), (true, shifted)] {
                for code in area { if let text = texts[code], keys[text] == nil { keys[text] = Key(code: code, shift: shift) } }
            }
        }
        self.plain = plain; self.shifted = shifted; self.keys = keys
    }
    /// 键码还随键盘型号变，型号要能换，测试才不随电脑变。
    @MainActor package init(_ source: TISInputSource, keyboard: UInt32 = UInt32(LMGetKbdType())) {
        let data = Self.data(of: source)
        self.init { code, shift in data.flatMap { Self.text($0, code, shift: shift, keyboard: keyboard) } }
    }
    @MainActor package static func current() -> KeyLayout { source.map { KeyLayout($0) } ?? KeyLayout { _, _ in nil } }

    /// 特殊键也认。菜单里的字母一律写成大写，不代表带 ⇧，所以不分大小写，先找不带 ⇧ 的。
    /// 要按住 ⌥ 才打得出的字符返回 nil。
    package func key(for character: String) -> Key? {
        let character = character.lowercased()
        return Self.special[character] ?? keys[character]
    }
    package func needsShift(_ character: String, at keyCode: UInt16) -> Bool {
        let character = character.lowercased()
        return Self.special[character]?.shift ?? (plain[keyCode] != character && shifted[keyCode] == character)
    }
    /// 当前布局下一个键打出的字。只翻译这一个，不建整张表：一屏有几十个键帽。
    @MainActor package static func text(for keyCode: UInt16) -> String? {
        source.flatMap(data).flatMap { text($0, keyCode, shift: false, keyboard: UInt32(LMGetKbdType())) }
    }

    /// 与布局无关的键，字符取自 NSEvent 与 NSText 的常量。
    private static let special: [String: Key] = {
        var codes: [UInt32: Int] = [
            0x03: kVK_ANSI_KeypadEnter, 0x08: kVK_Delete, 0x09: kVK_Tab, 0x0A: kVK_Return, 0x0D: kVK_Return, 0x1B: kVK_Escape, 0x20: kVK_Space,
            0x7F: kVK_ForwardDelete, 0xF700: kVK_UpArrow, 0xF701: kVK_DownArrow, 0xF702: kVK_LeftArrow, 0xF703: kVK_RightArrow,
            0xF728: kVK_ForwardDelete, 0xF729: kVK_Home, 0xF72B: kVK_End, 0xF72C: kVK_PageUp, 0xF72D: kVK_PageDown,
            0xF739: kVK_ANSI_KeypadClear, 0xF746: kVK_Help,
        ]
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (offset, code) in functionKeys.enumerated() { codes[0xF704 + UInt32(offset)] = code }
        var keys = Dictionary(uniqueKeysWithValues: codes.map { (String(Unicode.Scalar($0.key)!), Key(code: UInt16($0.value), shift: false)) })
        keys["\u{19}"] = Key(code: UInt16(kVK_Tab), shift: true)       // ⇧Tab 自己有一个字符
        return keys
    }()

    /// 中文输入法自身没有布局表，因此取它背后的拉丁布局。
    @MainActor private static var source: TISInputSource? { TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() }
    @MainActor private static func data(of source: TISInputSource) -> Data? {
        TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData).map { Unmanaged<CFData>.fromOpaque($0).takeUnretainedValue() as Data }
    }
    private static func text(_ data: Data, _ keyCode: UInt16, shift: Bool, keyboard: UInt32) -> String? {
        var dead: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes {
            UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress, keyCode, UInt16(kUCKeyActionDisplay), shift ? UInt32(shiftKey >> 8) : 0,
                           keyboard, OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, characters.count, &length, &characters)
        }
        guard status == noErr, length > 0, characters[0] > 0x20, characters[0] != 0x7F else { return nil }   // 功能键、清除键等只给控制字符
        return String(utf16CodeUnits: characters, count: length)
    }
}
