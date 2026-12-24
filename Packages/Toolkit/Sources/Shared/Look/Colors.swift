import AppKit
import SwiftUI

// 随主题变的颜色，按用在哪里起名。这里没有的（正文、分隔线、强调色、选中底）一律用系统的，与主题无关的在 `FixedColors.swift`。
// 次要文字与状态色的字不放在 `controlStrong`、`segment` 上，状态色的字也不放在 `stage`、`control` 上：看不清。

/// AppKit 用：一个名字一个长期不变的对象，画的时候才去查当前样子，所以可以存进属性。写进图层的要放在 `updateLayer` 里。
/// 文本框自带的底色（`NSTextField.backgroundColor`）例外，画过以后不跟着换，底色要画在外面的视图上。
extension NSColor {
    /// 页面底、浮层的实底、正在编辑的行。
    public static let page = NSColor(hue: .page)
    /// 设置侧栏这类侧栏的底。
    public static let sidebar = NSColor(hue: .sidebar)
    /// 窗口顶栏，与贴着窗口的菜单浮层。
    public static let topBar = NSColor(hue: .topBar)
    /// 卡片组、列表里成块的底。
    public static let card = NSColor(hue: .card)
    /// 编辑画布、原图的底。
    public static let stage = NSColor(hue: .stage)
    /// 键帽、查找框、次要按钮、分段的槽、标签的底。
    public static let control = NSColor(hue: .control)
    /// 比 `control` 深一级：键帽描边、选中的灰底。
    public static let controlStrong = NSColor(hue: .controlStrong)
    /// 自画分段里选中的那一格。
    public static let segment = NSColor(hue: .segment)
    /// 浮条、浮动面板、状态条的底。平时略透，「降低透明度」或「增强对比度」打开时不透明。
    public static let plate = NSColor(hue: .plate)
    /// 警告条的底。
    public static let warningFill = NSColor(hue: .warningFill)
    /// 次要文字：说明、占位字、计数、箭头、灰显的行。
    public static let quiet = NSColor(hue: .quiet)
    /// 要用户处理。
    public static let warning = NSColor(hue: .warning)
    /// 失败。
    public static let failure = NSColor(hue: .failure)
    /// 完成。
    public static let success = NSColor(hue: .success)
    /// 「增强对比度」打开时加在共用件外面的描边。
    static let strongOutline = NSColor(hue: .outline)

    private convenience init(hue: Hue) { self.init { hue.resolve(.current, isDark: $0) } }
    convenience init(_ resolve: @escaping @Sendable (_ isDark: Bool) -> NSColor) {
        self.init(name: nil) { resolve($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua) }
    }
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// SwiftUI 用：在 `body` 里现取。存进 `static let` 或属性初值的不会跟着换。
extension ShapeStyle where Self == Color {
    /// 页面底、浮层的实底、正在编辑的行。
    public static var page: Color { LookStore.shared.color(.page) }
    /// 设置侧栏这类侧栏的底。
    public static var sidebar: Color { LookStore.shared.color(.sidebar) }
    /// 窗口顶栏，与贴着窗口的菜单浮层。
    public static var topBar: Color { LookStore.shared.color(.topBar) }
    /// 卡片组、列表里成块的底。
    public static var card: Color { LookStore.shared.color(.card) }
    /// 编辑画布、原图的底。
    public static var stage: Color { LookStore.shared.color(.stage) }
    /// 键帽、查找框、次要按钮、分段的槽、标签的底。
    public static var control: Color { LookStore.shared.color(.control) }
    /// 比 `control` 深一级：键帽描边、选中的灰底。
    public static var controlStrong: Color { LookStore.shared.color(.controlStrong) }
    /// 自画分段里选中的那一格。
    public static var segment: Color { LookStore.shared.color(.segment) }
    /// 浮条、浮动面板、状态条的底。平时略透，「降低透明度」或「增强对比度」打开时不透明。
    public static var plate: Color { LookStore.shared.color(.plate) }
    /// 警告条的底。
    public static var warningFill: Color { LookStore.shared.color(.warningFill) }
    /// 次要文字：说明、占位字、计数、箭头、灰显的行。里面再写 `.primary` 得到的仍是它，要正文色写 `Color.primary`。
    public static var quiet: Color { LookStore.shared.color(.quiet) }
    /// 要用户处理。
    public static var warning: Color { LookStore.shared.color(.warning) }
    /// 失败。
    public static var failure: Color { LookStore.shared.color(.failure) }
    /// 完成。
    public static var success: Color { LookStore.shared.color(.success) }
}
extension View {
    /// 「增强对比度」打开时加一圈描边；平时是 `usual`，不给就没有。
    func outline(_ radius: CGFloat, usual: Color? = nil) -> some View {
        overlay {
            if let color = LookStore.shared.observed.increasesContrast ? LookStore.shared.color(.outline) : usual {
                RoundedRectangle(cornerRadius: radius).strokeBorder(color).allowsHitTesting(false)
            }
        }
    }
}

/// 随样子变的每一种颜色。
enum Hue: String, CaseIterable, Sendable {
    case page, sidebar, topBar, card, stage, control, controlStrong, segment, plate, warningFill, quiet, warning, failure, success, outline

    func resolve(_ state: LookState, isDark: Bool) -> NSColor {
        self == .plate && !state.isSolid ? NSColor(hex: rgb(state, isDark: isDark).hex, alpha: isDark ? 0.97 : 0.96) : rgb(state, isDark: isDark).nsColor
    }
    func rgb(_ state: LookState, isDark: Bool) -> RGB {
        let palette = isDark ? state.theme.dark : state.theme.light, strong = state.increasesContrast ? Strengthened.of(isDark: isDark) : nil
        return switch self {
        case .page: palette.page
        case .sidebar: palette.sidebar
        case .topBar: palette.topBar
        case .card: palette.card
        case .stage: palette.stage
        case .control: palette.control
        case .controlStrong: palette.controlStrong
        case .segment: palette.segment
        case .plate: palette.plate
        case .warningFill: palette.warningFill
        case .quiet: strong?.quiet ?? palette.quiet
        case .warning: strong?.warning ?? palette.warning
        case .failure: strong?.failure ?? palette.failure
        case .success: strong?.success ?? palette.success
        case .outline: Strengthened.of(isDark: isDark).outline
        }
    }
}
