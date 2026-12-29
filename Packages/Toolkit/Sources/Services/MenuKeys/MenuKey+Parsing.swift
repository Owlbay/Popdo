import Carbon.HIToolbox
import Contracts

extension MenuKey {
    /// 没有快捷键、没有名称，或这个键在当前布局里按不出来时为 nil。
    init?<Element>(_ node: MenuNode<Element>, menu: String, path: [String]? = nil, layout: KeyLayout) {
        guard let title = node.title, !title.isEmpty else { return nil }
        let character = node.character.flatMap { $0.isEmpty ? nil : $0 }
        // 键码 0 是 A，也可能只是没填。真是 A 的项一定有字符，交给反查。
        let known = node.keyCode.flatMap { (1...0x7F).contains($0) ? UInt16($0) : nil } ?? node.glyph.flatMap { Self.glyphs[$0] }
        let key: KeyLayout.Key
        if let known { key = .init(code: known, shift: character.map { layout.needsShift($0, at: known) } ?? false) }
        else if let found = character.flatMap(layout.key) { key = found }
        else { return nil }

        let bits = node.modifiers ?? 0
        var modifiers: KeyCombo.Modifiers = bits & 8 == 0 ? .command : []
        if bits & 1 != 0 || key.shift { modifiers.insert(.shift) }
        if bits & 2 != 0 { modifiers.insert(.option) }
        if bits & 4 != 0 { modifiers.insert(.control) }
        // 说不清能不能用时算能用：宁可少灰，不能把能用的说成不能用。
        self.init(title: title, menu: menu, path: path, combo: KeyCombo(key.code, modifiers), usesGlobe: bits & 16 != 0, isEnabled: node.isEnabled ?? true)
    }

    /// 菜单的符号编号，见 Menus.h。
    private static let glyphs: [Int: UInt16] = [
        kMenuTabRightGlyph: kVK_Tab, kMenuTabLeftGlyph: kVK_Tab, kMenuEnterGlyph: kVK_ANSI_KeypadEnter, kMenuSpaceGlyph: kVK_Space,
        kMenuReturnGlyph: kVK_Return, kMenuReturnR2LGlyph: kVK_Return, kMenuNonmarkingReturnGlyph: kVK_Return,
        kMenuDeleteLeftGlyph: kVK_Delete, kMenuDeleteRightGlyph: kVK_ForwardDelete, kMenuEscapeGlyph: kVK_Escape, kMenuClearGlyph: kVK_ANSI_KeypadClear,
        kMenuLeftArrowGlyph: kVK_LeftArrow, kMenuRightArrowGlyph: kVK_RightArrow, kMenuUpArrowGlyph: kVK_UpArrow, kMenuDownArrowGlyph: kVK_DownArrow,
        kMenuLeftArrowDashedGlyph: kVK_LeftArrow, kMenuRightArrowDashedGlyph: kVK_RightArrow,
        kMenuUpArrowDashedGlyph: kVK_UpArrow, kMenuDownwardArrowDashedGlyph: kVK_DownArrow,
        kMenuNorthwestArrowGlyph: kVK_Home, kMenuSoutheastArrowGlyph: kVK_End, kMenuPageUpGlyph: kVK_PageUp, kMenuPageDownGlyph: kVK_PageDown,
        kMenuHelpGlyph: kVK_Help, kMenuEisuGlyph: kVK_JIS_Eisu, kMenuKanaGlyph: kVK_JIS_Kana,
        kMenuF1Glyph: kVK_F1, kMenuF2Glyph: kVK_F2, kMenuF3Glyph: kVK_F3, kMenuF4Glyph: kVK_F4, kMenuF5Glyph: kVK_F5, kMenuF6Glyph: kVK_F6,
        kMenuF7Glyph: kVK_F7, kMenuF8Glyph: kVK_F8, kMenuF9Glyph: kVK_F9, kMenuF10Glyph: kVK_F10, kMenuF11Glyph: kVK_F11, kMenuF12Glyph: kVK_F12,
        kMenuF13Glyph: kVK_F13, kMenuF14Glyph: kVK_F14, kMenuF15Glyph: kVK_F15, kMenuF16Glyph: kVK_F16,
        kMenuF17Glyph: kVK_F17, kMenuF18Glyph: kVK_F18, kMenuF19Glyph: kVK_F19,
    ].mapValues { UInt16($0) }
}
