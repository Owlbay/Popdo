import Testing
@testable import CaptureScroll

/// 只看行签名的规则：滚了多少、能不能接（SCR-02 至 SCR-04）。
@Suite struct 拼接规则 {
    private let page = Page(content: Page.numbered(), header: Page.lines(["构建 318", "共 200 行"], background: 0xFFE6_E6E6), footer: Page.lines(["状态栏"], background: 0xFFCC_CCCC))
    private func start(_ page: Page, at scroll: Int = 0, maxHeight: Int = ScrollLimits.maxHeight) throws -> Stitcher { Stitcher(first: try Page.print(page.rows(at: scroll)), maxHeight: maxHeight) }
    /// 判断并接上，返回接了几行；没接返回 nil。
    @discardableResult private func add(_ rows: Page.Rows, to stitcher: inout Stitcher) throws -> Int? {
        let print = try Page.print(rows)
        guard case .grew(let growth) = stitcher.judge(print) else { return nil }
        stitcher.commit(growth, print)
        return growth.rows.count
    }

    private func expect(_ rows: Page.Rows, addsTo stitcher: inout Stitcher, _ count: Int, at place: SourceLocation = #_sourceLocation) throws {
        let added = try add(rows, to: &stitcher)
        #expect(added == count, sourceLocation: place)
    }
    private func expect(_ rows: Page.Rows, by stitcher: inout Stitcher, _ verdict: Stitcher.Verdict, at place: SourceLocation = #_sourceLocation) throws {
        let found = stitcher.judge(try Page.print(rows))
        #expect(found == verdict, sourceLocation: place)
    }

