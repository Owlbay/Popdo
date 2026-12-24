import Carbon.HIToolbox

/// 一个键盘布局里每个键打出什么，用来从字符反查键。
struct KeyLayout: Sendable {
    private let plain: [UInt16: String], shifted: [UInt16: String]
    /// 先查主键区，再查其余：小键盘的数字、日文键盘的「_」在别的布局里也有值，不能抢在主键区前面。
    private static let areas: [ClosedRange<UInt16>] = [0...UInt16(kVK_ANSI_Grave), UInt16(kVK_ANSI_Grave) + 1...0x7F]

    /// - Parameter text: 某个键在按住或没按住 ⇧ 时打出的字。
    init(_ text: (_ keyCode: UInt16, _ shift: Bool) -> String?) {
        func table(_ shift: Bool) -> [UInt16: String] {
            (0...0x7F).reduce(into: [:]) { $0[$1] = text($1, shift)?.lowercased() }
        }
        plain = table(false); shifted = table(true)
    }

    /// 菜单里的字母一律写成大写，不代表带 ⇧，所以不分大小写，先找不带 ⇧ 的。
    /// 要按住 ⌥ 才打得出的字符返回 nil。
    func key(for character: String) -> (keyCode: UInt16, shift: Bool)? {
        let wanted = character.lowercased()
        for area in Self.areas {
            for (shift, texts) in [(false, plain), (true, shifted)] {
                if let code = area.first(where: { texts[$0] == wanted }) { return (code, shift) }
            }
        }
        return nil
    }
    func needsShift(_ character: String, at keyCode: UInt16) -> Bool {
        let wanted = character.lowercased()
        return plain[keyCode] != wanted && shifted[keyCode] == wanted
    }

    /// 中文输入法自身没有布局表，因此取它背后的拉丁布局。
    @MainActor static func current() -> KeyLayout {
        TISCopyCurrentASCIICapableKeyboardLayoutInputSource().map { KeyLayout($0.takeRetainedValue()) } ?? KeyLayout { _, _ in nil }
    }
    @MainActor init(_ source: TISInputSource) {
        let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData).map { Unmanaged<CFData>.fromOpaque($0).takeUnretainedValue() as Data }
        self.init { keyCode, shift in
            var dead: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
            let status = data?.withUnsafeBytes {
                UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress, keyCode, UInt16(kUCKeyActionDisplay), shift ? UInt32(shiftKey >> 8) : 0,
                               UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, characters.count, &length, &characters)
            }
            // 功能键等只给控制字符，它们走符号表。
            guard status == noErr, length > 0, characters[0] > 0x20, characters[0] != 0x7F else { return nil }
            return String(utf16CodeUnits: characters, count: length)
        }
    }
}
