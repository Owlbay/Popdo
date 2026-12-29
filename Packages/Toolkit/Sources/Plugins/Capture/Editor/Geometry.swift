import CoreGraphics

/// 对象的位置、命中与调整。全是纯函数，坐标为图像像素、左上原点。
enum Handle: CaseIterable, Sendable {
    case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight
    /// 直线与箭头的两端。
    case start, end

    /// 在外框上的位置，0…1。
    fileprivate var anchor: CGPoint {
        let x: CGFloat = switch self { case .topLeft, .left, .bottomLeft, .start: 0; case .top, .bottom: 0.5; default: 1 }
        let y: CGFloat = switch self { case .topLeft, .top, .topRight, .start: 0; case .left, .right: 0.5; default: 1 }
        return CGPoint(x: x, y: y)
    }
    func position(in frame: CGRect) -> CGPoint { CGPoint(x: frame.minX + frame.width * anchor.x, y: frame.minY + frame.height * anchor.y) }
    static let corners: [Handle] = [.topLeft, .topRight, .bottomLeft, .bottomRight]
    static let box: [Handle] = [.topLeft, .topRight, .bottomLeft, .bottomRight, .top, .bottom, .left, .right]
}

extension CGPoint {
    static func + (a: CGPoint, b: CGVector) -> CGPoint { CGPoint(x: a.x + b.dx, y: a.y + b.dy) }
    static func - (a: CGPoint, b: CGPoint) -> CGVector { CGVector(dx: a.x - b.x, dy: a.y - b.y) }
    func clamped(to rect: CGRect) -> CGPoint { CGPoint(x: min(max(x, rect.minX), rect.maxX), y: min(max(y, rect.minY), rect.maxY)) }
    func middle(to other: CGPoint) -> CGPoint { CGPoint(x: (x + other.x) / 2, y: (y + other.y) / 2) }
}
extension CGVector { var length: CGFloat { hypot(dx, dy) } }
extension CGRect {
    init(from a: CGPoint, to b: CGPoint) { self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }
    /// 拖动某个把手后的矩形。越过对边时翻过去，尺寸始终为正。
    func dragging(_ handle: Handle, to point: CGPoint) -> CGRect {
        var (x0, y0, x1, y1) = (minX, minY, maxX, maxY)
        switch handle.anchor.x { case 0: x0 = point.x; case 1: x1 = point.x; default: break }
        switch handle.anchor.y { case 0: y0 = point.y; case 1: y1 = point.y; default: break }
        return CGRect(from: CGPoint(x: x0, y: y0), to: CGPoint(x: x1, y: y1))
    }
    /// 指针在哪条边上。与截图选区相同：范围很小时仍要能整体移动，所以向内的感应范围不超过边长的四分之一。
    func edge(at point: CGPoint, reach: CGFloat) -> Handle? {
        guard insetBy(dx: -reach, dy: -reach).contains(point) else { return nil }
        let inX = min(reach, width / 4), inY = min(reach, height / 4)
        if point.x <= minX + inX { return .left }
        if point.x >= maxX - inX { return .right }
        if point.y <= minY + inY { return .top }
        return point.y >= maxY - inY ? .bottom : nil
    }
}
extension Collection where Element == CGPoint {
    var box: CGRect {
        guard let first else { return .null }
        var (x0, y0, x1, y1) = (first.x, first.y, first.x, first.y)
        for point in self { x0 = Swift.min(x0, point.x); y0 = Swift.min(y0, point.y); x1 = Swift.max(x1, point.x); y1 = Swift.max(y1, point.y) }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

extension Mark {
    /// 把手所在的外框，不含线宽。
    var frame: CGRect {
        switch shape {
        case .pen(let points), .highlight(let points), .mosaicBrush(let points, _): points.box
        case .line(let a, let b), .arrow(let a, let b), .measure(let a, let b, _): CGRect(from: a, to: b)
        case .rectangle(let rect), .ellipse(let rect), .spotlight(let rect), .redaction(let rect), .mosaicBox(let rect, _): rect
        case .text(let block): CGRect(origin: block.origin, size: TextLayout(block, size: size, ink: ink).used)
        case .number(_, let center): CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
        }
    }
    /// 可能画到的全部范围，重画与裁掉看不见的对象都按它。
    var bounds: CGRect {
        switch shape {
        case .pen, .highlight, .mosaicBrush, .line, .rectangle, .ellipse: frame.insetBy(dx: -size / 2 - 1, dy: -size / 2 - 1)
        case .measure: frame.insetBy(dx: -60 * size, dy: -10 * size)
        case .spotlight: frame.insetBy(dx: -1, dy: -1)
        case .arrow: frame.insetBy(dx: -size * 4 - 1, dy: -size * 4 - 1)
        case .text: frame.insetBy(dx: -size / 4, dy: -size / 4)   // 个别字形会伸出行框
        case .number: frame.insetBy(dx: -1, dy: -1)
        case .redaction(let rect), .mosaicBox(let rect, _): rect.integral.insetBy(dx: -1, dy: -1)
        }
    }

    // MARK: 命中
    /// 空心形状只认边线，这样在大矩形里面仍能点到别的东西。
    func contains(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        guard bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { return false }
        switch shape {
        case .text, .redaction, .mosaicBox, .spotlight: return true
        case .number(_, let center): return (point - center).length <= size / 2 + tolerance
        case .pen(let points), .highlight(let points), .mosaicBrush(let points, _): return Self.isNear(point, Self.smooth(points), size, tolerance)
        case .line(let a, let b), .measure(let a, let b, _): return Self.isNear(point, Self.smooth([a, b]), size, tolerance)
        case .arrow(let a, let b):
            if Self.isNear(point, Self.smooth([a, b]), size, tolerance) { return true }
            guard let head = Self.arrowHead(from: a, to: b, size: size) else { return false }
            return head.path.contains(point) || Self.isNear(point, head.path, head.outline, tolerance)
        case .rectangle(let rect): return Self.isNear(point, CGPath(rect: rect, transform: nil), size, tolerance)
        case .ellipse(let rect): return Self.isNear(point, CGPath(ellipseIn: rect, transform: nil), size, tolerance)
        }
    }
    private static func isNear(_ point: CGPoint, _ path: CGPath, _ size: CGFloat, _ tolerance: CGFloat) -> Bool {
        path.copy(strokingWithWidth: size + tolerance * 2, lineCap: .round, lineJoin: .round, miterLimit: 4).contains(point)
    }
    /// 箭头的头部，画和命中共用。`path` 是三个角的圆心连成的三角形，填满再描 `outline` 粗的边就是整个头；杆粗 `shaft`，画到 `neck` 为止。
    static func arrowHead(from a: CGPoint, to b: CGPoint, size: CGFloat) -> (path: CGPath, outline: CGFloat, shaft: CGFloat, neck: CGPoint)? {
        let along = b - a, length = along.length
        guard length > 0 else { return nil }
        // 很短的箭头连头带杆一起缩小，不会只剩一个头。`round` 是箭头三个角的圆角半径，整个头不超出 head 见方。
        let head = min(length * 0.7, size * 8), width = min(size, head / 4), round = width * 0.375, unit = CGVector(dx: along.dx / length, dy: along.dy / length)
        func point(_ back: CGFloat, _ side: CGFloat) -> CGPoint { CGPoint(x: b.x - unit.dx * back - unit.dy * side, y: b.y - unit.dy * back + unit.dx * side) }
        let path = CGMutablePath()
        path.addLines(between: [point(round, 0), point(head - round, head / 2 - round), point(head - round, round - head / 2)])
        path.closeSubpath()
        return (path, round * 2, width, point(head * 0.7, 0))
    }
    /// 过各段中点的曲线。只在末尾加点时，前面的部分不变，因此拖动中只需重画尾巴。
    static func smooth(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: first)
        for (point, next) in zip(points.dropFirst(), points.dropFirst(2)) { path.addQuadCurve(to: point.middle(to: next), control: point) }
        path.addLine(to: last)
        return path
    }

    // MARK: 调整
    var handles: [Handle] {
        switch shape {
        case .line, .arrow, .measure: [.start, .end]
        case .number: Handle.corners
        case .text: Handle.corners + [.left, .right]
        default: Handle.box
        }
    }
    /// 刚画完、工具没换时露出的把手。四边的不露；画笔、荧光笔与编号一个都不露，下一笔常常就从旁边起笔。
    var quickHandles: [Handle] {
        switch shape {
        case .pen, .highlight, .number: []
        case .line, .arrow, .measure, .text: handles
        default: Handle.corners
        }
    }
    /// 盖住它全部像素的矩形：涂抹的把整笔包住。
    var cover: CGRect { if case .mosaicBrush = shape { frame.insetBy(dx: -size / 2, dy: -size / 2) } else { frame } }
    func position(of handle: Handle) -> CGPoint {
        switch (shape, handle) {
        case (.measure(let a, _, _), .start), (.line(let a, _), .start), (.arrow(let a, _), .start): a
        case (.measure(_, let b, _), .end), (.line(_, let b), .end), (.arrow(_, let b), .end): b
        default: handle.position(in: frame)
        }
    }
    func moved(by offset: CGVector) -> Mark {
        var mark = self
        let shift = { (rect: CGRect) in rect.offsetBy(dx: offset.dx, dy: offset.dy) }, all = { (points: [CGPoint]) in points.map { $0 + offset } }
        switch shape {
        case .pen(let points): mark.shape = .pen(all(points))
        case .highlight(let points): mark.shape = .highlight(all(points))
        case .mosaicBrush(let points, let block): mark.shape = .mosaicBrush(all(points), block: block)
        case .line(let a, let b): mark.shape = .line(a + offset, b + offset)
        case .arrow(let a, let b): mark.shape = .arrow(a + offset, b + offset)
        case .spotlight(let rect): mark.shape = .spotlight(shift(rect))
        case .measure(let a, let b, let scale): mark.shape = .measure(a + offset, b + offset, scale: scale)
        case .rectangle(let rect): mark.shape = .rectangle(shift(rect))
        case .ellipse(let rect): mark.shape = .ellipse(shift(rect))
        case .redaction(let rect): mark.shape = .redaction(shift(rect))
        case .mosaicBox(let rect, let block): mark.shape = .mosaicBox(shift(rect), block: block)
        case .number(let number, let center): mark.shape = .number(number, at: center + offset)
        case .text(var block): block.origin = block.origin + offset; mark.shape = .text(block)
        }
        return mark
    }
    /// 遮挡与框选马赛克至少占一个像素：正好横着或竖着拖时高或宽为 0，画出来什么都没有，用户却以为遮住了。
    func visible(within area: CGRect) -> Mark {
        func filled(_ rect: CGRect) -> CGRect {
            let whole = rect.integral
            var rect = rect
            if whole.width < 1 { rect.origin.x = min(whole.minX, area.maxX - 1); rect.size.width = 1 }
            if whole.height < 1 { rect.origin.y = min(whole.minY, area.maxY - 1); rect.size.height = 1 }
            return rect
        }
        var mark = self
        switch shape {
        case .redaction(let rect): mark.shape = .redaction(filled(rect))
        case .mosaicBox(let rect, let block): mark.shape = .mosaicBox(filled(rect), block: block)
        default: break
        }
        return mark
    }
    /// 限制移动距离：至少留一角在画面里，否则再也点不到它。
    func moved(by offset: CGVector, keepingWithin area: CGRect, margin: CGFloat) -> Mark {
        let frame = frame, x = min(margin, frame.width), y = min(margin, frame.height)
        return moved(by: CGVector(dx: min(max(offset.dx, area.minX + x - frame.maxX), area.maxX - x - frame.minX),
                                  dy: min(max(offset.dy, area.minY + y - frame.maxY), area.maxY - y - frame.minY)))
    }
    /// - Parameter smallest: 文字与编号缩到多小为止。
    func dragging(_ handle: Handle, to point: CGPoint, smallest: CGFloat) -> Mark {
        var mark = self
        let old = frame, new = old.dragging(handle, to: point)
        func fit(_ points: [CGPoint]) -> [CGPoint] {
            points.map {
                CGPoint(x: old.width > 0 ? new.minX + ($0.x - old.minX) * new.width / old.width : $0.x,
                        y: old.height > 0 ? new.minY + ($0.y - old.minY) * new.height / old.height : $0.y)
            }
        }
        switch shape {
        case .line(let a, let b): mark.shape = handle == .start ? .line(point, b) : .line(a, point)
        case .arrow(let a, let b): mark.shape = handle == .start ? .arrow(point, b) : .arrow(a, point)
        case .pen(let points): mark.shape = .pen(fit(points))
        case .highlight(let points): mark.shape = .highlight(fit(points))
        case .mosaicBrush(let points, let block): mark.shape = .mosaicBrush(fit(points), block: block)
        case .spotlight: mark.shape = .spotlight(new)
        case .measure(let a, let b, let scale): mark.shape = handle == .start ? .measure(point, b, scale: scale) : .measure(a, point, scale: scale)
        case .rectangle: mark.shape = .rectangle(new)
        case .ellipse: mark.shape = .ellipse(new)
        case .redaction: mark.shape = .redaction(new)
        case .mosaicBox(_, let block): mark.shape = .mosaicBox(new, block: block)
        case .number(let number, let center):
            // 圆心不动，边缘跟着指针。
            mark.size = max(smallest, 2 * max(abs(point.x - center.x), abs(point.y - center.y)))
            mark.shape = .number(number, at: center)
        case .text(var block):
            if handle == .left || handle == .right {
                let right = old.maxX
                block.wrap = max(smallest * 2, handle == .right ? point.x - old.minX : right - point.x)
                if handle == .left { block.origin.x = right - block.wrap }
            } else {
                // 四角改字号，对角不动；换行宽度跟着变，断行因此保持原样。
                let fixed = CGPoint(x: old.minX + old.width * (1 - handle.anchor.x), y: old.minY + old.height * (1 - handle.anchor.y))
                let factor = max(smallest / size, max(abs(point.x - fixed.x) / max(old.width, 1), abs(point.y - fixed.y) / max(old.height, 1)))
                mark.size = size * factor
                block.wrap *= factor
                let scaled = TextLayout(block, size: mark.size, ink: ink).used
                block.origin = CGPoint(x: handle.anchor.x == 0 ? fixed.x - scaled.width : fixed.x, y: handle.anchor.y == 0 ? fixed.y - scaled.height : fixed.y)
            }
            mark.shape = .text(block)
        }
        return mark
    }
}
