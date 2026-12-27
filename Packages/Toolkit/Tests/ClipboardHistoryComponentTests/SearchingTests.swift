import AppKit
@testable import ClipboardHistory
import Contracts
import Foundation
import Synchronization
import Testing
import ToolkitTestSupport

/// 换了词或筛选、第一页还没回来的那一会儿。查询停在半路会占住一条线程，所以一个接一个跑。
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct 查找途中 {
    private typealias Keys = HistoryComponent.Keys
    private let midway = Midway()
    private static let edit = ActionDescriptor(id: "capture.editor.open", title: "编辑", symbol: "pencil")
    /// 从新到旧：图、别的、找它 新、找它 旧。转圈由测试放行，不给就一直不出现。
    private func open(patience: Gate = Gate()) async throws -> (Rig, HistoryComponent, HistoryPanelModel) {
        let rig = try Rig(), history = try await rig.start(midway.faults)
        for text in ["找它 旧", "找它 新", "别的"] { await rig.copy(text); rig.clock.advance(1) }
        rig.feed.copy(Rig.image()); await rig.tick()
        rig.handoff.offered = [Self.edit]
        Task { try? await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel?.model.isLoaded == true })
        await rig.settle()
        let model = try #require(rig.panel?.model)
        model.patience = { await patience.wait() }
        #expect(model.rows.map(\.title) == ["40 × 20", "别的", "找它 新", "找它 旧"])
        return (rig, history, model)
    }
    /// 换词，停在查找途中。只有几条记录，刚开始就得拦。
    private func search(_ model: HistoryPanelModel, _ text: String = "找它") async {
        let arrived = midway.count
        midway.arm(1); model.type(text)
        #expect(await eventually { midway.count == arrived + 1 })
    }
    private func written(_ rig: Rig) -> [String] {
        rig.feed.board.withLock { $0.written }.compactMap { $0.first?.data["public.utf8-plain-text"] }.map { String(decoding: $0, as: UTF8.self) }
    }
    private func close(_ rig: Rig) async { rig.panel?.close(); await rig.settle() }

    // MARK: 动作不落在旧的行上

    @Test(arguments: ["删除", "收藏", "编辑", "复制为纯文本", "更多动作", "双击", "菜单里点的", "失败条的删除"], [false, true])
    func 查到一半时_动作都不算_一条不变(act: String, isWaiting: Bool) async throws {
        let patience = Gate(), (rig, history, model) = try await open(patience: patience)
        if act == "复制为纯文本" || act == "双击" { model.move(1); await rig.settle() }
        if act == "失败条的删除" {
            rig.feed.board.withLock { $0.refusesWriting = true }
            model.runSelected(); await rig.settle()
            #expect(model.failure != nil)
            rig.feed.board.withLock { $0.refusesWriting = false }
        }
        if act == "菜单里点的" { model.toggleActions() }
        let before = try await history.rows([], nil, onlyFavorites: false), old = try #require(model.selection), delete = try #require(model.actions.last)
        await search(model)
        #expect(model.selection == old && model.actionIndex == nil)      // 旧的行还看得见
        if isWaiting { patience.open(); #expect(await eventually { model.isWaiting }) }
        switch act {
        case "删除": #expect(model.run(Keys.delete))
        case "收藏": #expect(model.run(Keys.favorite))
        case "编辑": #expect(model.run(Keys.edit))
        case "复制为纯文本": #expect(model.run(Keys.copyPlain))
        case "更多动作": #expect(model.run(Keys.more)); model.toggleActions()
        case "双击": model.run(row: old)
        case "菜单里点的": model.run(delete)
        default: model.deleteFailed()
        }
        #expect(model.actionIndex == nil)
        midway.open(); await rig.settle()
        #expect(try await history.rows([], nil, onlyFavorites: false) == before)
        #expect(written(rig).isEmpty && rig.handoff.performed.isEmpty && rig.panel?.model === model)
        #expect(model.rows.map(\.title) == ["找它 新", "找它 旧"] && model.selected?.title == "找它 新")
        // 回来了就照常。
        #expect(model.run(Keys.delete)); await rig.settle()
        #expect(try await rig.titles(history) == ["40 × 20", "别的", "找它 旧"])
        await close(rig)
    }
    /// 筛选与只看收藏也是换了要看的。
    @Test(arguments: ["类型", "只看收藏", "清除筛选"]) func 换筛选也一样(how: String) async throws {
        let (rig, history, model) = try await open()
        try await history.setFavorite(2, true); await rig.settle()
        if how == "清除筛选" { model.choose(.image); await rig.settle() }
        midway.arm(1)
        switch how { case "类型": model.choose(.text); case "只看收藏": model.toggleFavorites(); default: model.clearFilters() }
        #expect(await eventually { midway.count == 1 })
        #expect(model.run(Keys.delete))
        model.runSelected()
        midway.open()
        #expect(await eventually { rig.feed.board.withLock { $0.written.count } == 1 })
        await rig.settle()
        if how != "清除筛选" { #expect(written(rig) == [how == "类型" ? "别的" : "找它 新"]) }
        #expect(try await history.summary().count == 4)
        await close(rig)
    }
    /// 库变了引起的重取不是换词：动作照常，也没有转圈。
    @Test func 重取途中动作照常_不出转圈() async throws {
        let patience = Gate(), (rig, history, model) = try await open(patience: patience)
        midway.arm(1); history.changes.send()
        #expect(await eventually { midway.count == 1 })
        #expect(model.run(Keys.delete))
        midway.open(); await rig.settle()
        #expect(try await rig.titles(history) == ["别的", "找它 新", "找它 旧"])
        #expect(patience.arrivals == 0 && !model.isWaiting)
        await close(rig)
    }

    /// 清理时库一直在变：每次都从头再查的话，动作一直不算，转圈也一直转。
    @Test func 查找时库一直在变_第一页照样收得下() async throws {
        let isChanging = Flag(false), live = Mutex<HistoryComponent?>(nil), rig = try Rig()
        let history = try await rig.start(StoreFaults(whileRunning: {
            guard isChanging.isOn, let history = live.withLock({ $0 }) else { return }
            let sent = DispatchSemaphore(value: 0)
            Task { @MainActor in history.changes.send(); sent.signal() }
            sent.wait()
        }))
        live.withLock { $0 = history }
        for text in ["找它", "别的"] { await rig.copy(text); rig.clock.advance(1) }
        let model = HistoryPanelModel(history); model.open(); await rig.settle()
        isChanging.isOn = true
        model.type("找它"); model.runSelected()
        #expect(await eventually { model.rows.map(\.title) == ["找它"] && self.written(rig) == ["找它"] })
        isChanging.isOn = false
        await rig.settle()
        model.close(); live.withLock { $0 = nil }
    }

    // MARK: 回车

    @Test(arguments: [false, true]) func 查到一半时按回车_复制的是新结果的第一行(isWaiting: Bool) async throws {
        let patience = Gate(), (rig, history, model) = try await open(patience: patience)
        await search(model)
        if isWaiting { patience.open(); #expect(await eventually { model.isWaiting }) }
        model.runSelected(); model.runSelected()
        for _ in 0..<10 { await Task.yield() }
        #expect(written(rig).isEmpty)
        midway.open()
        #expect(await eventually { rig.bench.router.sessions.isEmpty })      // 复制成了就收起
        await rig.settle()
        #expect(written(rig) == ["找它 新"])
        _ = history
    }
    @Test(arguments: ["换词", "换筛选", "只看收藏", "Esc", "关面板", "没有结果"]) func 按了回车又改主意_或没有结果_不复制(how: String) async throws {
        let (rig, history, model) = try await open()
        await search(model, how == "没有结果" ? "没有的" : "找它")
        model.runSelected()
        switch how {
        case "换词": model.type("找它 旧")
        case "换筛选": model.choose(.text)
        case "只看收藏": model.toggleFavorites()
        case "Esc": #expect(!model.back())
        case "关面板": rig.panel?.close()
        default: break
        }
        midway.open(); await rig.settle()
        #expect(written(rig).isEmpty)
        if how == "没有结果" {
            #expect(model.empty == .noMatches)
            model.type("找它"); await rig.settle()      // 作罢了，不留到下一次
            #expect(model.rows.count == 2 && written(rig).isEmpty)
        }
        await close(rig)
        #expect(try await history.summary().count == 4)
    }
    /// 刚打开、什么都没换时按回车，照旧不算。
    @Test func 刚打开第一页没回来时按回车_不复制() async throws {
        let (rig, history, _) = try await open()
        await close(rig)
        let model = HistoryPanelModel(history)
        midway.arm(1); model.open()
        #expect(await eventually { midway.count == 1 })
        model.runSelected()
        midway.open(); await rig.settle()
        #expect(model.rows.count == 4 && written(rig).isEmpty)
        model.close(); await rig.settle()
    }

    // MARK: 转圈

    @Test func 过一会儿还没回来_收起旧的行与预览_放转圈_回来就换掉() async throws {
        let patience = Gate(), (rig, _, model) = try await open(patience: patience)
        await search(model)
        #expect(!model.isWaiting && model.rows.count == 4 && model.detail != nil)
        patience.open()
        #expect(await eventually { model.isWaiting })
        #expect(model.rows.isEmpty && model.selected == nil && model.detail == nil && model.image == nil && model.empty == nil && model.failure == nil)
        // 又换词：转圈一直在，旧的行不回来。
        model.type("找它 旧")
        #expect(model.isWaiting && model.rows.isEmpty)
        midway.open(); await rig.settle()
        #expect(!model.isWaiting && model.rows.map(\.title) == ["找它 旧"] && model.detail?.text == "找它 旧")
        await close(rig)
    }
    @Test func 及时回来的不闪() async throws {
        let patience = Gate(), (rig, _, model) = try await open(patience: patience)
        await search(model)
        midway.open(); await rig.settle()
        #expect(model.rows.count == 2 && patience.arrivals == 1)
        patience.open()
        for _ in 0..<20 { await Task.yield() }
        #expect(!model.isWaiting && model.rows.count == 2)
        await close(rig)
    }
    /// 每次换词从头算，前一次的到点不算在这一次头上。
    @Test func 前一个词等够了_不算在后一个词头上() async throws {
        let first = Gate(), second = Gate(), (rig, _, model) = try await open(patience: first)
        await search(model, "找")
        #expect(await eventually { first.arrivals == 1 })
        model.patience = { await second.wait() }
        model.type("找它")
        #expect(await eventually { second.arrivals == 1 })
        first.open()
        for _ in 0..<20 { await Task.yield() }
        #expect(!model.isWaiting && model.rows.count == 4)
        second.open()
        #expect(await eventually { model.isWaiting })
        rig.panel?.close()
        #expect(!model.isWaiting)
        midway.open(); await rig.settle()
    }
    /// 不换掉的那个计时：到 0.2 秒才出现。
    @Test func 等零点二秒() async throws {
        let (rig, _, model) = try await open()
        model.patience = HistoryPanelModel(try #require(try rig.bench.instance(HistoryComponent.self))).patience
        let start = ContinuousClock.now
        await search(model)
        #expect(await eventually { model.isWaiting })
        // 上限不看耗时，机器忙时说不准。
        #expect(ContinuousClock.now - start >= .milliseconds(200) && HistoryPanelModel.limit == .milliseconds(200))
        midway.open(); await rig.settle()
        #expect(model.rows.count == 2)
        await close(rig)
    }
    @Test func 转圈在列表的位置_有旁白名_面板不变高() async throws {
        let patience = Gate(), (rig, _, model) = try await open(patience: patience)
        let screen = Offscreen.host(HistoryPanelView(model: model, field: HistoryPanel.makeField()), width: HistoryLayout.width)
        func has(_ label: String) -> Bool { screen.elements.contains { $0.label?.contains(label) == true } }
        #expect(await eventually { has("别的") } && !has("正在查找"))
        await search(model)
        for _ in 0..<5 { screen.layOut(); await Task.yield() }
        #expect(!has("正在查找") && has("别的"))
        patience.open()
        #expect(await eventually { has("正在查找") && !has("别的") && !has("更多动作") })
        screen.layOut()
        let spinner = try #require(screen.labeled("正在查找")).frame
        #expect(screen.size == CGSize(width: 720, height: 444) && abs(spinner.midX - 360) < 1 && abs(spinner.midY - (HistoryLayout.head + HistoryLayout.filter + HistoryLayout.list / 2)) < 1, "\(spinner)")
        midway.open()
        #expect(await eventually { has("找它 新") && !has("正在查找") })
        await close(rig)
    }

    // MARK: 第一次搜索先读库文件

    @Test func 开面板后第一次搜索才读_换词接着用_再开面板重新读() async throws {
        let places = Mutex<[Int64]>([]), rig = try Rig(), history = try await rig.start(StoreFaults(trial: .zero, preread: { place in places.withLock { $0.append(place) } }))
        await rig.copy("找它")
        for round in 1...2 {
            let model = HistoryPanelModel(history); model.open(); await rig.settle()
            model.choose(.text); await rig.settle()
            #expect(places.withLock { $0.count } == round - 1)       // 没有搜索词就不读
            for text in ["找", "找它", "没有的"] { model.type(text); await rig.settle() }
            #expect(places.withLock { $0 } == Array(repeating: 0, count: round))
            model.close(); await rig.settle()
        }
    }
}
