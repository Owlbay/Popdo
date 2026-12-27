import Words

/// 全部主题，次序就是设置里的次序，第一套是默认。加一套就在末尾加一项，对比度检查会自动带上它。
extension Theme {
    @_spi(Appearance) public static let all: [Theme] = [
        Theme(id: "default", name: tr("默认"),
              light: Palette(page: 0xFFFFFF, sidebar: 0xF2F2F0, topBar: 0xFAFAF9, card: 0xF6F6F4, stage: 0xE9E9E7,
                             control: 0xECECEA, controlStrong: 0xDCDCDA, segment: 0xFFFFFF, plate: 0xF8F8F7, warningFill: 0xFFF3DC,
                             quiet: 0x66666B, warning: 0x9A5B00, failure: 0xC4281C, success: 0x1A7F42),
              dark: Palette(page: 0x1F1F21, sidebar: 0x29292B, topBar: 0x262628, card: 0x28282A, stage: 0x151517,
                            control: 0x39393C, controlStrong: 0x4A4A4E, segment: 0x55555A, plate: 0x2C2C2F, warningFill: 0x3A2E17,
                            quiet: 0xA9A9AF, warning: 0xF2B04A, failure: 0xFF7A6E, success: 0x4CC77A)),
        Theme(id: "warm", name: tr("暖色"),
              light: Palette(page: 0xFFFBF2, sidebar: 0xF3EBDD, topBar: 0xFBF6EB, card: 0xF8F1E4, stage: 0xE9E0D0,
                             control: 0xEFE6D6, controlStrong: 0xE0D4C0, segment: 0xFFFDF8, plate: 0xFAF5EA, warningFill: 0xFFEBC2,
                             quiet: 0x6B6154, warning: 0x8F5200, failure: 0xBC2317, success: 0x176F39),
              dark: Palette(page: 0x231F1A, sidebar: 0x2D2822, topBar: 0x2A2520, card: 0x2D2822, stage: 0x191612,
                            control: 0x3F382F, controlStrong: 0x51483D, segment: 0x5C5246, plate: 0x302B25, warningFill: 0x40300F,
                            quiet: 0xB8AD9E, warning: 0xF2B04A, failure: 0xFF7F72, success: 0x55CB80)),
        Theme(id: "cool", name: tr("冷色"),
              light: Palette(page: 0xFAFCFF, sidebar: 0xE8EEF6, topBar: 0xF4F8FC, card: 0xF0F5FB, stage: 0xDFE7F0,
                             control: 0xE4EBF4, controlStrong: 0xD0DAE7, segment: 0xFFFFFF, plate: 0xF3F7FC, warningFill: 0xFFF1D6,
                             quiet: 0x566273, warning: 0x8F5200, failure: 0xBE2419, success: 0x16703A),
              dark: Palette(page: 0x191E26, sidebar: 0x222934, topBar: 0x1F2530, card: 0x222934, stage: 0x10141A,
                            control: 0x323B49, controlStrong: 0x424D5E, segment: 0x4D596B, plate: 0x262E39, warningFill: 0x3A2E17,
                            quiet: 0xA3AEBE, warning: 0xF2B04A, failure: 0xFF7F75, success: 0x4CC77A)),
    ]
}

/// 「增强对比度」打开时换上的文字颜色与描边，各主题共用一组。
struct Strengthened {
    let quiet, warning, failure, success, outline: RGB
    static let light = Strengthened(quiet: 0x3F3F43, warning: 0x5E3600, failure: 0x8E1810, success: 0x0D4F26, outline: 0x6E6E73)
    static let dark = Strengthened(quiet: 0xE0E0E4, warning: 0xFFD894, failure: 0xFFC6BF, success: 0xA4ECBC, outline: 0xA8A8AE)
    static func of(isDark: Bool) -> Strengthened { isDark ? dark : light }
}
