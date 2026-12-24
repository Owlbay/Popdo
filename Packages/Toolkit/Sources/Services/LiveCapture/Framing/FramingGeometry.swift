import Contracts
import CoreGraphics
import Foundation

/// 取景的全部几何计算，不碰任何窗口。范围一律是该屏像素、左上原点、整数；摆放控件的函数用视图的点，同样左上原点。
/// 拖动的几条规则与选区相同，两边各有一份：选区冻结画面、这里不冻结，合在一起会让选区多出一种模式。
enum FramingGeometry {
    struct Edges: OptionSet, Hashable {
        let rawValue: Int
        static let left = Edges(rawValue: 1), right = Edges(rawValue: 2), top = Edges(rawValue: 4), bottom = Edges(rawValue: 8)
    }
    enum Grip: Hashable { case edges(Edges), inside }

    // MARK: 范围

    /// 从一点拖到另一点。没有面积时返回 nil。
    static func span(from a: CGPoint, to b: CGPoint, in limit: CGRect) -> CGRect? {
        func snap(_ point: CGPoint) -> CGPoint { CGPoint(x: clamp(point.x.rounded(), limit.minX, limit.maxX), y: clamp(point.y.rounded(), limit.minY, limit.maxY)) }
        let a = snap(a), b = snap(b)
        guard a.x != b.x, a.y != b.y else { return nil }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
    /// 拖边、拖角或整体移动。`rect` 是按下时的范围，`delta` 从按下处算起，所以不会累积误差。
    static func drag(_ rect: CGRect, _ grip: Grip, by delta: CGPoint, in limit: CGRect) -> CGRect {
        let dx = delta.x.rounded(), dy = delta.y.rounded()
        guard case .edges(let edges) = grip else { return move(rect, dx, dy, in: limit) }
        func pull(_ moving: CGFloat, against fixed: CGFloat, _ low: CGFloat, _ high: CGFloat) -> (CGFloat, CGFloat) {
            let stopped = clamp(moving, low, high)
            // 可以拖过对边翻过去，但至少留一个像素。
            if stopped == fixed { return fixed < high ? (fixed, fixed + 1) : (fixed - 1, fixed) }
            return (min(stopped, fixed), max(stopped, fixed))
        }
        var (left, right, top, bottom) = (rect.minX, rect.maxX, rect.minY, rect.maxY)
        if edges.contains(.left) { (left, right) = pull(left + dx, against: right, limit.minX, limit.maxX) }
        else if edges.contains(.right) { (left, right) = pull(right + dx, against: left, limit.minX, limit.maxX) }
        if edges.contains(.top) { (top, bottom) = pull(top + dy, against: bottom, limit.minY, limit.maxY) }
        else if edges.contains(.bottom) { (top, bottom) = pull(bottom + dy, against: top, limit.minY, limit.maxY) }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
    static func move(_ rect: CGRect, _ dx: CGFloat, _ dy: CGFloat, in limit: CGRect) -> CGRect {
        CGRect(x: clamp(rect.minX + dx, limit.minX, limit.maxX - rect.width), y: clamp(rect.minY + dy, limit.minY, limit.maxY - rect.height), width: rect.width, height: rect.height)
    }
    /// 键盘调大小：左上角不动，右下角移动，最小一个像素。
    static func resize(_ rect: CGRect, _ dx: CGFloat, _ dy: CGFloat, in limit: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: rect.minY, width: clamp(rect.maxX + dx, rect.minX + 1, limit.maxX) - rect.minX, height: clamp(rect.maxY + dy, rect.minY + 1, limit.maxY) - rect.minY)
    }
    /// 键盘新建范围的起点：正中，宽高各为屏幕的一半。
    static func centered(in limit: CGRect) -> CGRect {
        let width = (limit.width / 2).rounded(), height = (limit.height / 2).rounded()
        return CGRect(x: ((limit.width - width) / 2).rounded(), y: ((limit.height - height) / 2).rounded(), width: width, height: height)
    }
    /// 指针抓住了哪里。范围很小时仍要能整体移动，所以向内的感应范围不超过边长的四分之一。
    static func grip(at point: CGPoint, on rect: CGRect, reach: CGFloat) -> Grip? {
        guard rect.insetBy(dx: -reach, dy: -reach).contains(point) else { return nil }
        let inX = min(reach, rect.width / 4), inY = min(reach, rect.height / 4)
        var edges: Edges = []
        if point.x <= rect.minX + inX { edges.insert(.left) } else if point.x >= rect.maxX - inX { edges.insert(.right) }
        if point.y <= rect.minY + inY { edges.insert(.top) } else if point.y >= rect.maxY - inY { edges.insert(.bottom) }
        return edges.isEmpty ? .inside : .edges(edges)
    }

    // MARK: 输出

    /// 输出尺寸：宽高各向下取偶（4:2:0 需要），`longest` 之上才等比缩小。连两个像素都没有时返回 nil。
    static func output(_ size: CGSize, scale: CGFloat, _ spec: LiveFrameSpec) -> LiveGeometry? {
        let width = even(size.width), height = even(size.height)
        guard width >= 2, height >= 2 else { return nil }
        let long = max(width, height)
        guard let longest = spec.maxLongEdge, long > longest else { return LiveGeometry(width: width, height: height, scale: scale, fps: spec.fps) }
        let ratio = CGFloat(longest) / CGFloat(long)
        return LiveGeometry(width: max(2, even(CGFloat(width) * ratio)), height: max(2, even(CGFloat(height) * ratio)), scale: scale, fps: spec.fps)
    }
    /// 引擎的采集范围，单位是点，以目标自己的左上角为原点。奇数时多出的一行一列从范围里去掉，不靠缩放。nil 即整个目标。
    static func source(_ target: ScreenTarget, _ rect: CGRect, scale: CGFloat) -> CGRect? {
        let trimmed = CGSize(width: CGFloat(even(rect.width)), height: CGFloat(even(rect.height)))
        if case .region = target { return CGRect(x: rect.minX / scale, y: rect.minY / scale, width: trimmed.width / scale, height: trimmed.height / scale) }
        return trimmed == rect.size ? nil : CGRect(x: 0, y: 0, width: trimmed.width / scale, height: trimmed.height / scale)
    }
    private static func even(_ length: CGFloat) -> Int { Int(length.rounded()) & ~1 }

    // MARK: 摆放（点）

    static let margin: CGFloat = 10
    struct Layout: Equatable { var bar: CGRect, badges: CGRect }

    /// 准备条在范围下方 16、左边对齐，牌子在上方 14；下方放不下就互换到上方，都放不下压在范围内侧。
    /// - Parameter trails: 长截图的式样：条靠右下，牌子在左下。
    static func layout(bar: CGSize, badges: CGSize, beside rect: CGRect, trails: Bool, in room: CGRect) -> Layout {
        let room = room.insetBy(dx: margin, dy: margin)
        func x(_ wanted: CGFloat, _ width: CGFloat) -> CGFloat { clamp(wanted, room.minX, room.maxX - width) }
        func row(_ y: CGFloat, _ height: CGFloat) -> CGFloat { clamp(y, room.minY, room.maxY - height) }
        if trails {
            let below = rect.maxY + 22, above = rect.minY - 22 - bar.height
            let y = below + bar.height <= room.maxY ? below : above >= room.minY ? above : row(rect.maxY - 22 - bar.height, bar.height)
            let bar = CGRect(origin: CGPoint(x: x(rect.maxX - bar.width, bar.width), y: y), size: bar)
            // 范围很窄时两者排不开，牌子让到条的左边，再不行到右边。
            let spots = [x(rect.minX, badges.width), bar.minX - 8 - badges.width, bar.maxX + 8]
            let free = spots.first { $0 >= room.minX && $0 + badges.width <= room.maxX && ($0 >= bar.maxX + 8 || $0 + badges.width + 8 <= bar.minX) }
            return Layout(bar: bar, badges: CGRect(origin: CGPoint(x: free ?? room.minX, y: bar.minY + ((bar.height - badges.height) / 2).rounded()), size: badges))
        }
        let gap: CGFloat = 16, over: CGFloat = 14, below = rect.maxY + gap, above = rect.minY - gap - bar.height
        let left = x(rect.minX, bar.width), badgeX = x(rect.minX, badges.width)
        func place(bar y: CGFloat, badges badgeY: CGFloat) -> Layout {
            Layout(bar: CGRect(origin: CGPoint(x: left, y: y), size: bar), badges: CGRect(origin: CGPoint(x: badgeX, y: badgeY), size: badges))
        }
        let y = below + bar.height <= room.maxY ? below : above >= room.minY ? above : row(min(rect.maxY, room.maxY) - gap - bar.height, bar.height)
        // 条在上方时牌子到下方；条压在里面时牌子还在上方，再不行也压进来，都不与条重叠。
        let spots = [rect.minY - over - badges.height, rect.maxY + over, rect.minY + over, y - 8 - badges.height, y + bar.height + 8]
        let free = spots.first { spot in spot >= room.minY && spot + badges.height <= room.maxY && (spot >= y + bar.height || spot + badges.height <= y) }
        return place(bar: y, badges: free ?? room.minY)
    }
    /// 没有范围可靠：条在底部正中，牌子在顶部正中。画板按 720 高：条底边离屏底 56，牌子顶边离屏顶 50。
    static func layout(bar: CGSize, badges: CGSize, in room: CGRect) -> Layout {
        Layout(bar: CGRect(x: max(room.minX + margin, (room.midX - bar.width / 2).rounded()), y: room.maxY - 56 - bar.height, width: bar.width, height: bar.height),
               badges: CGRect(x: (room.midX - badges.width / 2).rounded(), y: room.minY + 50, width: badges.width, height: badges.height))
    }
    /// 倒计时在目标正中，目标在屏幕外的部分不算。
    static func pill(_ size: CGSize, on rect: CGRect, in room: CGRect) -> CGRect {
        let seen = rect.intersection(room), middle = seen.isNull ? room : seen, inner = room.insetBy(dx: margin, dy: margin)
        return CGRect(x: clamp((middle.midX - size.width / 2).rounded(), inner.minX, inner.maxX - size.width),
                      y: clamp((middle.midY - size.height / 2).rounded(), inner.minY, inner.maxY - size.height), width: size.width, height: size.height)
    }
    /// 控制条贴在目标外侧。这里是 AppKit 全局坐标，左下原点，与窗口一致。
    static func panel(_ size: CGSize, _ anchor: LiveAnchor, of target: CGRect, in area: CGRect) -> CGRect {
        let room = area.insetBy(dx: margin, dy: margin)
        func fit(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: clamp(x, room.minX, room.maxX - size.width), y: clamp(y, room.minY, room.maxY - size.height), width: size.width, height: size.height) }
        switch anchor {
        case .below:
            let outside = target.minY - 20 - size.height
            return fit(target.minX, outside >= room.minY ? outside : max(target.minY, area.minY) + 20)
        case .trailing:
            let top = target.maxY + 2 - size.height, right = target.maxX + 22, left = target.minX - 22 - size.width
            return fit(right + size.width <= room.maxX ? right : left >= room.minX ? left : min(target.maxX, area.maxX) - 22 - size.width, top)
        }
    }
    /// 范围放不下时贴着低端。
    private static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { max(low, min(value, high)) }
}