    @Test func 往下滚只接新出现的行_第一次接上时认出顶栏和底栏() throws {
        var stitcher = try start(page)
        guard case .grew(let growth) = stitcher.judge(try Page.print(page.rows(at: 130))) else { Issue.record("没有接上"); return }
        #expect(growth.rows.count == 130 && growth.trim == growth.footer.count && growth.footer.count >= page.footer.count)
        #expect(growth.footer.upperBound == page.viewport && growth.rows.upperBound == growth.footer.lowerBound)
        try add(page.rows(at: 130), to: &stitcher)
        #expect(stitcher.height == page.viewport + 130 && stitcher.seams == [page.viewport - growth.footer.count])
        // 之后底栏里的字变了也照样接得上。
        var other = page
        other.footer = Page.lines(["已到 80%"], background: 0xFFCC_CCCC)
        try expect(other.rows(at: 300), addsTo: &stitcher, 170)
        #expect(stitcher.height == page.viewport + 300 && stitcher.seams.count == 2)
    }
    @Test(arguments: [1, 2, 7, 24, 48, 200, 400]) func 滚多少接多少(_ step: Int) throws {
        for page in [page, Page(content: Page.numbered())] {
            var stitcher = try start(page)
            try expect(page.rows(at: step), addsTo: &stitcher, step)
        }
    }
    @Test func 没有变化_光标闪烁_撤回后还停在原处_都不算新内容() throws {
        var stitcher = try start(page), rows = page.rows(at: 0)
        try expect(rows, by: &stitcher, .unchanged)
        for row in 200..<208 { rows[row][100] = 0xFF00_0000 }
        try expect(rows, by: &stitcher, .unchanged)

        try add(page.rows(at: 100), to: &stitcher)
        rows = page.rows(at: 100)
        try expect(rows, by: &stitcher, .unchanged)
        for row in 200..<208 { rows[row][100] = 0xFF00_0000 }
        try expect(rows, by: &stitcher, .unchanged)
        stitcher.undo()
        for rows in [rows, page.rows(at: 100)] { try expect(rows, by: &stitcher, .unchanged) }
        try expect(page.rows(at: 90), addsTo: &stitcher, 90)
        // 离开过再滚回撤回前的位置，照常接上；页尾只有一个位置，不能因此再也接不上。
        try add(page.rows(at: 200), to: &stitcher); stitcher.undo()
        try expect(page.rows(at: 200), by: &stitcher, .unchanged)
        try expect(page.rows(at: 90), by: &stitcher, .unchanged)
        try expect(page.rows(at: 200), addsTo: &stitcher, 110)
    }
    @Test func 往回滚不接_滚过了头也认得出_回到原处再往下滚就接着接() throws {
        var stitcher = try start(page)
        for scroll in stride(from: 300, through: 1500, by: 300) { try add(page.rows(at: scroll), to: &stitcher) }
        let height = stitcher.height
        for scroll in [1400, 1200, 700, 100, 0] { try expect(page.rows(at: scroll), by: &stitcher, .backward) }
        #expect(stitcher.height == height)
        try expect(page.rows(at: 1530), addsTo: &stitcher, 30)
    }
    @Test func 滚得太快不接_往回滚到有重叠再接() throws {
        var stitcher = try start(page)
        try expect(page.rows(at: 1500), by: &stitcher, .lost)
        try expect(page.rows(at: page.band - 40), by: &stitcher, .lost)   // 重叠不足 48 行
        try expect(page.rows(at: 350), addsTo: &stitcher, 350)
    }
    /// 三张一模一样的卡片，滚动一张的高度与没滚看不出分别；每行都一样的列表更没有依据。
    @Test func 内容重复时停下_不猜() throws {
        let card = Page.lines(["标题", "价格", "说明", "按钮", "评分", "库存", "地址", "备注"])
        let cards = Page(content: Page.lines(["第一屏的标题"]) + card + card + card + card + card + Page.numbered(40))
        var stitcher = try start(cards)
        try expect(cards.rows(at: 60), by: &stitcher, .repeated)
        let list = Page(content: Page.lines([String](repeating: "相同的一行", count: 100)))
        stitcher = try start(list)
        try expect(list.rows(at: 7), by: &stitcher, .repeated)
    }
    /// 几张相同的卡片夹在独特的内容中间，光标在闪。真正的位移若被排除在外，就会接上差一个周期的那个。
    @Test(arguments: [
        (6, 4, 600, 820, 374),    // 光标正在接缝上方
        (6, 5, 672, 872, nil),    // 没有光标；真正的重叠里独特的行太少
        (10, 4, 720, 1200, 60),   // 重叠很短；顶上又碰巧相同，像是顶栏
    ] as [(Int, Int, Int, Int, Int?)]) func 相同的卡片加上光标在闪_不接错(_ lines: Int, _ copies: Int, _ from: Int, _ to: Int, _ cursor: Int?) throws {
        let card = Page.lines((0..<lines).map { "卡片字段 \($0 * 31)" })
        let cards = Page(content: Page.numbered(30) + [Page.Rows](repeating: card, count: copies).joined() + Page.lines((1...60).map { "尾部 \($0) 段落 \($0 * 53 % 997)" }))
        var stitcher = try start(cards, at: from), rows = cards.rows(at: to)
        if let cursor { for row in cursor..<cursor + 2 { rows[row][100] = 0xFFAA_0000 } }
        try expect(rows, by: &stitcher, .repeated)
    }
    @Test func 顶栏花纹多_正文稀疏_照样接得上() throws {
        let sparse = Page.numbered(100) + Page.blank(1100) + Page.lines(["甲乙丙"], pitch: 12) + Page.blank(1400)
        let page = Page(content: sparse, header: Page.lines(["构建 318", "共 200 行"], background: 0xFFE6_E6E6), viewport: 1200)
        var stitcher = try start(page, at: 1200)
        for (scroll, count) in [(1300, 100), (2000, 700), (2380, 380), (2700, 320), (2800, 100)] { try expect(page.rows(at: scroll), addsTo: &stitcher, count) }
    }
    @Test func 接缝处在闪就不接_不说成往回滚了() throws {
        var stitcher = try start(page)
        try add(page.rows(at: 50), to: &stitcher); try add(page.rows(at: 100), to: &stitcher)
        var rows = page.rows(at: 160)
        let row = page.viewport - page.footer.count - 60 - 12
        rows[row][100] = 0xFFAA_0000
        try expect(rows, by: &stitcher, .lost)
        try expect(page.rows(at: 160), addsTo: &stitcher, 60)
    }
    @Test func 局部在动的画面不决定位移() throws {
        var stitcher = try start(page)
        let noise = Page.lines((0..<10).map { "动画 \($0 * 7919)" })
        var moving = page.rows(at: 0), scrolled = page.rows(at: 100)
        moving.replaceSubrange(200..<440, with: noise); scrolled.replaceSubrange(200..<440, with: noise)
        for rows in [moving, scrolled] { try expect(rows, by: &stitcher, .lost) }
        try expect(page.rows(at: 100), addsTo: &stitcher, 100)
    }
    /// 底栏里有一行在走的进度，只认得出它下面那几行；占比不到 2%，但接上就会把底栏留在图中间。
    @Test func 底栏认少了就不接() throws {
        var page = page
        page.viewport = 1200
        page.footer = Page.lines(["状"], pitch: 9, background: 0xFFCC_CCCC)
        var first = page.rows(at: 0), next = page.rows(at: 60)
        first[1196][60] = 0xFF00_0000; next[1196][90] = 0xFF00_0000
        var stitcher = Stitcher(first: try Page.print(first))
        try expect(next, by: &stitcher, .lost)
    }
    @Test func 逐段撤回到首帧_顶栏底栏重新认() throws {
        var stitcher = try start(page)
        try add(page.rows(at: 100), to: &stitcher); try add(page.rows(at: 250), to: &stitcher)
        stitcher.undo(); #expect(stitcher.height == page.viewport + 100 && stitcher.seams.count == 1 && stitcher.canUndo)
        stitcher.undo(); #expect(stitcher.height == page.viewport && stitcher.seams.isEmpty && !stitcher.canUndo)
        let more = stitcher.undo(); #expect(!more)
        try expect(page.rows(at: 180), addsTo: &stitcher, 180)
    }
    /// 撤几次、撤之前在哪里，都一样：画面不动就不接，离开过才接。
    @Test func 连撤两次_或往回滚一点再撤_停在原处都不接回来() throws {
        var blinking = page.rows(at: 250)
        blinking[200][100] = 0xFF00_0000
        var stitcher = try start(page)
        try add(page.rows(at: 100), to: &stitcher); try add(page.rows(at: 250), to: &stitcher)
        for _ in 0..<2 {
            stitcher.undo()
            for rows in [page.rows(at: 250), blinking] { try expect(rows, by: &stitcher, .unchanged) }
        }
        #expect(stitcher.height == page.viewport)
        try expect(page.rows(at: 240), addsTo: &stitcher, 240)

        stitcher = try start(page)
        try add(page.rows(at: 100), to: &stitcher); try add(page.rows(at: 300), to: &stitcher)
        try expect(page.rows(at: 250), by: &stitcher, .backward)
        stitcher.undo()
        for rows in [blinking, page.rows(at: 250)] { try expect(rows, by: &stitcher, .unchanged) }
        try expect(page.rows(at: 300), addsTo: &stitcher, 200)
    }
    @Test func 接上会超过总长就不接_已有的不动() throws {
        var stitcher = try start(page, maxHeight: 900)
        try expect(page.rows(at: 300), addsTo: &stitcher, 300)
        #expect(stitcher.height == 900)
        try expect(page.rows(at: 301), by: &stitcher, .limit)
        #expect(stitcher.height == 900)
    }
    @Test func 高度不同的帧对不上() throws {
        var stitcher = try start(page)
        try expect(Array(page.rows(at: 100).dropLast()), by: &stitcher, .lost)
    }
    @Test func 签名不看两侧的滚动条() throws {
        var rows = page.rows(at: 0)
        for row in 100..<200 { rows[row][Page.width - 6] = 0xFF80_8080; rows[row][4] = 0xFF80_8080 }
        #expect(try Page.print(rows) == Page.print(page.rows(at: 0)))
    }

    @Test func 超过单张上限按张数等分_不重不漏() {
        #expect(ScrollLimits.parts(of: 16384) == [0..<16384])
        #expect(ScrollLimits.parts(of: 16385).map(\.count) == [8192, 8193])
        let parts = ScrollLimits.parts(of: 40000)
        #expect(parts.count == 3 && parts.first?.lowerBound == 0 && parts.last?.upperBound == 40000 && zip(parts, parts.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        #expect(ScrollLimits.parts(of: ScrollLimits.maxHeight).map(\.count) == [Int](repeating: 16384, count: 4))
    }
    @Test func 分块按行数与字节两种上限取小() {
        #expect(ScrollLimits.chunkRows(width: 1360) == 2048)
        #expect(ScrollLimits.chunkRows(width: 6016) == ScrollLimits.maxChunkBytes / (6016 * 4))
        for width in [1360, 3072, 6016] { #expect(ScrollLimits.chunkRows(width: width) * width * 4 * 2 <= 48 << 20) }
    }
}
