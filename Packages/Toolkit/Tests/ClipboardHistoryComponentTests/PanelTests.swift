@testable import ClipboardHistory
import Contracts
import Foundation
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
        rig.panel?.close()
        await rig.settle()
    }
}
