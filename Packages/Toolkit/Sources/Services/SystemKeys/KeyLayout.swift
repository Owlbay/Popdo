import Carbon.HIToolbox
import Contracts
import Foundation

/// 服务与 App 快捷键存的是字符，按当前键盘布局换回键码。
struct KeyLayout: Sendable {
    struct Key: Sendable, Equatable { var code: UInt16; var shift: Bool }
    let keys: [Character: Key]

    /// 菜单键的写法：「@」⌘、「~」⌥、「^」⌃、「$」⇧、「#」地球仪键，最后一个字符是键。实测过系统自己怎么认：
    /// 大写字母不等于加 ⇧，修饰符号永远不当按键，后面多于一个字符就不算数。
    func key(_ text: String) -> RawKey? {
        var modifiers: KeyCombo.Modifiers = [], globe = false, rest = Substring(text)
        while let mark = rest.first, "@~^$#".contains(mark) {
            switch mark {
            case "@": modifiers.insert(.command)
            case "~": modifiers.insert(.option)
            case "^": modifiers.insert(.control)
            case "$": modifiers.insert(.shift)
            default: globe = true
            }
            rest.removeFirst()
        }
        guard rest.count == 1, let character = rest.lowercased().first, let key = Self.special[character] ?? keys[character] else { return nil }
        if key.shift { modifiers.insert(.shift) }
        return RawKey(combo: KeyCombo(key.code, modifiers), function: globe)
    }
    /// 应用声明的服务多半只写一个字符，⌘ 是默认带的，大写就是再加 ⇧。
    func declaredKey(_ text: String) -> RawKey? {
        guard text.count == 1 else { return key(text) }
        return key((text == text.lowercased() ? "@" : "@$") + text)
    }

    /// 与布局无关的键，字符取自 NSEvent 与 NSText 的常量。
    private static let special: [Character: Key] = {
        let codes: [(Int, Int)] = [
            (0x03, kVK_ANSI_KeypadEnter), (0x08, kVK_Delete), (0x09, kVK_Tab), (0x0D, kVK_Return), (0x1B, kVK_Escape), (0x20, kVK_Space),
            (0x7F, kVK_ForwardDelete), (0xF700, kVK_UpArrow), (0xF701, kVK_DownArrow), (0xF702, kVK_LeftArrow), (0xF703, kVK_RightArrow),
            (0xF728, kVK_ForwardDelete), (0xF729, kVK_Home), (0xF72B, kVK_End), (0xF72C, kVK_PageUp), (0xF72D, kVK_PageDown), (0xF746, kVK_Help),
        ] + [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15,
             kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20].enumerated().map { (0xF704 + $0.offset, $0.element) }
        var keys = Dictionary(uniqueKeysWithValues: codes.map { (Character(UnicodeScalar($0.0)!), Key(code: UInt16($0.1), shift: false)) })
        keys["\u{19}"] = Key(code: UInt16(kVK_Tab), shift: true)
        return keys
    }()

    /// 中文输入法自身没有布局表，因此取它背后的拉丁布局。
    @MainActor static func current() -> KeyLayout {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else { return KeyLayout(keys: [:]) }
        return KeyLayout(source)
    }
    /// 同一份布局在日式键盘上键码不同，型号要能换，测试才不随电脑变。
    @MainActor init(_ source: TISInputSource, keyboard: UInt32 = UInt32(LMGetKbdType())) {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { self.init(keys: [:]); return }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var keys: [Character: Key] = [:]
        data.withUnsafeBytes { bytes in
            // 不加 ⇧ 就打得出的优先。小键盘不算：「*」该认作 ⇧8。
            for shift in [false, true] {
                for code in UInt16(0)..<128 where !(UInt16(kVK_ANSI_KeypadDecimal)...UInt16(kVK_ANSI_Keypad9)).contains(code) {
                    var dead: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, code, UInt16(kUCKeyActionDisplay),
                                                shift ? UInt32(shiftKey >> 8) : 0, keyboard, OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                                &dead, characters.count, &length, &characters)
                    guard status == noErr, length > 0, characters[0] > 0x20, characters[0] != 0x7F else { continue }
                    let text = String(utf16CodeUnits: characters, count: length)
                    guard text.count == 1, let character = text.first, keys[character] == nil else { continue }
                    keys[character] = Key(code: code, shift: shift)
                }
            }
        }
        self.init(keys: keys)
    }
    init(keys: [Character: Key]) { self.keys = keys }
}
