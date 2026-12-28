import CoreGraphics
@testable import ShortcutsMap
import Testing

/// 四档大小与分栏（规格第 4 节）。
@Suite struct 分栏 {
    static func group(_ id: String, _ count: Int, title: String? = "组") -> SheetGroup {
        SheetGroup(id: id, title: title, rows: (0..<count).map { SheetGroup.Row(id: "\(id).\($0)") })
    }
    static func groups(_ counts: [Int]) -> [SheetGroup] { counts.enumerated().map { group("g\($0.offset)", $0.element) } }
    /// 每一栏写成「组id:行数」。
    static func shape(_ layout: SheetLayout) -> [[String]] {
        layout.columns.map { column in
            var out: [(String, Int)] = []
            for item in column.items {
                switch item.kind {
                case .title(let id, _): out.append((id, 0))
                case .row:
                    // 末尾那句没有标题，可能是一栏的第一格。
                    if out.isEmpty { out.append(("无标题", 0)) }
                    out[out.count - 1].1 += 1
                }
            }
            return out.map { "\($0.0):\($0.1)" }
        }
    }

    // MARK: 估算表

    static let small = [2, 4, 3, 2, 1, 1, 1, 1, 4, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1]
    static let usual = [5, 14, 11, 5, 4, 2, 4, 2, 14, 8, 5, 1, 2, 2, 1, 1, 1, 1, 4, 1]
    static let sizes = [small, usual, usual.map { $0 * 2 }, usual.map { $0 * 3 }]

    typealias Cell = (tier: SheetLayout.Tier, scrolls: Bool)
    static let table: [(screen: CGSize, cells: [Cell])] = [
        (CGSize(width: 1280, height: 800), [(.large, false), (.medium, false), (.small, true), (.small, true)]),
        (CGSize(width: 1440, height: 900), [(.huge, false), (.large, false), (.small, true), (.small, true)]),
        (CGSize(width: 1512, height: 982), [(.huge, false), (.large, false), (.small, false), (.small, true)]),
        (CGSize(width: 1728, height: 1117), [(.huge, false), (.huge, false), (.medium, false), (.small, false)]),
        (CGSize(width: 1920, height: 1080), [(.huge, false), (.huge, false), (.medium, false), (.small, false)]),
    ]

    @Test(arguments: 0..<5, 0..<4) func 估算表逐格相同(screen: Int, size: Int) {
        let (display, cells) = Self.table[screen]
        // 屏宽减四边（最多 2000）减内边距；屏高减菜单栏 30、四边、底栏、内边距。
        let area = CGSize(width: min(display.width - 48, 2000) - 32, height: display.height - 30 - 48 - 40 - 32)
        let front = Self.groups(Self.sizes[size]) + [Self.group("own", 7)]
        let layout = SheetLayout.plan(front: front, rest: [], in: area)
        #expect(layout.tier == cells[size].tier && layout.scrolls == cells[size].scrolls)
        #expect(layout.height <= area.height && layout.height >= SheetLayout.shortest)
        #expect(layout.columns.allSatisfy { $0.items.allSatisfy { $0.y + $0.height <= layout.height } })
        #expect(layout.columns.flatMap(\.items).filter { if case .row = $0.kind { true } else { false } }.count == front.map(\.rows.count).reduce(0, +))
    }

    // MARK: 拆与不拆

    @Test func 放得下就不拆组_整组挪到下一栏() {
        // 特大：一栏 400 高，第一组 38+6×30=218，第二组剩下 174 放不下整组。
        let layout = SheetLayout.plan(front: Self.groups([6, 6]), rest: [], in: CGSize(width: 700, height: 400))
        #expect(layout.tier == .huge && Self.shape(layout) == [["g0:6"], ["g1:6"]])
    }
    @Test func 压矮时不把原来整组放得下的拆开() {
        let layout = SheetLayout.plan(front: Self.groups([12]), rest: [], in: CGSize(width: 1300, height: 700))
        #expect(Self.shape(layout) == [["g0:12"]] && layout.height == 38 + 12 * 30)
    }
    @Test func 不拆放不下时_同一档先试拆组_再换小一档() {
        // 特大两栏、400 高：整组排要三栏，拆开两栏就够。
        let layout = SheetLayout.plan(front: Self.groups([6, 6, 6]), rest: [], in: CGSize(width: 620, height: 400))
        #expect(layout.tier == .huge && layout.height == 360 && Self.shape(layout) == [["g0:6", "g1:3"], ["g1:3", "g2:6"]])
    }
    @Test func 拆组时标题后至少两行_下一栏重复标题() {
        // 第一组之后只够标题加一行：整个第二组的开头挪走。
        let moved = SheetLayout.plan(front: Self.groups([8, 30]), rest: [], in: CGSize(width: 204, height: 250))
        #expect(moved.tier == .small && moved.scrolls && Self.shape(moved)[0] == ["g0:8"])
        // 够标题加两行：从这里拆，下一栏重复标题。
        let split = SheetLayout.plan(front: Self.groups([5, 30]), rest: [], in: CGSize(width: 204, height: 250))
        #expect(Array(Self.shape(split).prefix(2)) == [["g0:5", "g1:4"], ["g1:11"]])
        #expect(split.columns[1].items.first == .init(kind: .title(group: "g1", text: "组"), y: 0, height: 27))
    }
    @Test func 一组比一栏还高_拆开排完() {
        let layout = SheetLayout.plan(front: Self.groups([100]), rest: [], in: CGSize(width: 2000, height: 400))
        #expect(!layout.scrolls && Self.shape(layout).allSatisfy { $0.count == 1 && $0[0].hasPrefix("g0:") })
        #expect(layout.columns.flatMap(\.items).count == 100 + layout.columns.count)
    }
    @Test func 冲突行按档位给高度() {
        let rows = (0..<2).map { SheetGroup.Row(id: "c\($0)") { $0.rowHeight * 2 - 6 } }
        let layout = SheetLayout.plan(front: [SheetGroup(id: "conflict", title: "冲突", rows: rows)], rest: [], in: CGSize(width: 1000, height: 600))
        #expect(layout.columns[0].items.map(\.height) == [38, 54, 54] && layout.columns[0].items.map(\.y) == [0, 38, 92])
    }

