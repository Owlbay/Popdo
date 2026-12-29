import CoreGraphics
import Foundation

/// 整表里的一组。分栏只认编号、标题、每行的高度，不认识条目本身。
struct SheetGroup: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        var id: String
        /// 各档的行高，次序同 `Tier.allCases`。
        private var heights: [CGFloat]
        /// 冲突行两行高：调用方按档位给（行高 × 2 − 6）。
        init(id: String, height: (SheetLayout.Tier) -> CGFloat = { $0.rowHeight }) {
            (self.id, heights) = (id, SheetLayout.Tier.allCases.map(height))
        }
        func height(_ tier: SheetLayout.Tier) -> CGFloat { heights[tier.rawValue] }
    }
    var id: String
    /// 末尾那句话没有标题。
    var title: String?
    var rows: [Row]
}

/// 整表放多大、分几栏（规格 specs/shortcut-sheet 第 4 节）。纯函数。
struct SheetLayout: Equatable, Sendable {
    /// 从大到小。
    enum Tier: Int, CaseIterable, Sendable {
        case huge, large, medium, small

        var rowHeight: CGFloat { [30, 26, 23, 20][rawValue] }
        var titleHeight: CGFloat { [38, 34, 30, 27][rawValue] }
        var columnWidth: CGFloat { [304, 264, 232, 204][rawValue] }
        var rowFont: CGFloat { [16, 14, 13, 12][rawValue] }
        var titleFont: CGFloat { [19, 17, 15, 14][rawValue] }
        /// 修饰键那一段的宽，⌃⌥⇧⌘ 放得下：它们靠右，主键才对得成一列。
        var modifierWidth: CGFloat { [70, 62, 57, 53][rawValue] }
    }
    struct Item: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            /// 拆开的组在下一栏重复标题，两格的 `group` 相同。
            case title(group: String, text: String)
            case row(String)
        }
        var kind: Kind
        /// 离这一栏顶上多远。
        var y: CGFloat, height: CGFloat
    }
    struct Column: Equatable, Sendable { var items: [Item] }

    /// 可用区比屏幕可见区四边各缩多少、最宽多少。
    static let margin: CGFloat = 24, widest: CGFloat = 2000
    /// 内边距、底栏、组与组之间、表最矮多少。
    static let padding: CGFloat = 16, footer: CGFloat = 40, gap: CGFloat = 8, shortest: CGFloat = 320

    var tier: Tier
    /// 表的高度，不含内边距与底栏。
    var height: CGFloat
    var columns: [Column]
    /// 一屏看得到几栏。内容用不满时就是实际栏数，面板照它定宽。
    var visibleColumns: Int
    /// 左边留给说明的几栏，不在 `columns` 里，在最前面跟着一起滚。
    var reserved = 0
    var scrolls: Bool { columns.count > visibleColumns }

    /// front：首屏内容；rest：固定按键、系统、末尾一句。area：可用区减去内边距与底栏。reserved：左边预留几栏。
    static func plan(front: [SheetGroup], rest: [SheetGroup], in area: CGSize, reserved: Int = 0) -> SheetLayout {
        // 没有首屏内容时由后面的来定大小，不然它们会挤在最矮的表里。
        guard !front.isEmpty || rest.isEmpty else { return plan(front: rest, rest: [], in: area, reserved: reserved) }
        func count(_ tier: Tier) -> Int { max(1, Int(area.width / tier.columnWidth) - reserved) }
        // 每一档先试不拆组，再试拆组；都放不下就用最小一档拆组，向右滚。
        let fit = Tier.allCases.lazy.flatMap { tier in [true, false].map { (tier: tier, whole: $0) } }
            .first { fill(front, $0.tier, area.height, whole: $0.whole).count <= count($0.tier) }
        let (tier, whole) = fit ?? (.small, false)
        // 固定按键与系统另起一栏往右接。
        func columns(_ height: CGFloat) -> [Column] { fill(front, tier, height, whole: whole) + fill(rest, tier, height, whole: true) }
        var height = area.height
        if fit != nil {
            // 压到刚好放得下。不拆组时，原来整组放得下的不能因为压矮了被拆开。
            var floor = min(shortest, area.height)
            if whole { floor = max(floor, front.map { total($0, tier) }.filter { $0 <= area.height }.max() ?? 0) }
            if fill(front, tier, height, whole: whole).count < count(tier) {
                // 首屏占不满：固定按键与系统也算进去，取全部放得下的最小高度，放不下就用满。
                // 从矮的试起：放不进一整栏的组才拆，所以矮一点反而可能少一栏，不能一失败就停。
                let heights = [floor] + stride(from: height, to: floor, by: -10).reversed()
                height = heights.first { columns($0).count <= count(tier) } ?? height
            } else {
                while height > floor {
                    let lower = max(floor, height - 10)
                    guard fill(front, tier, lower, whole: whole).count <= count(tier) else { break }
                    height = lower
                }
            }
        }
        let columns = columns(height)
        return SheetLayout(tier: tier, height: height, columns: columns, visibleColumns: min(count(tier), columns.count), reserved: reserved)
    }

    private static func total(_ group: SheetGroup, _ tier: Tier) -> CGFloat {
        group.rows.reduce(group.title == nil ? 0 : tier.titleHeight) { $0 + $1.height(tier) }
    }

    /// 从上往下填，满了换栏。whole：放得进一整栏的组不拆；要拆的组，标题后面至少跟两行。
    private static func fill(_ groups: [SheetGroup], _ tier: Tier, _ height: CGFloat, whole: Bool) -> [Column] {
        var columns: [Column] = [], items: [Item] = [], y: CGFloat = 0
        func turn() {
            columns.append(Column(items: items))
            (items, y) = ([], 0)
        }
        func add(_ kind: Item.Kind, _ size: CGFloat) {
            items.append(Item(kind: kind, y: y, height: size))
            y += size
        }
        for group in groups {
            let head = group.title == nil ? 0 : tier.titleHeight
            func addTitle() { if let text = group.title { add(.title(group: group.id, text: text), head) } }
            let all = total(group, tier)
            let need = whole && all <= height ? all : group.rows.prefix(2).reduce(head) { $0 + $1.height(tier) }
            if y > 0 {
                if y + gap + need > height { turn() } else { y += gap }
            }
            addTitle()
            for row in group.rows {
                let size = row.height(tier)
                // 栏里还一行都没有时不换：可用区矮得离谱时宁可超出，不留只有标题的栏。
                if y + size > height, case .row = items.last?.kind {
                    turn()
                    addTitle()
                }
                add(.row(row.id), size)
            }
        }
        if !items.isEmpty { turn() }
        return columns
    }
}
