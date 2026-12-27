import CoreGraphics

/// 选区的全部几何计算，不碰任何窗口。选区一律是该屏**像素**、左上原点、整数；
/// 只有摆放控件的函数用视图的点。
enum Geometry {
    struct Edges: OptionSet, Hashable {
        let rawValue: Int
        static let left = Edges(rawValue: 1), right = Edges(rawValue: 2), top = Edges(rawValue: 4), bottom = Edges(rawValue: 8)
    }
    enum Grip: Hashable { case edges(Edges), inside }
    struct Adjusted: Equatable {
        var rect: CGRect
        /// 想去的位置超出屏幕，已停在边缘。
        var isStopped: Bool
    }

    // MARK: 选区

    /// 从一点拖到另一点。边落在像素之间，所以取整到最近的像素边界。没有面积时返回 nil。
    static func span(from a: CGPoint, to b: CGPoint, in limit: CGRect) -> Adjusted? {
        let x = clamp(b.x.rounded(), limit.minX, limit.maxX), y = clamp(b.y.rounded(), limit.minY, limit.maxY)
        let ax = clamp(a.x.rounded(), limit.minX, limit.maxX), ay = clamp(a.y.rounded(), limit.minY, limit.maxY)
        guard x != ax, y != ay else { return nil }
        return Adjusted(rect: CGRect(x: min(x, ax), y: min(y, ay), width: abs(x - ax), height: abs(y - ay)),
                        isStopped: x != b.x.rounded() || y != b.y.rounded())
    }
    /// 拖边、拖角或整体移动。`rect` 是按下时的选区，`delta` 从按下处算起，所以不会累积误差。
    static func drag(_ rect: CGRect, _ grip: Grip, by delta: CGPoint, in limit: CGRect) -> Adjusted {
        let dx = delta.x.rounded(), dy = delta.y.rounded()
        guard case .edges(let edges) = grip else { return move(rect, dx, dy, in: limit) }
        var (left, right, top, bottom) = (rect.minX, rect.maxX, rect.minY, rect.maxY), isStopped = false
        func pull(_ moving: CGFloat, against fixed: CGFloat, _ low: CGFloat, _ high: CGFloat) -> (CGFloat, CGFloat) {
            let stopped = clamp(moving, low, high)
            if stopped != moving { isStopped = true }
            // 可以拖过对边翻过去，但至少留一个像素。
            if stopped == fixed { return fixed < high ? (fixed, fixed + 1) : (fixed - 1, fixed) }
            return (min(stopped, fixed), max(stopped, fixed))
        }
        if edges.contains(.left) { (left, right) = pull(left + dx, against: right, limit.minX, limit.maxX) }
        else if edges.contains(.right) { (left, right) = pull(right + dx, against: left, limit.minX, limit.maxX) }
        if edges.contains(.top) { (top, bottom) = pull(top + dy, against: bottom, limit.minY, limit.maxY) }
        else if edges.contains(.bottom) { (top, bottom) = pull(bottom + dy, against: top, limit.minY, limit.maxY) }
        return Adjusted(rect: CGRect(x: left, y: top, width: right - left, height: bottom - top), isStopped: isStopped)
    }
    static func move(_ rect: CGRect, _ dx: CGFloat, _ dy: CGFloat, in limit: CGRect) -> Adjusted {
        let x = clamp(rect.minX + dx, limit.minX, limit.maxX - rect.width)
        let y = clamp(rect.minY + dy, limit.minY, limit.maxY - rect.height)
        return Adjusted(rect: CGRect(x: x, y: y, width: rect.width, height: rect.height),
                        isStopped: x != rect.minX + dx || y != rect.minY + dy)
    }
    /// 键盘调大小：左上角不动，右下角移动，最小一个像素。
    static func resize(_ rect: CGRect, _ dx: CGFloat, _ dy: CGFloat, in limit: CGRect) -> Adjusted {
        let right = clamp(rect.maxX + dx, rect.minX + 1, limit.maxX), bottom = clamp(rect.maxY + dy, rect.minY + 1, limit.maxY)
        return Adjusted(rect: CGRect(x: rect.minX, y: rect.minY, width: right - rect.minX, height: bottom - rect.minY),
                        isStopped: rect.maxX + dx > limit.maxX || rect.maxY + dy > limit.maxY)
    }
    /// 键盘新建选区的起点：正中，宽高各为屏幕的一半。
    static func centered(in limit: CGRect) -> CGRect {
        let width = (limit.width / 2).rounded(), height = (limit.height / 2).rounded()
        return CGRect(x: ((limit.width - width) / 2).rounded(), y: ((limit.height - height) / 2).rounded(), width: width, height: height)
    }
    /// 指针下可以一点就选中的区域，由小到大，最后总是窗口在屏幕内的部分。窗口不在屏幕内时为空。
    /// - Parameter elements: 系统报的控件，由内到外；可能伸出窗口、互相重复，或不含那一点。
    /// - Parameter least: 宽或高不到这么多像素的不要，那多半是分隔线。
    static func levels(_ elements: [CGRect], at point: CGPoint, in window: CGRect, limit: CGRect, least: CGFloat) -> [CGRect] {
        let whole = snapped(window.intersection(limit))
        guard !whole.isEmpty else { return [] }
        var found: [CGRect] = []
        for element in elements {
            let rect = snapped(element.intersection(whole))
            guard rect.contains(point), rect.width >= least, rect.height >= least, rect != whole else { continue }
            // 外层必须真的更大，滚轮每一格才都看得出变化。
            if let last = found.last, rect == last || !rect.contains(last) { continue }
            found.append(rect)
        }
        return found + [whole]
    }
    /// 各边取整到最近的像素边界。
    private static func snapped(_ rect: CGRect) -> CGRect {
        guard !rect.isNull, !rect.isInfinite else { return .zero }
        let x = rect.minX.rounded(), y = rect.minY.rounded()
        return CGRect(x: x, y: y, width: rect.maxX.rounded() - x, height: rect.maxY.rounded() - y)
    }
    /// 指针抓住了哪里。选区很小时仍要能整体移动，所以向内的感应范围不超过边长的四分之一。
    static func grip(at point: CGPoint, on rect: CGRect, reach: CGFloat) -> Grip? {
        guard rect.insetBy(dx: -reach, dy: -reach).contains(point) else { return nil }
        let inX = min(reach, rect.width / 4), inY = min(reach, rect.height / 4)
        var edges: Edges = []
        if point.x <= rect.minX + inX { edges.insert(.left) } else if point.x >= rect.maxX - inX { edges.insert(.right) }
        if point.y <= rect.minY + inY { edges.insert(.top) } else if point.y >= rect.maxY - inY { edges.insert(.bottom) }
        return edges.isEmpty ? .inside : .edges(edges)
    }

