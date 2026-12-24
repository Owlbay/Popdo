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