    // MARK: 固定按键与系统

    /// 同样的宽与预留、换一个高度，全部内容排几栏。用来核对「再矮一点就放不下」。
    static func fits(_ front: [SheetGroup], _ rest: [SheetGroup], width: CGFloat, height: CGFloat, reserved: Int = 0) -> Bool {
        !SheetLayout.plan(front: front, rest: rest, in: CGSize(width: width, height: height), reserved: reserved).scrolls
    }
    static func rows(_ layout: SheetLayout) -> Int { layout.columns.flatMap(\.items).filter { if case .row = $0.kind { true } else { false } }.count }

    @Test func 首屏占不满_全部放不下就用最大高度_不改档位() {
        let area = CGSize(width: 1216, height: 650)
        let alone = SheetLayout.plan(front: Self.groups([10]), rest: [], in: area)
        let rest = [Self.group("fixed", 40), Self.group("system", 20), Self.group("tail", 1, title: nil)]
        let both = SheetLayout.plan(front: Self.groups([10]), rest: rest, in: area)
        #expect(both.tier == alone.tier && alone.height == 38 + 10 * 30 && both.height == area.height)
        #expect(both.columns.first == alone.columns.first && both.columns.count > both.visibleColumns && both.visibleColumns == 4)
        #expect(Self.shape(both)[1][0].hasPrefix("fixed:"))
        #expect(both.columns.last?.items.last?.kind == .row("tail.0"))
    }
    @Test func 首屏占不满_全部放得下就取最小高度_不用滚() {
        let front = Self.groups([3]), rest = [Self.group("fixed", 20), Self.group("system", 24)], area = CGSize(width: 1216, height: 750)
        let layout = SheetLayout.plan(front: front, rest: rest, in: area)
        // 特大四栏，后面三栏装 44 行：比只照首屏压的 320 高，比最大的 750 矮。
        #expect(layout.tier == .huge && layout.visibleColumns == 4 && !layout.scrolls && Self.rows(layout) == 47)
        #expect(layout.height > SheetLayout.shortest && layout.height < area.height)
        #expect(!Self.fits(front, rest, width: area.width, height: layout.height - 10))
    }
    @Test func 首屏占不满_压矮时首屏的组不拆() {
        // 首屏一组 38+18×30=578，全部内容 320 高就放得下（首屏拆成两栏），仍留 578。
        let layout = SheetLayout.plan(front: Self.groups([18]), rest: [Self.group("fixed", 5)], in: CGSize(width: 1968, height: 900))
        #expect(layout.height == 578 && Self.shape(layout) == [["g0:18"], ["fixed:5"]])
    }
    @Test func 首屏占满_高度只由首屏定_后面有多少都一样() {
        // 特大四栏，每组 38+15×30=488 占一栏。
        let front = Self.groups([15, 15, 15, 15]), area = CGSize(width: 1216, height: 750)
        let alone = SheetLayout.plan(front: front, rest: [], in: area)
        #expect(alone.tier == .huge && alone.height == 488 && alone.columns.count == 4)
        for count in [1, 20, 100] {
            let both = SheetLayout.plan(front: front, rest: [Self.group("fixed", count)], in: area)
            #expect(both.tier == alone.tier && both.height == alone.height && Array(both.columns.prefix(4)) == alone.columns && both.scrolls)
        }
    }
    @Test func 占满与占不满的交界_差一栏() {
        // 特大四栏、650 高，每组 38+12×30=398 占一栏。首屏三栏时还空一栏，后面的算进高度；四栏时不算。
        let area = CGSize(width: 1216, height: 650), rest = [Self.group("fixed", 18)]
        let three = SheetLayout.plan(front: Self.groups([12, 12, 12]), rest: rest, in: area)
        #expect(three.height > 398 && !three.scrolls && Self.shape(three) == [["g0:12"], ["g1:12"], ["g2:12"], ["fixed:18"]])
        #expect(!Self.fits(Self.groups([12, 12, 12]), rest, width: area.width, height: three.height - 10))
        let four = SheetLayout.plan(front: Self.groups([12, 12, 12, 12]), rest: rest, in: area)
        #expect(four.tier == three.tier && four.height == 398 && four.scrolls)
    }
    @Test func 矮一点反而少一栏时_也算放得下() {
        // 特大四栏。700 高时后面四组各占一栏（638、98、638、98），连首屏要五栏；矮到前后两组得拆开，四栏就够。
        let front = Self.groups([3]), rest = [Self.group("a", 20), Self.group("b", 2), Self.group("c", 20), Self.group("d", 2)]
        let layout = SheetLayout.plan(front: front, rest: rest, in: CGSize(width: 1216, height: 700))
        #expect(layout.tier == .huge && layout.height < 700 && !layout.scrolls && Self.rows(layout) == 47)
    }
    @Test func 用不满就按实际栏数变窄() {
        let layout = SheetLayout.plan(front: Self.groups([10]), rest: [Self.group("fixed", 3)], in: CGSize(width: 1968, height: 900))
        #expect(layout.visibleColumns == 2 && layout.columns.count == 2 && !layout.scrolls)
    }

