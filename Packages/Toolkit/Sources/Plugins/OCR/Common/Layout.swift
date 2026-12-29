import CoreGraphics

/// 阅读顺序。只看行框，不看文字。
public enum Layout {
    /// 栏沟至少这么多倍行高，两栏的间隔才不会与词距混淆。
    static let gutter: CGFloat = 2

    /// 排好的次序，与这个次序靠不靠得住。
    public static func arrange(_ lines: [OcrLine]) -> (lines: [OcrLine], order: Recognition.Order) {
        let framed = lines.compactMap { line in line.frame.map { (line: line, frame: $0) } }
        guard framed.count == lines.count else { return (lines, .unknown) }
        guard !framed.isEmpty else { return ([], .certain) }
        let heights = framed.map(\.frame.height).sorted(), width = heights[heights.count / 2] * gutter
        let columns = split(framed, width)
        if columns.count > 1 { return (columns.flatMap { rows($0).joined() }.map(\.line), .uncertain(.columns)) }
        // 通栏标题或页脚会挡住栏沟。按跨过栏沟的行分段，每段仍须满足两侧各有两行并排的要求。
        let rows = rows(framed)
        let gaps = rows.flatMap { row in zip(row, row.dropFirst()).map { (left: $0.frame.maxX, right: $1.frame.minX) } }.filter { $0.right - $0.left >= width }
        for i in gaps.indices {
            let gap = gaps[i]
            guard let other = gaps[..<i].first(where: { min($0.right, gap.right) - max($0.left, gap.left) >= width }) else { continue }
            let middle = (max(gap.left, other.left) + min(gap.right, other.right)) / 2
            var ordered: [Framed] = [], section: [Framed] = []
            func flush() {
                guard !section.isEmpty else { return }
                for column in split(section, width) { ordered += Self.rows(column).joined() }
                section.removeAll(keepingCapacity: true)
            }
            for row in rows {
                if row.contains(where: { $0.frame.minX < middle && $0.frame.maxX > middle }) {
                    flush()
                    ordered += row
                } else { section += row }
            }
            flush()
            return (ordered.map(\.line), .uncertain(.columns))
        }
        return (rows.joined().map(\.line), .certain)
    }

    private typealias Framed = (line: OcrLine, frame: CGRect)
    /// 纵向中心相差不到较矮者的一半算同一排。自上而下，排内从左到右。
    private static func rows(_ lines: [Framed]) -> [[Framed]] {
        var rows: [[Framed]] = []
        for line in lines.sorted(by: { $0.frame.midY < $1.frame.midY }) {
            if let first = rows.last?.first, line.frame.midY - first.frame.midY < min(first.frame.height, line.frame.height) / 2 { rows[rows.count - 1].append(line) } else { rows.append([line]) }
        }
        return rows.map { $0.sorted { $0.frame.minX < $1.frame.minX } }
    }
    /// 沿栏沟分开，从左到右。栏沟是没有任何行碰到的一条竖带，两侧各有至少两行与对面并排。
    private static func split(_ lines: [Framed], _ width: CGFloat) -> [[Framed]] {
        let sorted = lines.sorted { $0.frame.minX < $1.frame.minX }
        var right = sorted[0].frame.maxX
        for index in sorted.indices.dropFirst() {
            if sorted[index].frame.minX - right >= width {
                let before = Array(sorted[..<index]), after = Array(sorted[index...])
                func beside(_ some: [Framed], _ others: [Framed]) -> Int { some.count { one in others.contains { $0.frame.minY < one.frame.maxY && one.frame.minY < $0.frame.maxY } } }
                if beside(before, after) >= 2, beside(after, before) >= 2 { return [before] + split(after, width) }
            }
            right = max(right, sorted[index].frame.maxX)
        }
        return [lines]
    }
}
