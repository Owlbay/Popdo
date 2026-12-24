import AppKit
import SwiftUI

// 永远不随外观和主题变的颜色。
extension NSColor {
    /// 只用在选区框、窗口框、放大镜中心格、裁剪框、倒计时圆环和品牌图形上，不当强调色用。
    public static let brandYellow = NSColor(hex: 0xFFB51F)
    public static let brandInk = NSColor(hex: 0x1B1A17)
    /// 黄框的外圈，浅色画面上靠它看出边界。
    public static let brandOutline = NSColor(hex: 0x1B1A17, alpha: 0.55)
    /// 选区、取景、裁剪时框外的压暗。
    public static let captureDim = NSColor(hex: 0x0C0E12, alpha: 0.5)
    /// 收音圆标的底，上面放白图标。
    public static let recordingRed = NSColor(hex: 0xC4281C)
    /// 模板图里实心的部分，显示成什么颜色由所在的地方定。
    static let mask = NSColor.black
}

extension ShapeStyle where Self == Color {
    /// 只用在选区框、窗口框、放大镜中心格、裁剪框、倒计时圆环和品牌图形上，不当强调色用。
    public static var brandYellow: Color { Color(nsColor: .brandYellow) }
    public static var brandInk: Color { Color(nsColor: .brandInk) }
    /// 黄框的外圈，浅色画面上靠它看出边界。
    public static var brandOutline: Color { Color(nsColor: .brandOutline) }
    /// 选区、取景、裁剪时框外的压暗。
    public static var captureDim: Color { Color(nsColor: .captureDim) }
    /// 收音圆标的底，上面放白图标。
    public static var recordingRed: Color { Color(nsColor: .recordingRed) }
}
