import CoreGraphics
import Words

/// 21 个布局动作，声明的次序就是设置页与面板里的次序。编号是 `windows.` 加这里的名字。
enum LayoutAction: String, CaseIterable, Sendable {
    case leftHalf, rightHalf, topHalf, bottomHalf, center, maximize, maxHeight
    case topLeft, topRight, bottomLeft, bottomRight, larger, smaller, restore
    case firstThird, centerThird, lastThird, firstTwoThirds, lastTwoThirds, previousDisplay, nextDisplay

    /// 占屏幕的哪几格；不按格子摆的动作为 nil。三分类在竖屏上把列换成行。
    /// - Parameter step: 连按到第几步，只对半屏有意义：1/2 → 2/3 → 1/3，始终贴原侧。
    func zone(isPortrait: Bool, step: Int = 0) -> Zone? {
        func thirds(_ first: Int, _ span: Int) -> Zone { isPortrait ? Zone(1, 0, 1, 3, first, span) : Zone(3, first, span) }
        let span = step % 3 == 1 ? 2 : 1, isThirds = step % 3 != 0
        return switch self {
        case .leftHalf: isThirds ? Zone(3, 0, span) : Zone(2, 0, 1)
        case .rightHalf: isThirds ? Zone(3, 3 - span, span) : Zone(2, 1, 1)
        case .topHalf: isThirds ? Zone(1, 0, 1, 3, 0, span) : Zone(1, 0, 1, 2, 0, 1)
        case .bottomHalf: isThirds ? Zone(1, 0, 1, 3, 3 - span, span) : Zone(1, 0, 1, 2, 1, 1)
        case .maximize: Zone(1, 0, 1)
        case .topLeft: Zone(2, 0, 1, 2, 0, 1)
        case .topRight: Zone(2, 1, 1, 2, 0, 1)
        case .bottomLeft: Zone(2, 0, 1, 2, 1, 1)
        case .bottomRight: Zone(2, 1, 1, 2, 1, 1)
        case .firstThird: thirds(0, 1)
        case .centerThird: thirds(1, 1)
        case .lastThird: thirds(2, 1)
        case .firstTwoThirds: thirds(0, 2)
        case .lastTwoThirds: thirds(1, 2)
        case .center, .maxHeight, .larger, .smaller, .restore, .previousDisplay, .nextDisplay: nil
        }
    }
    var isHalf: Bool { [.leftHalf, .rightHalf, .topHalf, .bottomHalf].contains(self) }
    /// 去处只由所在的屏或还原记录决定，与窗口此刻的大小、位置无关。
    var ignoresCurrentFrame: Bool { self == .restore || zone(isPortrait: false) != nil }
    /// 大小固定时，左右分屏退为只移动到对应边缘；还原和换屏仍保留原尺寸。
    var needsResizing: Bool { ![.leftHalf, .rightHalf, .center, .restore, .previousDisplay, .nextDisplay].contains(self) }

    func title(isPortrait: Bool = false) -> String { label(isPortrait: isPortrait).text }
    /// 名称，另带其他界面语言的，供搜索。
    func label(isPortrait: Bool = false) -> Name {
        switch self {
        case .leftHalf: name("左半屏")
        case .rightHalf: name("右半屏")
        case .topHalf: name("上半屏")
        case .bottomHalf: name("下半屏")
        case .center: name("居中")
        case .maximize: name("最大化")
        case .maxHeight: name("最大高度")
        case .topLeft: name("左上角")
        case .topRight: name("右上角")
        case .bottomLeft: name("左下角")
        case .bottomRight: name("右下角")
        case .larger: name("放大")
        case .smaller: name("缩小")
        case .restore: name("还原")
        case .firstThird: isPortrait ? name("上三分之一") : name("左三分之一")
        case .centerThird: name("中三分之一")
        case .lastThird: isPortrait ? name("下三分之一") : name("右三分之一")
        case .firstTwoThirds: isPortrait ? name("上三分之二") : name("左三分之二")
        case .lastTwoThirds: isPortrait ? name("下三分之二") : name("右三分之二")
        case .previousDisplay: name("上一屏")
        case .nextDisplay: name("下一屏")
        }
    }
}

/// 网格里的一块：把屏幕分成几列几行，从第几格起占几格。
struct Zone: Equatable, Sendable {
    var cols, col, colSpan, rows, row, rowSpan: Int
    init(_ cols: Int, _ col: Int, _ colSpan: Int, _ rows: Int = 1, _ row: Int = 0, _ rowSpan: Int = 1) {
        self.cols = cols; self.col = col; self.colSpan = colSpan; self.rows = rows; self.row = row; self.rowSpan = rowSpan
    }
}
