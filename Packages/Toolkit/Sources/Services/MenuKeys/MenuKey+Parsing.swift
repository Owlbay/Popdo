import Carbon.HIToolbox
import Contracts

extension MenuKey {
    /// 没有快捷键、没有名称，或这个键在当前布局里按不出来时为 nil。
    init?<Element>(_ node: MenuNode<Element>, menu: String, layout: KeyLayout) {
        guard let title = node.title, !title.isEmpty else { return nil }
        let character = node.character.flatMap { $0.isEmpty ? nil : $0 }
        // 键码 0 是 A，也可能只是没填。真是 A 的项一定有字符，交给反查。
        let known = node.keyCode.flatMap { (1...0x7F).contains($0) ? UInt16($0) : nil } ?? node.glyph.flatMap { Self.glyphs[$0] }
            ?? character.flatMap { Self.symbols[$0] }
        let keyCode: UInt16, shift: Bool
        if let known { keyCode = known; shift = character.map { $0 == Self.backTab || layout.needsShift($0, at: known) } ?? false }
        else if let found = character.flatMap(layout.key) { (keyCode, shift) = found }
        else { return nil }

        let bits = node.modifiers ?? 0
        var modifiers: KeyCombo.Modifiers = bits & 8 == 0 ? .command : []
        if bits & 1 != 0 || shift { modifiers.insert(.shift) }
        if bits & 2 != 0 { modifiers.insert(.option) }
        if bits & 4 != 0 { modifiers.insert(.control) }
        self.init(title: title, menu: menu, combo: KeyCombo(keyCode, modifiers), usesGlobe: bits & 16 != 0)
    }

    /// ⇧Tab 自己有一个字符。
    private static let backTab = "\u{19}"
    /// 应用用这些字符指定特殊键。其中方向键、功能键的编号见 NSEvent.h 的 `NS…FunctionKey`。
    private static let symbols: [String: UInt16] = table([
        0x03: kVK_ANSI_KeypadEnter, 0x08: kVK_Delete, 0x09: kVK_Tab, 0x0A: kVK_Return, 0x0D: kVK_Return, 0x19: kVK_Tab, 0x1B: kVK_Escape,
        0x20: kVK_Space, 0x7F: kVK_ForwardDelete,
        0xF700: kVK_UpArrow, 0xF701: kVK_DownArrow, 0xF702: kVK_LeftArrow, 0xF703: kVK_RightArrow,
        0xF728: kVK_ForwardDelete, 0xF729: kVK_Home, 0xF72B: kVK_End, 0xF72C: kVK_PageUp, 0xF72D: kVK_PageDown,
        0xF739: kVK_ANSI_KeypadClear, 0xF746: kVK_Help,
    ], functionKeysFrom: 0xF704) { Unicode.Scalar(UInt32($0)).map(String.init) ?? "" }
    private static let glyphs: [Int: UInt16] = table([
        kMenuTabRightGlyph: kVK_Tab, kMenuTabLeftGlyph: kVK_Tab, kMenuEnterGlyph: kVK_ANSI_KeypadEnter, kMenuSpaceGlyph: kVK_Space,
        kMenuReturnGlyph: kVK_Return, kMenuReturnR2LGlyph: kVK_Return, kMenuNonmarkingReturnGlyph: kVK_Return,
        kMenuDeleteLeftGlyph: kVK_Delete, kMenuDeleteRightGlyph: kVK_ForwardDelete, kMenuEscapeGlyph: kVK_Escape, kMenuClearGlyph: kVK_ANSI_KeypadClear,
        kMenuLeftArrowGlyph: kVK_LeftArrow, kMenuRightArrowGlyph: kVK_RightArrow, kMenuUpArrowGlyph: kVK_UpArrow, kMenuDownArrowGlyph: kVK_DownArrow,
        kMenuLeftArrowDashedGlyph: kVK_LeftArrow, kMenuRightArrowDashedGlyph: kVK_RightArrow,
        kMenuUpArrowDashedGlyph: kVK_UpArrow, kMenuDownwardArrowDashedGlyph: kVK_DownArrow,
        kMenuNorthwestArrowGlyph: kVK_Home, kMenuSoutheastArrowGlyph: kVK_End, kMenuPageUpGlyph: kVK_PageUp, kMenuPageDownGlyph: kVK_PageDown,
        kMenuHelpGlyph: kVK_Help, kMenuEisuGlyph: kVK_JIS_Eisu, kMenuKanaGlyph: kVK_JIS_Kana,
        kMenuF13Glyph: kVK_F13, kMenuF14Glyph: kVK_F14, kMenuF15Glyph: kVK_F15, kMenuF16Glyph: kVK_F16,
        kMenuF17Glyph: kVK_F17, kMenuF18Glyph: kVK_F18, kMenuF19Glyph: kVK_F19,
    ], functionKeysFrom: kMenuF1Glyph, count: 12) { $0 }

    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]
    /// 功能键的键码不连续，符号编号却是连续的，补在后面。
    private static func table<Key: Hashable>(_ named: [Int: Int], functionKeysFrom first: Int, count: Int = 20, key: (Int) -> Key) -> [Key: UInt16] {
        var all = named
        for (offset, code) in functionKeys.prefix(count).enumerated() { all[first + offset] = code }
        return Dictionary(uniqueKeysWithValues: all.map { (key($0.key), UInt16($0.value)) })
    }
}
