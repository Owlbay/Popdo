@testable import ClipboardHistory
import Contracts
import Foundation
import Synchronization
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 面板 {
    /// 依次复制这几样，再打开面板。
    private func open(_ rig: Rig, _ history: HistoryComponent) async throws -> HistoryPanelModel {
        Task { try? await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel != nil })
        let model = try #require(rig.panel?.model)
        #expect(await eventually { model.isLoaded })
        await rig.settle()
        return model
    }
    private func filled() async throws -> (Rig, HistoryComponent, HistoryPanelModel) {
        let rig = try Rig(), history = try await rig.start()
        for (offset, content) in [PasteboardSnapshot(text: "二期报价\n第二行"), PasteboardSnapshot(text: "https://a.example/报价"), Rig.image(), PasteboardSnapshot(files: [URL(filePath: "/二期/验收/清单.pdf"), URL(filePath: "/二期/验收/计划.txt")])].enumerated() {
            rig.clock.advance(Double(offset)); rig.feed.copy(content); await rig.tick()
        }
        return (rig, history, try await open(rig, history))
    }
    private func titles(_ model: HistoryPanelModel) -> [String] { model.rows.map(\.title) }

    @Test func 搜索与筛选() async throws {
        let (rig, _, model) = try await filled()
        #expect(titles(model) == ["清单.pdf 等 2 个", "40 × 20", "https://a.example/报价", "二期报价"] && model.selected?.title == "清单.pdf 等 2 个")
        model.type("报价"); await rig.settle()
        #expect(titles(model) == ["https://a.example/报价", "二期报价"] && model.selection == model.rows.first?.id)
        model.choose(.text); await rig.settle()
        #expect(titles(model) == ["二期报价"])
        model.choose(.image); await rig.settle()
        #expect(model.rows.isEmpty && model.empty == .noMatches && model.selection == nil && model.actions.isEmpty)
        model.clearFilters(); await rig.settle()
        #expect(model.rows.count == 4 && model.query == "" && model.empty == nil)
        model.toggleFavorites(); await rig.settle()
        #expect(model.empty == .noMatches)
        rig.panel?.close()
    }
    @Test func 没有记录与换词时只收最新的() async throws {
        let rig = try Rig(), history = try await rig.start(), model = try await open(rig, history)
        #expect(model.empty == .noRecords)
        await rig.copy("甲"); await rig.copy("乙")
        #expect(titles(model).count == 2)
        for text in ["甲", "乙", "没有的", "乙"] { model.type(text) }
        await rig.settle()
        #expect(titles(model) == ["乙"])
        rig.panel?.close()
    }
    @Test func 新项到来保住选中() async throws {
        let (rig, _, model) = try await filled()
        model.move(2)
        let chosen = model.selection
        rig.clock.advance(5); await rig.copy("新来的")
        #expect(model.rows.first?.title == "新来的" && model.selection == chosen)
        rig.panel?.close()
    }
    @Test func 删除后选中下移_末行上移() async throws {
        let (rig, _, model) = try await filled()
        model.move(1)
        #expect(model.run(HistoryComponent.Keys.delete)); await rig.settle()
        #expect(titles(model) == ["清单.pdf 等 2 个", "https://a.example/报价", "二期报价"] && model.selected?.title == "https://a.example/报价")
        model.move(9); _ = model.run(HistoryComponent.Keys.delete); await rig.settle()
        #expect(model.selected?.title == "https://a.example/报价" && rig.panel?.model === model && rig.panels.count == 1)
        rig.panel?.close()
    }
    @Test func 收藏后移到下一行_只看收藏时取消就离开() async throws {
        let (rig, _, model) = try await filled()
        _ = model.run(HistoryComponent.Keys.favorite); await rig.settle()
        #expect(model.rows[0].isFavorite && model.selection == model.rows[1].id)
        _ = model.run(HistoryComponent.Keys.favorite); await rig.settle()
        model.toggleFavorites(); await rig.settle()
        #expect(titles(model) == ["清单.pdf 等 2 个", "40 × 20"] && model.actions.first { $0.id == "favorite" }?.title == "取消收藏")
        _ = model.run(HistoryComponent.Keys.favorite); await rig.settle()
        #expect(titles(model) == ["40 × 20"] && model.selected?.title == "40 × 20")
        rig.panel?.close()
    }
    @Test func 各类记录有各自的动作() async throws {
        let (rig, _, model) = try await filled()
        rig.handoff.offered = [ActionDescriptor(id: "capture.editor.open", title: "编辑", symbol: "pencil"), ActionDescriptor(id: "capture.pin.pin", title: "钉住", symbol: "pin")]
        #expect(model.actions.map(\.title) == ["复制", "收藏", "删除"])
        #expect(!model.run(HistoryComponent.Keys.copyPlain) && !model.run(HistoryComponent.Keys.edit))
        model.move(1); model.toggleActions()
        #expect(model.actions.map(\.title) == ["复制", "编辑", "钉住", "收藏", "删除"] && model.actions.map { $0.key != nil } == [true, true, false, true, true])
        #expect(model.actionIndex == 0)
        model.move(-1); #expect(model.actionIndex == 4)
        model.move(2); #expect(model.actionIndex == 1)
        #expect(model.back() && model.actionIndex == nil && !model.back())
        model.move(2)
        #expect(model.actions.map(\.title) == ["复制", "复制为纯文本", "收藏", "删除"])
        rig.panel?.close()
    }
    @Test func 图片交给编辑_先收起面板_交的是独立副本() async throws {
        let (rig, history, model) = try await filled()
        rig.handoff.offered = [ActionDescriptor(id: "capture.editor.open", title: "编辑", symbol: "pencil", failureTitle: "没有打开编辑")]
        model.move(1)
        #expect(model.run(HistoryComponent.Keys.edit)); await rig.settle()
        #expect(rig.handoff.performed.map { [$0.action.rawValue, $0.entry.rawValue] } == [["capture.editor.open", "resultPanel"]] && rig.handoff.performed[0].width == 200)   // 替身固定给 200 宽的图
        #expect(await eventually { rig.bench.router.sessions.isEmpty })
        #expect(rig.labels == ["记录剪贴板"])   // 图像引用已经放掉
        // 对方没做成：面板已经收了，用提示说明。
        rig.handoff.error = .failed(.image, "图像太大")
        let action = rig.handoff.offered[0]
        #expect(await history.hand(3, to: action) == nil)
        #expect(rig.fakes.notices.shown.map { [$0.title, $0.detail] } == [["没有打开编辑", "图像太大"]])
        rig.handoff.error = .cancelled
        #expect(await history.hand(3, to: action) == nil && rig.fakes.notices.shown.count == 1)
    }
    @Test func 复制成了就收起_不成就说原因() async throws {
        let (rig, _, model) = try await filled()
        _ = rig.missingFiles.paths.withLock { $0.insert("/二期/验收/计划.txt") }
        model.runSelected(); await rig.settle()
        #expect(model.failure == .init(row: 4, text: "没有复制：有 1 个文件找不到", offersDelete: true))
        #expect(await eventually { rig.bench.router.sessions.count == 1 })
        model.move(1)
        #expect(model.failure == nil)
        model.move(-1); model.runSelected(); await rig.settle()
        model.deleteFailed(); await rig.settle()
        #expect(model.failure == nil && model.rows.count == 3)
        model.runSelected()
        #expect(await eventually { rig.bench.router.sessions.isEmpty })
        #expect(rig.feed.board.withLock { $0.written.count } == 1 && model.rows.isEmpty && model.detail == nil && model.thumbnails.isEmpty)
        await rig.settle()
    }
    @Test func 预览() async throws {
        let (rig, _, model) = try await filled()
        _ = rig.missingFiles.paths.withLock { $0.insert("/二期/验收/计划.txt") }
        model.select(model.rows[0].id); await rig.settle()
        #expect(model.detail?.files.count == 2 && model.missing == [URL(filePath: "/二期/验收/计划.txt")] && model.broken == [4])
        model.select(3); await rig.settle()
        #expect(model.detail?.width == 40 && model.image?.width == 40 && model.missing.isEmpty)
        model.select(1); await rig.settle()
        #expect(model.detail?.text == "二期报价\n第二行" && model.detail?.characters == 7 && model.image == nil)
        rig.panel?.close()
    }
    @Test func 缩略图最多留五十张_关了全放掉() async throws {
        let rig = try Rig(), history = try await rig.start()
        for index in 0..<55 { rig.feed.copy(Rig.image(40, 20 + index)); await rig.tick() }
        let model = try await open(rig, history)
        for row in model.rows { model.needThumbnail(of: row.id) }
        await rig.settle()
        #expect(model.thumbnails.count == 50 && model.thumbnails.values.allSatisfy { $0.width <= 88 })
        rig.panel?.close()
        #expect(model.thumbnails.isEmpty && model.rows.isEmpty)
        await rig.settle()
    }
    @Test func 警告条与空状态跟着记录状态() async throws {
        let (rig, history, model) = try await filled()
        #expect(model.warning == nil)
        try history.setPaused(true, from: .menu)
        #expect(model.warning == .paused)
        model.resume()
        #expect(model.warning == nil && history.state == .recording)
        rig.feed.board.withLock { $0.access = .denied }; history.refresh()
        #expect(model.warning == .noAccess)
        rig.feed.board.withLock { $0.access = .allowed }; history.refresh()
        rig.disk.free = 0
        await rig.copy("存不下")
        #expect(model.warning == .diskLow)
        rig.disk.free = nil
        await rig.copy("存得下")
        #expect(model.warning == nil)
        rig.panel?.close()
        await rig.settle()
    }
}