    // MARK: 摆放（点）

    /// 工具栏离选区多远。
    static let gap: CGFloat = 14
    /// 工具栏与小牌子离屏幕边至少多远。
    static let margin: CGFloat = 10

    /// 工具栏左对齐选区，依次试下、上、右、左；都放不下（选区几乎占满屏幕）才压在选区内侧底部。
    static func toolbar(_ size: CGSize, beside selection: CGRect, in bounds: CGRect) -> CGRect {
        let room = bounds.insetBy(dx: margin, dy: margin)
        let x = clamp(selection.minX, room.minX, room.maxX - size.width)
        let y = clamp(selection.maxY - size.height, room.minY, room.maxY - size.height)
        // 每个方向只看那一侧够不够，工具栏比屏幕宽时仍摆在选区外，从左端露出。
        let below = selection.maxY + gap, above = selection.minY - gap - size.height
        let right = selection.maxX + gap, left = selection.minX - gap - size.width
        if below + size.height <= room.maxY { return CGRect(origin: CGPoint(x: x, y: below), size: size) }
        if above >= room.minY { return CGRect(origin: CGPoint(x: x, y: above), size: size) }
        if right + size.width <= room.maxX { return CGRect(origin: CGPoint(x: right, y: y), size: size) }
        if left >= room.minX { return CGRect(origin: CGPoint(x: left, y: y), size: size) }
        return CGRect(origin: CGPoint(x: x, y: clamp(min(selection.maxY, bounds.maxY) - gap - size.height, room.minY, room.maxY - size.height)), size: size)
    }
    /// 全屏模式没有选区可靠，放在屏幕底部正中。
    static func toolbar(_ size: CGSize, in bounds: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: clamp(center(size, in: bounds), bounds.minX + margin, .infinity), y: bounds.maxY - 18 - size.height), size: size)
    }
    /// 尺寸标签左对齐选区，在上方；放不下或撞上工具栏就换到下方、右侧、左侧，实在没有地方才压进选区。
    static func label(_ size: CGSize, beside selection: CGRect, avoiding taken: [CGRect], in bounds: CGRect) -> CGRect {
        let far: CGFloat = 12, x = clamp(selection.minX, bounds.minX, bounds.maxX - size.width)
        return pick(size, [CGPoint(x: x, y: selection.minY - far - size.height), CGPoint(x: x, y: selection.maxY + far),
                           CGPoint(x: selection.maxX + far, y: selection.minY), CGPoint(x: selection.minX - far - size.width, y: selection.minY),
                           CGPoint(x: selection.minX + far, y: selection.minY + far)], avoiding: taken, in: bounds)
    }
    /// 窗口的名称牌在下方居中，放不下就放窗口内侧底部；点定后移到上方，下方让给工具栏。
    static func name(_ size: CGSize, of window: CGRect, isPicked: Bool, avoiding taken: [CGRect], in bounds: CGRect) -> CGRect {
        let far: CGFloat = 16, x = clamp((window.midX - size.width / 2).rounded(), bounds.minX + margin, bounds.maxX - margin - size.width)
        let inside = [window.maxY - far - size.height, window.minY + far]
        return pick(size, ([isPicked ? window.minY - far - size.height : window.maxY + far] + inside).map { CGPoint(x: x, y: $0) }, avoiding: taken, in: bounds)
    }
    /// 选中的屏幕，名称牌在顶部。
    static func name(_ size: CGSize, in bounds: CGRect) -> CGRect { CGRect(origin: CGPoint(x: center(size, in: bounds), y: bounds.minY + 16), size: size) }
    /// 没选中的屏幕，名称牌与按钮上下排在正中。
    static func names(_ name: CGSize, over button: CGSize, in bounds: CGRect) -> (name: CGRect, button: CGRect) {
        let y = (bounds.midY - (name.height + 12 + button.height) / 2).rounded()
        return (CGRect(origin: CGPoint(x: center(name, in: bounds), y: y), size: name),
                CGRect(origin: CGPoint(x: center(button, in: bounds), y: y + name.height + 12), size: button))
    }
    /// 放大镜在指针斜侧，依次试四个方向，尽量不盖住选区。
    static func loupe(_ size: CGSize, at point: CGPoint, avoiding taken: [CGRect], selection: CGRect? = nil, in bounds: CGRect) -> CGRect {
        let far: CGFloat = 20
        return pick(size, [CGPoint(x: point.x + far, y: point.y + far), CGPoint(x: point.x - far - size.width, y: point.y + far),
                           CGPoint(x: point.x + far, y: point.y - far - size.height), CGPoint(x: point.x - far - size.width, y: point.y - far - size.height)],
                    avoiding: taken, selection: selection, in: bounds)
    }
    /// 提示放在顶部正中，被占住或会盖住选区就放底部。
    static func hint(_ size: CGSize, avoiding taken: [CGRect], selection: CGRect? = nil, in bounds: CGRect) -> CGRect {
        let x = center(size, in: bounds)
        return pick(size, [CGPoint(x: x, y: bounds.minY + 28), CGPoint(x: x, y: bounds.maxY - 28 - size.height)], avoiding: taken, selection: selection, in: bounds)
    }
    /// 使用方的一句话：紧挨着选区自己的提示，提示不为它挪位置。
    static func notice(_ size: CGSize, beside hint: CGRect?, avoiding taken: [CGRect], selection: CGRect? = nil, in bounds: CGRect) -> CGRect {
        guard let hint else { return self.hint(size, avoiding: taken, selection: selection, in: bounds) }
        let x = center(size, in: bounds)
        return pick(size, [CGPoint(x: x, y: hint.maxY + 6), CGPoint(x: x, y: hint.minY - 6 - size.height),
                           CGPoint(x: x, y: bounds.maxY - 28 - size.height)], avoiding: taken, selection: selection, in: bounds)
    }
    private static func center(_ size: CGSize, in bounds: CGRect) -> CGFloat { (bounds.midX - size.width / 2).rounded() }
    /// 控件之间互不遮挡在先，不盖住选区在后。
    private static func pick(_ size: CGSize, _ origins: [CGPoint], avoiding taken: [CGRect], selection: CGRect? = nil, in bounds: CGRect) -> CGRect {
        let inside = origins.map { CGRect(origin: $0, size: size) }.filter(bounds.contains)
        let free = inside.filter { spot in !taken.contains(where: spot.intersects) }
        return free.first { spot in selection.map(spot.intersects) != true } ?? free.first ?? inside.first
            ?? clamp(CGRect(origin: origins[0], size: size), in: bounds)
    }
    private static func clamp(_ rect: CGRect, in bounds: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: clamp(rect.minX, bounds.minX, bounds.maxX - rect.width),
                               y: clamp(rect.minY, bounds.minY, bounds.maxY - rect.height)), size: rect.size)
    }
    /// 范围放不下时贴着低端。
    private static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { max(low, min(value, high)) }
}
