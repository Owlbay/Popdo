import CoreGraphics

/// 架子摆在哪里。AppKit 全局坐标，左下原点；卡片与把手按去掉菜单栏与程序坞的可见区域算，绳子按菜单栏那一条的下沿算。
enum ShelfLayout {
    /// 卡片离可见区域的边；把手离上下边。
    static let margin: CGFloat = 16, tabInset: CGFloat = 96
    /// 卡片之间；最靠角的一张到收起按钮。
    static let gap: CGFloat = 10, footGap: CGFloat = 8
    /// 整列最高占可见区域的几成，再多就滚动。
    static let share: CGFloat = 0.6
    static let tab = CGSize(width: 22, height: 56)
    /// 画绳子的那扇窗多高，绳子在正中；挂着的缩略图离这扇窗的顶边多远，彼此隔多远。
    static let ropeHeight: CGFloat = 18, hang: CGFloat = 16, hangGap: CGFloat = 16

    /// - Parameter height: 不滚动时整列多高。
    static func column(height: CGFloat, at corner: ShelfCorner, in area: CGRect) -> CGRect {
        let size = CGSize(width: ShelfThumbnail.limit.width, height: min(height, (area.height * share).rounded(.down)))
        return CGRect(x: corner.isRight ? area.maxX - margin - size.width : area.minX + margin, y: corner.isTop ? area.maxY - margin - size.height : area.minY + margin,
                      width: size.width, height: size.height)
    }
    static func tab(at corner: ShelfCorner, in area: CGRect) -> CGRect {
        CGRect(x: corner.isRight ? area.maxX - tab.width : area.minX, y: corner.isTop ? area.maxY - tabInset - tab.height : area.minY + tabInset, width: tab.width, height: tab.height)
    }
    /// 横贯整块屏的绳子，紧挨着菜单栏那一条的下沿。
    static func rope(on screen: ShelfScreen) -> CGRect { CGRect(x: screen.frame.minX, y: screen.barBottom - ropeHeight, width: screen.frame.width, height: ropeHeight) }
    /// 挂在绳上的一排，顶边与绳子那扇窗齐，左右居中。
    /// - Parameter size: 不滚动时整排多大。
    static func line(_ size: CGSize, on screen: ShelfScreen) -> CGRect {
        let width = min(size.width, screen.visible.width - margin * 2)
        return CGRect(x: (screen.visible.midX - width / 2).rounded(), y: screen.barBottom - size.height, width: width, height: size.height)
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