extension Rig {
    /// 库里直接放这么多条文字，「第1条」最新。`later` 是整批往后挪多少秒。先开好库再叫。
    func fill(_ count: Int, later: Double = 0, named name: String = "第") throws {
        try Database(folder.appending(path: "history.sqlite")).execute("""
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < \(count))
            INSERT INTO entry(kind, hash, title, search, body, bytes, copied_at, created_at)
            SELECT 1, randomblob(32), '\(name)' || i || '条', '\(name)' || i || '条', '正文', 10, \(clock.now.timeIntervalSince1970 + later) - i, 0 FROM n
            """)
    }
}
/// 让查询停在取到一半的地方。
final class Midway: Sendable {
    private let stop = Stop(), looks = Mutex(-1), due = Mutex(2)
    var faults: StoreFaults {
        StoreFaults(whileRunning: { [self] in
            let isDue = looks.withLock { looks in
                if looks >= 0 { looks += 1 }
                guard looks == due.withLock({ $0 }) else { return false }
                looks = -1
                return true
            }
            if isDue { stop.wait() }
        })
    }
    /// 拦下一次查询。只有几条记录时查不到一半就完了，给 1，拦在刚开始。
    func arm(_ look: Int = 2) { due.withLock { $0 = look }; looks.withLock { $0 = 0 } }
    var count: Int { stop.count }
    func open() { stop.open() }
}

