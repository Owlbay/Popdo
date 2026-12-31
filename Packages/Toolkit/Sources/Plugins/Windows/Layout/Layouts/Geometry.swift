import CoreGraphics

/// 全部是纯函数。坐标一律用 CG 全局坐标（左上为原点、逻辑点），与辅助功能、`CGWindowList` 一致。
enum Geometry {
    /// 三分后每段至少这么宽、二分后每段至少这么高，边距与间距的上限由它倒推。
    static let minimumZone = CGSize(width: 160, height: 120)

    /// 把一段长度分成 n 段，奇数余量归末段（WIN-07）。
    static func segments(_ length: Int, _ n: Int, gap: Int) -> [(start: Int, length: Int)] {
        let total = length - (n - 1) * gap, each = total / n
        return (0..<n).map { ($0 * (each + gap), $0 == n - 1 ? total - each * (n - 1) : each) }
    }
    static func rect(_ zone: Zone, in visible: CGRect, margin: Int, gap: Int) -> CGRect {
        let area = area(of: visible, margin: margin)
        // 跨几段时中间的间距算在内，与相邻的一段之间正好留一条。
        func span(_ length: CGFloat, _ n: Int, _ first: Int, _ count: Int) -> (CGFloat, CGFloat) {
            let parts = segments(Int(length), n, gap: gap), last = parts[first + count - 1]
            return (CGFloat(parts[first].start), CGFloat(last.start + last.length - parts[first].start))
        }
        let (x, width) = span(area.width, zone.cols, zone.col, zone.colSpan), (y, height) = span(area.height, zone.rows, zone.row, zone.rowSpan)
        return CGRect(x: area.minX + x, y: area.minY + y, width: width, height: height)
    }
    static func area(of visible: CGRect, margin: Int) -> CGRect { visible.insetBy(dx: CGFloat(margin), dy: CGFloat(margin)) }

    /// 边距与间距各自最多能设到多少：另一项不动，在每一块屏上都还放得下。没有屏幕时不许加。
    static func limit(for displays: [CGRect], margin: Int, gap: Int) -> (margin: Int, gap: Int) {
        // 三分沿长边，二分两个方向都有。
        let cuts = displays.flatMap { area -> [(length: Int, parts: Int, each: Int)] in
            let isPortrait = area.height > area.width, wide = Int(minimumZone.width), high = Int(minimumZone.height)
            return [(Int(area.width), isPortrait ? 2 : 3, wide), (Int(area.height), isPortrait ? 3 : 2, high)]
        }
        return (max(0, cuts.map { ($0.length - ($0.parts - 1) * gap - $0.parts * $0.each) / 2 }.min() ?? 0),
                max(0, cuts.map { ($0.length - 2 * margin - $0.parts * $0.each) / ($0.parts - 1) }.min() ?? 0))
    }
    /// 换了小屏放不下时按能容纳的最大值用，不回写设置。
    static func spacing(_ settings: LayoutSettings, in visible: CGRect) -> (margin: Int, gap: Int) {
        let margin = min(settings.screenMargin, limit(for: [visible], margin: 0, gap: 0).margin)
        return (margin, min(settings.windowGap, limit(for: [visible], margin: margin, gap: 0).gap))
    }

    /// 窗口该去哪里。还原与换屏不由它算，返回 nil。
    static func target(for action: LayoutAction, current: CGRect, on display: Display, settings: LayoutSettings, step: Int = 0, canResize: Bool = true) -> CGRect? {
        let (margin, gap) = spacing(settings, in: display.visible), area = area(of: display.visible, margin: margin)
        if !canResize {
            if action.needsResizing { return nil }
            if action == .leftHalf || action == .rightHalf {
                let x = action == .leftHalf ? area.minX : area.maxX - current.width
                return shifted(CGRect(x: x, y: current.minY, width: current.width, height: current.height), into: area)
            }
        }
        if let zone = action.zone(isPortrait: display.isPortrait, step: step) { return rect(zone, in: display.visible, margin: margin, gap: gap) }
        switch action {
        case .center: return centered(current.size, at: CGPoint(x: area.midX, y: area.midY), in: area)
        case .maxHeight: return CGRect(x: current.minX, y: area.minY, width: current.width, height: area.height)
        case .larger, .smaller:
            // 已经比上限大、比下限小的那一边不动：「放大」不该缩，「缩小」不该涨。
            func resized(_ now: CGFloat, _ full: CGFloat) -> CGFloat {
                let step = (full * 0.05).rounded(), least = (full * 0.25).rounded()
                return action == .larger ? max(now, min(full, now + step)) : min(now, max(least, now - step))
            }
            return centered(CGSize(width: resized(current.width, area.width), height: resized(current.height, area.height)),
                            at: CGPoint(x: current.midX, y: current.midY), in: area)
        default: return nil
        }
    }
    static func centered(_ size: CGSize, at center: CGPoint, in area: CGRect) -> CGRect {
        shifted(CGRect(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded(), width: size.width, height: size.height), into: area)
    }
    /// 不改大小，整体挪进去；放不下时贴着左上，标题栏因此总够得着。
    static func shifted(_ rect: CGRect, into area: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: max(area.minX, min(rect.minX, area.maxX - rect.width)), y: max(area.minY, min(rect.minY, area.maxY - rect.height))), size: rect.size)
    }
    /// 标题栏是否够不着：上沿在可用区外，或左右都伸出去、整个在外面，两头的按钮都点不到（WIN-13）。
    static func isOutOfReach(_ rect: CGRect, in visible: CGRect) -> Bool {
        rect.minY < visible.minY || rect.minY >= visible.maxY || rect.minX >= visible.maxX || rect.maxX <= visible.minX
            || (rect.minX < visible.minX && rect.maxX > visible.maxX)
    }
    /// 现在正好摆成哪个分区；不靠记录，重启后也认得。
    static func knownAction(of rect: CGRect, on display: Display, settings: LayoutSettings, step: Int = 0) -> LayoutAction? {
        LayoutAction.allCases.first { action in
            action.zone(isPortrait: display.isPortrait) != nil && target(for: action, current: rect, on: display, settings: settings, step: step)?.isClose(to: rect) == true
        }
    }
}

extension CGRect {
    /// 四边都差不到 1 点。应用会把尺寸取整，差一点点不算没做到。
    func isClose(to other: CGRect) -> Bool { origin.isClose(to: other.origin) && abs(maxX - other.maxX) < 1 && abs(maxY - other.maxY) < 1 }
}
extension CGSize {
    func isClose(to other: CGSize) -> Bool { abs(width - other.width) < 1 && abs(height - other.height) < 1 }
}
extension CGPoint {
    func isClose(to other: CGPoint) -> Bool { abs(x - other.x) < 1 && abs(y - other.y) < 1 }
}