    // MARK: 左边预留

    @Test func 左边预留两栏_内容少排两栏_宽度连预留的算() {
        let area = CGSize(width: 1360, height: 750), front = [Self.group("own", 7)], rest = [Self.group("fixed", 40), Self.group("system", 40)]
        let layout = SheetLayout.plan(front: front, rest: rest, in: area, reserved: 2)
        #expect(layout.reserved == 2 && layout.tier == .huge && layout.visibleColumns == 2 && layout.scrolls)   // 特大一屏四栏
        #expect(SheetLayout.plan(front: front, rest: rest, in: area).visibleColumns == 4)
    }
    @Test func 左边预留后还占不满_照剩下的栏数算高度() {
        // 特大一屏四栏，留两栏给说明，剩两栏：首屏一栏，后面的只有一栏可用。
        let front = [Self.group("own", 7)], area = CGSize(width: 1360, height: 750)
        let some = SheetLayout.plan(front: front, rest: [Self.group("fixed", 18)], in: area, reserved: 2)
        #expect(some.visibleColumns == 2 && !some.scrolls && some.height > SheetLayout.shortest && some.height < area.height)
        #expect(!Self.fits(front, [Self.group("fixed", 18)], width: area.width, height: some.height - 10, reserved: 2))
        // 不留的话有三栏可用，压得更矮；放不下就用满。
        #expect(SheetLayout.plan(front: front, rest: [Self.group("fixed", 18)], in: area).height < some.height)
        #expect(SheetLayout.plan(front: front, rest: [Self.group("fixed", 60)], in: area, reserved: 2).height == area.height)
        // 首屏把剩下的两栏占满：只由首屏定。
        let full = Self.groups([15, 15])
        #expect(SheetLayout.plan(front: full, rest: [Self.group("fixed", 60)], in: area, reserved: 2).height == 488)
    }
    @Test func 预留之后一栏都不剩_仍有一栏() {
        #expect(SheetLayout.plan(front: Self.groups([3]), rest: [], in: CGSize(width: 500, height: 650), reserved: 2).visibleColumns == 1)
        #expect(SheetLayout.plan(front: [], rest: Self.groups([3]), in: CGSize(width: 1360, height: 650), reserved: 2).reserved == 2)
    }

    // MARK: 边界

    @Test func 空输入() {
        let layout = SheetLayout.plan(front: [], rest: [], in: CGSize(width: 1200, height: 650))
        #expect(layout.columns.isEmpty && layout.visibleColumns == 0 && !layout.scrolls && layout.height == SheetLayout.shortest)
    }
    @Test func 只有固定按键与系统时由它们定大小() {
        let area = CGSize(width: 1200, height: 650)
        #expect(SheetLayout.plan(front: [], rest: Self.groups([9]), in: area) == SheetLayout.plan(front: Self.groups([9]), rest: [], in: area))
    }
    @Test func 可用区比一栏还窄_按一栏排() {
        let layout = SheetLayout.plan(front: Self.groups([3, 3]), rest: [], in: CGSize(width: 100, height: 650))
        #expect(layout.visibleColumns == 1 && !layout.columns.isEmpty)
    }
    @Test func 可用区矮得放不下一行也有结果() {
        let layout = SheetLayout.plan(front: Self.groups([3]), rest: [], in: CGSize(width: 204, height: 10))
        #expect(Self.shape(layout) == [["g0:1"], ["g0:1"], ["g0:1"]])
    }
    @Test func 同样的输入得到同样的结果() {
        let front = Self.groups(Self.usual), rest = [Self.group("system", 30)], area = CGSize(width: 1360, height: 750)
        #expect(SheetLayout.plan(front: front, rest: rest, in: area) == SheetLayout.plan(front: front, rest: rest, in: area))
    }
}
