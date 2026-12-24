import CoreGraphics

/// 接缝：两块屏相贴的那一段边，指针能直接穿过去（WIN-11）。
extension DisplayLayout {
    /// 一条边上与别的屏相贴的几段。左右两边给纵坐标，上下两边给横坐标。两屏高低不齐时，伸出去的部分仍是外沿。
    func seams(on edge: HotZones.Edge, of display: Display) -> [Range<CGFloat>] {
        displays.compactMap { other in
            let (a, b) = (display.frame, other.frame)
            let gap = switch edge {
            case .left: a.minX - b.maxX
            case .right: b.minX - a.maxX
            case .top: a.minY - b.maxY
            case .bottom: b.minY - a.maxY
            }
            let isUpright = edge == .left || edge == .right
            let low = isUpright ? max(a.minY, b.minY) : max(a.minX, b.minX), high = isUpright ? min(a.maxY, b.maxY) : min(a.maxX, b.maxX)
            return abs(gap) < 1 && low < high ? low..<high : nil
        }
    }
    func isSeam(_ edge: HotZones.Edge, of display: Display, at point: CGPoint) -> Bool {
        seams(on: edge, of: display).contains { $0.contains(edge == .left || edge == .right ? point.y : point.x) }
    }
}
