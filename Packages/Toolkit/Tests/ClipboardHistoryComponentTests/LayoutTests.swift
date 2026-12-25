import AppKit
@testable import ClipboardHistory
import Contracts
import Foundation
import Look
import SwiftUI
import Testing
import ToolkitTestSupport

/// 只排版、不上屏。尺寸照画板 ClipHistory、ClipSettings。
@MainActor @Suite struct 版式 {
    private func open(_ contents: [PasteboardSnapshot]) async throws -> (Rig, HistoryPanelModel, Offscreen) {
        let rig = try Rig(), _ = try await rig.start()
        for content in contents { rig.feed.copy(content); await rig.tick() }
        Task { try? await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel?.model.isLoaded == true })
        let model = rig.panel!.model
        await rig.settle()
        let screen = Offscreen.host(HistoryPanelView(model: model, field: HistoryPanel.makeField()), width: HistoryLayout.width)
        screen.layOut()
        return (rig, model, screen)
    }
    private func has(_ screen: Offscreen, _ label: String) async -> Bool { await eventually { screen.elements.contains { $0.label?.contains(label) == true || ($0.value as? String)?.contains(label) == true } } }
    private func isTall(_ screen: Offscreen, _ height: CGFloat) async -> Bool { await eventually { screen.layOut(); return screen.size == CGSize(width: 720, height: height) } }

    @Test func 面板宽七百二_高四百四十四_条带另加() async throws {
        let (rig, model, screen) = try await open([PasteboardSnapshot(text: "周四前把二期报价发给采购"), PasteboardSnapshot(files: [URL(filePath: "/a/没了.txt")])])
        #expect(await isTall(screen, 444))
        try rig.bench.instance(HistoryComponent.self)?.setPaused(true, from: .menu)
        #expect(await isTall(screen, 444 + 48))
        #expect(await has(screen, "已暂停记录"))
        _ = rig.missingFiles.paths.withLock { $0.insert("/a/没了.txt") }
        model.runSelected()
        #expect(await isTall(screen, HistoryLayout.tallest))
        #expect(await has(screen, "没有复制：有 1 个文件找不到"))
        rig.panel?.close(); await rig.settle()
    }
    @Test func 每个控件都有名字() async throws {
        let (rig, model, screen) = try await open([PasteboardSnapshot(text: "周四前把二期报价发给采购"), Rig.image()])
        for name in ["全部", "文本", "网址", "图片", "文件", "只看收藏", "周四前把二期报价发给采购", "更多动作", "搜索剪贴板历史"] { #expect(await has(screen, name), "\(name)") }
        model.type("没有的")
        for name in ["没有匹配的记录", "清除筛选", "清除搜索"] { #expect(await has(screen, name), "\(name)") }
        rig.panel?.close(); await rig.settle()
    }
    @Test func 很长的内容不撑破面板() async throws {
        let long = String(repeating: "很长的一行没有空格https://a.example/", count: 400)
        let (rig, _, screen) = try await open([PasteboardSnapshot(text: long + "\n" + long), PasteboardSnapshot(files: (0..<60).map { URL(filePath: "/a/\(long.prefix(80))/\($0)\(long.prefix(80)).txt") })])
        #expect(await isTall(screen, 444))
        rig.panel?.close(); await rig.settle()
    }
    /// 真的列表：滚到接近末尾接着取，来了新记录选中的一行在原处。
    @Test func 滚到末尾接着取_来新记录时位置不变() async throws {
        let rig = try Rig { $0.policy = Policy(keep: nil, count: nil, megabytes: nil) }, history = try await rig.start()
        await rig.settle()
        try rig.fill(1000)
        Task { try? await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel?.model.isLoaded == true })
        let model = rig.panel!.model, screen = Offscreen.host(HistoryPanelView(model: model, field: HistoryPanel.makeField()), width: HistoryLayout.width)
        func lists(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(lists) }
        #expect(await eventually { screen.layOut(); return lists(screen.view).first?.documentView?.frame.height == 200 * 41 - 1 })
        let list = try #require(lists(screen.view).first)
        /// 选中的那一行离列表顶边多远。
        func place() -> CGFloat { screen.layOut(); return CGFloat(model.rows.firstIndex { $0.id == model.selection } ?? -1) * 41 - list.contentView.bounds.minY }
        func isAt(_ y: CGFloat) async -> Bool { await eventually { screen.layOut(); return list.contentView.bounds.minY == y } }
        // 最上面时往下走三行，再来一条。
        model.move(3); await rig.settle()
        #expect(await isAt(-8))
        var before = place()
        rig.clock.advance(1); await rig.copy("新来的")
        #expect(await isAt(33)); #expect(place() == before)
        // 走出去：刚好整行露出来。
        model.move(20); #expect(await isAt(24 * 41 - 256))
        model.move(-20); #expect(await isAt(4 * 41 - 8))
        // 用滚轮滚到末尾。刚叫它滚过，等 SwiftUI 忙完这一次。
        for _ in 0..<5 { screen.layOut(); try await Task.sleep(for: .milliseconds(20)) }
        list.contentView.scroll(to: CGPoint(x: 0, y: list.documentView!.frame.height - 296))
        #expect(await eventually { screen.layOut(); return model.rows.count == 401 })
        #expect(await isAt(201 * 41 - 1 - 296))      // 接上一页时不动
        model.select(model.rows[199].id); await rig.settle()
        before = place()
        rig.clock.advance(1); await rig.copy("又来的")
        #expect(await eventually { place() == before }); #expect(model.rows.count == 402)
        #expect(model.run(HistoryComponent.Keys.delete)); await rig.settle()
        #expect(await eventually { place() == before })
        // 换词回到最上面。
        model.type("第"); await rig.settle()
        #expect(await isAt(-8)); #expect(model.rows.count == 200)
        // 没有结果再清掉，列表重新出现时也在最上面。
        model.move(100); await rig.settle(); model.type("没有的"); await rig.settle()
        #expect(await has(screen, "没有匹配的记录"))
        model.clearFilters(); await rig.settle()
        #expect(await eventually { screen.layOut(); return lists(screen.view).first { $0.frame.width > 400 }?.contentView.bounds.minY == -8 })
        rig.panel?.close(); await rig.settle(); _ = history
    }
    @Test func 设置区_开着与关着() async throws {
        let rig = try Rig { $0.excluded = [ExcludedApp(bundleID: "com.example.vault", name: "密码")] }; _ = try await rig.start()
        await rig.copy("一")
        let context = rig.bench.settingsContext(for: Rig.id)
        let on = Offscreen.host(HistorySettingsSection(context).frame(width: 588)), status = Offscreen.host(HistoryStatusRow(context).frame(width: 588))
        await rig.settle()
        for name in ["保存时间", "最多条数", "最大容量", "历史", "1 条，1 KB", "清除…", "移除密码"] { #expect(await has(on, name), "\(name)") }
        #expect(status.size.height == 44)
        #expect(await has(status, "正在记录"))
        try await rig.bench.runtime.disable([Rig.id])
        #expect(await has(on, "1 条，1 KB，到期删除"))
        #expect(await eventually { !on.elements.contains { $0.label == "保存时间" } && !status.elements.contains { $0.label == "正在记录" } })
        context.close()
    }
}