/// 一个接一个跑：停在半路的查询各占一条线程，一起跑会把线程占满，谁也走不下去。
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct 面板分页 {
    private static let unlimited = Policy(keep: nil, count: nil, megabytes: nil)
    private let midway = Midway()
    private func open(_ count: Int = 1000) async throws -> (Rig, HistoryComponent, HistoryPanelModel) {
        let rig = try Rig { $0.policy = Self.unlimited }, history = try await rig.start(midway.faults)
        await rig.settle()
        try rig.fill(count)
        Task { try? await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel?.model.isLoaded == true })
        await rig.settle()
        return (rig, history, try #require(rig.panel?.model))
    }
    /// 显示的就是库里最前面的那一段：不多、不漏、不重、次序对。
    private func isPrefix(_ model: HistoryPanelModel, _ history: HistoryComponent) async throws -> Bool {
        try await Array(history.rows(model.words, model.filter.kind, onlyFavorites: model.onlyFavorites).prefix(model.rows.count)) == model.rows
    }
    /// 选中的那一行离列表顶边多远。
    private func place(_ model: HistoryPanelModel) -> CGFloat? {
        model.rows.firstIndex { $0.id == model.selection }.map { CGFloat($0) * HistoryLayout.pitch - model.offset }
    }
    private func close(_ rig: Rig) async { rig.panel?.close(); await rig.settle() }

    // MARK: 接着取

    @Test func 先取两百行_走到末尾接着取_取完为止() async throws {
        let (rig, history, model) = try await open()
        #expect(model.rows.count == 200 && model.selected?.title == "第1条")
        model.move(100); await rig.settle()
        #expect(model.rows.count == 200)
        model.move(999); await rig.settle()
        #expect(model.rows.count == 400 && model.selected?.title == "第200条")      // 选中不动，只是后面有了
        for _ in 0..<10 { model.move(999); await rig.settle() }
        #expect(model.rows.count == 1000 && model.selected?.title == "第1000条")
        #expect(try await isPrefix(model, history))
        model.move(1); await rig.settle()
        #expect(model.selected?.title == "第1000条")
        await close(rig)
    }
    @Test func 滚到接近末尾就接着取_没到不取() async throws {
        let (rig, history, model) = try await open(450)
        model.scrolled(to: 150 * HistoryLayout.pitch); await rig.settle()
        #expect(model.rows.count == 200)
        model.scrolled(to: 160 * HistoryLayout.pitch); await rig.settle()
        #expect(model.rows.count == 400 && model.selected?.title == "第1条")
        model.scrolled(to: 392 * HistoryLayout.pitch); await rig.settle()
        #expect(model.rows.count == 450)
        #expect(try await isPrefix(model, history))
        await close(rig)
    }
    @Test func 按住下键一行行走完_不停不跳() async throws {
        let (rig, _, model) = try await open(650)
        var seen = [model.selection]
        while seen.count < 650 {
            model.move(1)
            #expect(await eventually { model.selection != seen.last })
            if model.selection == seen.last { break }
            seen.append(model.selection)
        }
        #expect(seen == model.rows.map(\.id))
        await close(rig)
    }
    @Test func 正好取满一页就到底_不会一直取() async throws {
        let (rig, _, model) = try await open(200)
        model.move(999); await rig.settle()
        #expect(model.rows.count == 200 && model.selected?.title == "第200条")
        model.move(1); await rig.settle()
        #expect(model.selected?.title == "第200条")
        await close(rig)
    }
    @Test func 取的时候按键照走_末行再往下等到就走() async throws {
        let (rig, _, model) = try await open()
        midway.arm(); model.move(170)
        #expect(await eventually { midway.count == 1 })
        model.move(-1); #expect(model.selected?.title == "第170条")
        model.toggleActions(); #expect(model.actionIndex == 0 && model.back())
        model.move(999); #expect(model.selected?.title == "第200条")
        model.move(1); #expect(model.selected?.title == "第200条" && model.isLoaded && model.empty == nil)
        midway.open(); await rig.settle()
        #expect(model.selected?.title == "第201条" && model.rows.count == 400)
        // 等的时候改了主意就不走了。
        midway.arm(); model.move(999); model.move(1)
        #expect(await eventually { midway.count == 2 })
        model.move(-1)
        midway.open(); await rig.settle()
        #expect(model.selected?.title == "第399条" && model.rows.count == 600)
        await close(rig)
    }
    /// 高亮还在末行，用户要去的是下一行。
    @Test func 等下一行时按删除_哪条都不删_走到了再按才删() async throws {
        let (rig, history, model) = try await open()
        midway.arm(); model.move(999)
        #expect(await eventually { midway.count == 1 })
        model.move(1)
        #expect(model.run(HistoryComponent.Keys.delete))
        midway.open(); await rig.settle()
        #expect(try await history.rows([], nil, onlyFavorites: false).count == 1000)
        #expect(model.selected?.title == "第201条" && model.rows[199].title == "第200条")
        #expect(model.run(HistoryComponent.Keys.delete)); await rig.settle()
        #expect(model.selected?.title == "第202条" && model.rows[199].title == "第200条" && !model.rows.contains { $0.title == "第201条" })
        #expect(try await isPrefix(model, history))
        await close(rig)
    }
    @Test func 等下一行时动作没做成_留在原来那一行说原因() async throws {
        let (rig, _, model) = try await open()
        rig.feed.board.withLock { $0.refusesWriting = true }
        midway.arm(); model.move(999)
        #expect(await eventually { midway.count == 1 })
        model.move(1); model.runSelected()
        midway.open(); await rig.settle()
        #expect(model.selected?.title == "第200条" && model.failure?.row == model.selection && model.rows.count == 400)
        await close(rig)
    }
    /// 那一页等不来了（被别的查询顶掉）就不再等，不然删除会一直按不动。
    @Test func 下一行等不来时_删除照常() async throws {
        let (rig, history, model) = try await open()
        midway.arm(); model.move(999)
        #expect(await eventually { midway.count == 1 })
        model.move(1)
        let other = Task { try await history.page([], nil, onlyFavorites: false, atMost: 1) }
        for _ in 0..<5 { await Task.yield() }
        midway.open()
        _ = try await other.value; await rig.settle()
        #expect(model.selected?.title == "第200条" && model.run(HistoryComponent.Keys.delete)); await rig.settle()
        #expect(try await !history.rows([], nil, onlyFavorites: false).contains { $0.title == "第200条" })
        await close(rig)
    }
    /// 选中的是取到的最后一行，列表却滚回了上面，也没有在取：接着取的那一页让给了重取，重取完离末尾还远。
    private func openScrolledBack() async throws -> (Rig, HistoryComponent, HistoryPanelModel) {
        let (rig, history, model) = try await open()
        midway.arm(); model.move(999)
        #expect(await eventually { midway.count == 1 })
        model.scrolled(to: 0)
        try rig.fill(1, later: 10, named: "新来的"); history.changes.send()
        midway.open(); await rig.settle()
        #expect(model.rows.count == 201 && model.selected?.title == "第200条" && model.offset == HistoryLayout.pitch)
        return (rig, history, model)
    }
    @Test(arguments: [false, true]) func 滚回上面后再按下键_照样取来下一行并露出来(isReloading: Bool) async throws {
        let (rig, history, model) = try await openScrolledBack()
        if isReloading {
            midway.arm(); try rig.fill(1, later: 20, named: "又来的"); history.changes.send()
            #expect(await eventually { midway.count == 2 })
        }
        model.move(1)
        if isReloading { midway.open() }
        await rig.settle()
        #expect(model.selected?.title == "第201条" && model.rows.count == (isReloading ? 402 : 401))
        #expect(try #require(place(model)) + HistoryLayout.row <= HistoryLayout.list)
        #expect(try await isPrefix(model, history))
        await close(rig)
    }
    /// 被别的查询顶掉的那一页不算出错，再滚就接着取。
    @Test func 没取回来的_再滚时重取() async throws {
        let (rig, history, model) = try await open()
        midway.arm(); model.scrolled(to: 7000)
        #expect(await eventually { midway.count == 1 })
        let other = Task { try await history.page([], nil, onlyFavorites: false, atMost: 1) }
        for _ in 0..<5 { await Task.yield() }
        midway.open()
        _ = try await other.value; await rig.settle()
        #expect(model.rows.count == 200 && model.selected?.title == "第1条")
        model.scrolled(to: 7000); await rig.settle()
        #expect(model.rows.count == 400)
        // 换词的第一页没取回来：自己再取一次，不然动作一直不算。
        midway.arm(); model.type("第1")
        #expect(await eventually { midway.count == 2 })
        let another = Task { try await history.page([], nil, onlyFavorites: false, atMost: 1) }
        for _ in 0..<5 { await Task.yield() }
        midway.open()
        _ = try? await another.value; await rig.settle()
        #expect(model.rows.count == 112 && model.selected?.title == "第1条")
        #expect(model.run(HistoryComponent.Keys.favorite)); await rig.settle()
        #expect(model.rows[0].isFavorite)
        await close(rig)
    }

    // MARK: 取到一半来了别的

    enum Event: CaseIterable { case word, filter, copied, changed, removed, favorited, closed }
    /// 在途的是接着取下一页，或来了新记录之后的重取。
    @Test(arguments: [false, true], Event.allCases) func 取到一半来了别的(isAgain: Bool, event: Event) async throws {
        let (rig, history, model) = try await open()
        model.move(180); await rig.settle()
        #expect(model.rows.count == 400)
        midway.arm()
        if isAgain { rig.clock.advance(1); rig.feed.copy("先来的"); rig.clock.tick() } else { model.move(190) }
        #expect(await eventually { midway.count == 1 })
        let chosen = model.selection, row = try #require(model.rows.firstIndex { $0.id == chosen }), next = model.rows[row + 1].id
        switch event {
        case .word: model.type("第1")
        case .filter: model.choose(.text)
        case .copied: rig.clock.advance(1); rig.feed.copy("途中来的"); rig.clock.tick()
        case .changed: try rig.fill(1, later: 10, named: "途中来的"); history.changes.send()      // 在途的那次当场作废
        case .removed: #expect(model.run(HistoryComponent.Keys.delete))
        case .favorited: #expect(model.run(HistoryComponent.Keys.favorite))
        case .closed: rig.panel?.close()
        }
        #expect(event == .closed ? model.rows.isEmpty : model.rows.count == 400)
        for _ in 0..<10 { await Task.yield() }
        midway.open(); await rig.settle()
        switch event {
        case .word:
            #expect(model.rows.count == 112 && model.rows.allSatisfy { $0.title.hasPrefix("第1") } && model.selection == model.rows.first?.id && model.offset == 0)
        case .filter: #expect(model.rows.count == 200 && model.selection == model.rows.first?.id && model.offset == 0)
        case .copied: #expect(model.rows.count > 400 && model.rows.first?.title == "途中来的" && model.selection == chosen)
        case .changed: #expect(model.rows.count > 400 && model.rows.first?.title == "途中来的1条" && model.selection == chosen)
        case .removed: #expect(model.rows.count >= 400 && !model.rows.contains { $0.id == chosen } && model.selection == next && model.failure == nil)
        case .favorited: #expect(model.rows.count >= 400 && model.rows.first { $0.id == chosen }?.isFavorite == true && model.selection == next)
        case .closed: #expect(model.rows.isEmpty && model.selection == nil && history.jobs.isEmpty)
        }
        if event != .closed { #expect(try await isPrefix(model, history)) }
        // 接着取的那一页让给了重取，重取完照样补上。
        if !isAgain, [.copied, .changed, .removed, .favorited].contains(event) { #expect(model.rows.count == 601) }
        await close(rig)
    }
    /// 换词的第一页没回来就来了新记录：先收下这一页，再照平时那样重取。
    @Test(arguments: [false, true]) func 换词取到一半来新记录_先回到第一页再重取(isClosing: Bool) async throws {
        let (rig, history, model) = try await open()
        model.move(180); await rig.settle()
        midway.arm(); model.type("第")
        #expect(await eventually { midway.count == 1 })
        try rig.fill(1, later: 10, named: "第一新"); history.changes.send()
        // 旧的行还在显示，走到末尾也不替旧词取下一页。
        model.move(999)
        if isClosing { rig.panel?.close() }
        midway.open(); await rig.settle()
        if isClosing { #expect(model.rows.isEmpty) } else {
            #expect(model.rows.count == 201 && model.rows.first?.title == "第一新1条" && model.rows.prefix(2).contains { $0.id == model.selection } && place(model) == 0)
            #expect(try await isPrefix(model, history))
        }
        await close(rig)
    }
    @Test func 连着换词_没轮到的不去查_迟到的不并进来() async throws {
        let (rig, _, model) = try await open()
        midway.arm(); model.move(999)
        #expect(await eventually { midway.count == 1 })
        for text in ["第1", "第12", "第123"] { model.type(text) }
        midway.open(); await rig.settle()
        #expect(model.rows.map(\.title) == ["第123条"])
        model.clearFilters(); await rig.settle()
        #expect(model.rows.count == 200 && model.selected?.title == "第1条")
        await close(rig)
    }

    // MARK: 重取

    @Test func 新记录到来_选中与位置都不变_已显示的都还在() async throws {
        let (rig, history, model) = try await open()
        for step in [2, 10, 300] {      // 列表在最上面、滚过一点、取过第二页
            model.move(step); await rig.settle()
            let chosen = model.selection, place = place(model), last = model.rows.last?.id
            rig.clock.advance(1); await rig.copy("新来的\(step)")
            #expect(model.rows.first?.title == "新来的\(step)" && model.selection == chosen && self.place(model) == place, "\(step)")
            #expect(model.rows.contains { $0.id == last })
        #expect(try await isPrefix(model, history))
        }
        await close(rig)
    }
    @Test func 一下来了几百条_末行的选中也不丢() async throws {
        let (rig, history, model) = try await open()
        model.scrolled(to: 0)
        model.select(model.rows[199].id)
        await rig.settle()
        #expect(model.rows.count == 400)
        model.move(999); let chosen = model.selection
        rig.clock.advance(1000)
        try rig.fill(650, named: "新")
        history.changes.send(); await rig.settle()
        #expect(model.selection == chosen && model.rows.first?.title == "新1条" && model.rows.count > 1000)
        #expect(try await isPrefix(model, history))
        await close(rig)
    }
    @Test func 重取途中滚到末尾_重取照样算数_之后再接着取() async throws {
        let (rig, history, model) = try await open()
        midway.arm(); try rig.fill(1, later: 10, named: "新来的"); history.changes.send()
        #expect(await eventually { midway.count == 1 })
        model.scrolled(to: 7000)
        for _ in 0..<10 { await Task.yield() }
        midway.open(); await rig.settle()
        #expect(model.rows.first?.title == "新来的1条" && model.rows.count == 401 && model.offset == 7000 + HistoryLayout.pitch)
        await close(rig)
    }
    @Test func 从没有到有_一次来多条也选第一行() async throws {
        let (rig, history, model) = try await open()
        model.move(150); await rig.settle()
        model.type("新"); await rig.settle()
        #expect(model.empty == .noMatches && model.selection == nil)
        try rig.fill(300, later: 1000, named: "新"); history.changes.send(); await rig.settle()
        #expect(model.rows.count == 200 && model.selected?.title == "新1条" && model.offset == 0)
        await close(rig)
    }
    @Test func 看着别处时来新记录_看着的不动() async throws {
        let (rig, _, model) = try await open()
        model.scrolled(to: 1000)
        rig.clock.advance(1); await rig.copy("新来的")
        #expect(model.offset == 1000 + HistoryLayout.pitch && model.selected?.title == "第1条")
        // 选中的又被复制了一次，跑到最上面：看着的照样不动。
        try await history(rig).use("又复制一次") { [id = try #require(model.selection), now = rig.clock.now + 1] store throws(StoreError) in try await store.touch(id, now: now) }
        try history(rig).changes.send(); await rig.settle()
        #expect(model.offset == 1000 + HistoryLayout.pitch && model.rows.first?.id == model.selection)
        await close(rig)
    }
    private func history(_ rig: Rig) throws -> HistoryComponent { try #require(try rig.bench.instance(HistoryComponent.self)) }
    @Test func 删掉取到的最后一行_补上没取的下一行_位置不变() async throws {
        let (rig, history, model) = try await open(1000)
        midway.arm(); model.move(999)
        #expect(await eventually { midway.count == 1 })
        let place = place(model)
        #expect(model.selected?.title == "第200条" && model.run(HistoryComponent.Keys.delete))
        midway.open(); await rig.settle()
        #expect(model.selected?.title == "第201条" && self.place(model) == place)
        #expect(try await isPrefix(model, history))
        await close(rig)
    }
    @Test func 删的同时来了新记录_选中的仍是下一行() async throws {
        let (rig, history, model) = try await open()
        model.move(5); await rig.settle()
        let chosen = try #require(model.selection), place = place(model)
        rig.clock.advance(1); rig.feed.copy("同时来的")
        try rig.fill(3, later: 100, named: "新")
        try await history.delete(chosen); await rig.settle()
        #expect(model.selected?.title == "第7条" && self.place(model) == place && model.rows.first?.title == "新1条")
        await close(rig)
    }
    @Test func 选中的和别的一起被清掉_选后面还在的头一条() async throws {
        let (rig, history, model) = try await open()
        model.move(50); await rig.settle()
        let ids = model.rows[20..<80].map(\.id)
        try await history.use("清掉一段") { store throws(StoreError) in try await store.delete(ids) }
        history.changes.send(); await rig.settle()
        #expect(model.selected?.title == "第81条")
        #expect(try await isPrefix(model, history))
        await close(rig)
    }
    @Test func 收藏取到的最后一行_移到没取的下一行() async throws {
        let (rig, _, model) = try await open()
        midway.arm(); model.move(999)
        #expect(await eventually { midway.count == 1 })
        #expect(model.run(HistoryComponent.Keys.favorite))
        midway.open(); await rig.settle()
        #expect(model.rows[199].isFavorite && model.selected?.title == "第201条")
        await close(rig)
    }
    @Test func 换筛选回到第一页_再换回来也是() async throws {
        let (rig, _, model) = try await open()
        model.move(180); await rig.settle(); model.move(150); await rig.settle()
        #expect(model.rows.count == 400 && model.offset > 0)
        model.choose(.text); await rig.settle()
        #expect(model.rows.count == 200 && model.selected?.title == "第1条" && model.offset == 0)
        await close(rig)
    }
}
