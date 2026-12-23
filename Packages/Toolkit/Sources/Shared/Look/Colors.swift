import AppKit
import SwiftUI

// 只放系统里没有对应的颜色。强调色、正文色、分隔线一律用系统的。
extension NSColor {
    /// 只用在选区框、窗口框、放大镜中心格、裁剪框、倒计时圆环和品牌图形上，不当强调色用。
    public static let brandYellow = NSColor(hex: 0xFFB51F)
    public static let brandInk = NSColor(hex: 0x1B1A17)
    public static let warning = NSColor(light: 0x9A5B00, dark: 0xF2B04A)
    /// 警告条的底色。
    public static let warningFill = NSColor(light: 0xFFF3DC, dark: 0x3A2E17)
    public static let failure = NSColor(light: 0xC4281C, dark: 0xFF7A6E)
    public static let success = NSColor(light: 0x1A7F42, dark: 0x4CC77A)

    static let card = NSColor(light: 0xF6F6F4, dark: 0x28282A)
    /// 键帽与条内次要按钮的底。
    static let key = NSColor(light: 0xECECEA, dark: 0x39393C)
    static let keyBorder = NSColor(light: 0xDCDCDA, dark: 0x4A4A4E)
    static let plate = NSColor(light: 0xF8F8F7, dark: 0x2C2C2F, alpha: (0.96, 0.97))
    static let solidPlate = NSColor(light: 0xF8F8F7, dark: 0x2C2C2F)

    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
    convenience init(light: UInt32, dark: UInt32, alpha: (light: CGFloat, dark: CGFloat) = (1, 1)) {
        self.init(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark, alpha: alpha.dark) : NSColor(hex: light, alpha: alpha.light) }
    }
}

extension ShapeStyle where Self == Color {
    /// 只用在选区框、窗口框、放大镜中心格、裁剪框、倒计时圆环和品牌图形上，不当强调色用。
    public static var brandYellow: Color { Color(nsColor: .brandYellow) }
    public static var brandInk: Color { Color(nsColor: .brandInk) }
    public static var warning: Color { Color(nsColor: .warning) }
    /// 警告条的底色。
    public static var warningFill: Color { Color(nsColor: .warningFill) }
    public static var failure: Color { Color(nsColor: .failure) }
    public static var success: Color { Color(nsColor: .success) }
}
