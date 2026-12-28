import CoreGraphics

/// 卡片与把手摆在哪里。AppKit 全局坐标，左下原点；都按去掉菜单栏与程序坞的可见区域算。
enum ShelfLayout {
    /// 卡片离可见区域的边；把手离上下边。
    static let margin: CGFloat = 16, tabInset: CGFloat = 96
    /// 卡片之间；最靠角的一张到收起按钮。
    static let gap: CGFloat = 10, footGap: CGFloat = 8
    /// 整列最高占可见区域的几成，再多就滚动。
    static let share: CGFloat = 0.6
    static let tab = CGSize(width: 22, height: 56)

    /// - Parameter height: 不滚动时整列多高。
    static func column(height: CGFloat, at corner: ShelfCorner, in area: CGRect) -> CGRect {
        let size = CGSize(width: ShelfThumbnail.limit.width, height: min(height, (area.height * share).rounded(.down)))
        return CGRect(x: corner.isRight ? area.maxX - margin - size.width : area.minX + margin, y: corner.isTop ? area.maxY - margin - size.height : area.minY + margin,
                      width: size.width, height: size.height)
    }
    static func tab(at corner: ShelfCorner, in area: CGRect) -> CGRect {
        CGRect(x: corner.isRight ? area.maxX - tab.width : area.minX, y: corner.isTop ? area.maxY - tabInset - tab.height : area.minY + tabInset, width: tab.width, height: tab.height)
    }
    /// 提示贴着那张图的下沿，不出可见区域。
    static func toast(_ size: CGSize, over spot: CGRect, in area: CGRect) -> CGRect {
        let x = spot.midX - size.width / 2, y = spot.minY + 8
        return CGRect(x: max(area.minX + 8, min(x, area.maxX - 8 - size.width)).rounded(), y: max(area.minY + 8, min(y, area.maxY - 8 - size.height)).rounded(), width: size.width, height: size.height)
    }
}
extension ShelfCorner {
    var isRight: Bool { self == .topRight || self == .bottomRight }
    var isTop: Bool { self == .topLeft || self == .topRight }
}
