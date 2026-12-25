import Carbon.HIToolbox
import Contracts
import Testing

/// 用系统自带的固定布局与固定键盘型号。只有最后一条读这台电脑正在用的布局，它的断言在哪种布局下都成立。
@MainActor @Suite struct 键盘布局 {
    private static let ansi: UInt32 = 40, jis: UInt32 = 42
    private func layout(_ name: String, _ keyboard: UInt32 = ansi) throws -> KeyLayout {
        let found = TISCreateInputSourceList([kTISPropertyInputSourceID: "com.apple.keylayout.\(name)"] as CFDictionary, true)?.takeRetainedValue() as? [TISInputSource]
        return KeyLayout(try #require(found?.first), keyboard: keyboard)
    }
    private func key(_ code: Int, shift: Bool = false) -> KeyLayout.Key { .init(code: UInt16(code), shift: shift) }

    @Test func 美式() throws {
        let us = try layout("US")
        #expect(us.key(for: "a") == key(kVK_ANSI_A) && us.key(for: "A") == key(kVK_ANSI_A))            // 大写不代表 ⇧
        #expect(us.key(for: "?") == key(kVK_ANSI_Slash, shift: true) && us.key(for: "{") == key(kVK_ANSI_LeftBracket, shift: true))
        #expect(us.key(for: "_") == key(kVK_ANSI_Minus, shift: true) && us.key(for: "+") == key(kVK_ANSI_Equal, shift: true))
        #expect(us.key(for: ",") == key(kVK_ANSI_Comma) && us.key(for: "0") == key(kVK_ANSI_0))
        #expect(us.key(for: "é") == nil)                                                               // 这个布局打不出
    }
    @Test func 法语() throws {
        let french = try layout("French")
        #expect(french.key(for: "a") == key(kVK_ANSI_Q) && french.key(for: "é") == key(kVK_ANSI_2))
        #expect(french.key(for: "?") == key(kVK_ANSI_M, shift: true) && french.key(for: "1") == key(kVK_ANSI_1, shift: true))
    }
    /// 普通键盘上没有哪个字符加不加 ⇧ 都打得出，日式键盘的「0」是。
    @Test func 日式() throws {
        let jis = try layout("US", Self.jis)
        #expect(jis.key(for: "0") == key(kVK_ANSI_0) && jis.key(for: "*") == key(kVK_ANSI_Quote, shift: true))
        #expect(jis.key(for: "_") == key(kVK_JIS_Underscore))                                          // 主键区打不出，才用别处的
    }
    @Test func 主键区优先于小键盘() throws {
        #expect(try layout("US").key(for: "*") == key(kVK_ANSI_8, shift: true))
        #expect(try layout("French").key(for: "*") == key(kVK_ANSI_RightBracket, shift: true))
        #expect(try layout("US").key(for: "5") == key(kVK_ANSI_5))
    }
    @Test func 要不要上档看那个键上的字() throws {
        let us = try layout("US")
        #expect(us.needsShift("?", at: UInt16(kVK_ANSI_Slash)) && !us.needsShift("/", at: UInt16(kVK_ANSI_Slash)) && !us.needsShift("A", at: 0))
        #expect(us.needsShift("\u{19}", at: UInt16(kVK_Tab)) && !us.needsShift("\t", at: UInt16(kVK_Tab)))
    }
    @Test(arguments: [
        ("\u{3}", kVK_ANSI_KeypadEnter), ("\u{8}", kVK_Delete), ("\t", kVK_Tab), ("\n", kVK_Return), ("\r", kVK_Return), ("\u{1B}", kVK_Escape), (" ", kVK_Space),
        ("\u{7F}", kVK_ForwardDelete), ("\u{F700}", kVK_UpArrow), ("\u{F701}", kVK_DownArrow), ("\u{F702}", kVK_LeftArrow), ("\u{F703}", kVK_RightArrow),
        ("\u{F704}", kVK_F1), ("\u{F717}", kVK_F20), ("\u{F728}", kVK_ForwardDelete), ("\u{F729}", kVK_Home), ("\u{F72B}", kVK_End),
        ("\u{F72C}", kVK_PageUp), ("\u{F72D}", kVK_PageDown), ("\u{F739}", kVK_ANSI_KeypadClear), ("\u{F746}", kVK_Help),
    ]) func 特殊字符与布局无关(character: String, code: Int) {
        #expect(KeyLayout { _, _ in nil }.key(for: character) == key(code))
    }
    @Test func 反向制表符带上档() { #expect(KeyLayout { _, _ in nil }.key(for: "\u{19}") == key(kVK_Tab, shift: true)) }

    @Test func 键帽文字不变() {
        #expect(KeyCombo(38, [.control, .command]).displayText.hasPrefix("⌃⌘") && KeyCombo(36, .command).displayText == "⌘⏎")
        #expect(KeyCombo(123, [.control, .option]).spokenText == "Control Option 左箭头" && KeyCombo(49).keyText == "空格" && KeyCombo(96).keyText == "F5")
        #expect(KeyCombo(83).keyText == "小键盘 1" && KeyCombo(71).keyText == "键 71" && KeyCombo(83).searchNames == ["小键盘1"] && KeyCombo(71).searchNames == ["键71"])
    }
    /// 不写死是哪个键：有的布局里两个键打出同一个字，也有「ß」这样转成大写就变成两个字的。
    @Test func 键帽上的字反查得到打出它的键() {
        let current = KeyLayout.current()
        for code in 0..<UInt16(kVK_ANSI_Grave) {
            guard let text = KeyLayout.text(for: code) else { continue }
            let found = current.key(for: text)
            #expect(found?.shift == false && found.flatMap { KeyLayout.text(for: $0.code) }?.lowercased() == text.lowercased(), "键码 \(code)")
            #expect(KeyCombo(code).keyText == text.uppercased(), "键码 \(code)")
        }
    }
}
