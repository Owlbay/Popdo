@testable import ClipboardHistory
import Contracts
import Foundation
import SwiftUI
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 剪贴板换主题 {
    @Test func 面板与动作菜单() async throws {
        let rig = try Rig(), _ = try await rig.start()
        for content in [PasteboardSnapshot(text: "周四前把二期报价发给采购"), PasteboardSnapshot(files: [URL(filePath: "/a/报价.txt")]), Rig.image()] { rig.feed.copy(content); await rig.tick() }
        try rig.bench.instance(HistoryComponent.self)?.setPaused(true, from: .menu)
        Task { try? await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel?.model.isLoaded == true })
        let model = rig.panel!.model
        func faults(_ name: String) async -> [String] {
            await themeFaults(name) { Offscreen.host(HistoryPanelView(model: model, field: HistoryPanel.makeField()), width: HistoryLayout.width).window }
        }
        await rig.settle()
        #expect(await faults("面板") == [])
        // 占位字用了系统色时，换过去的与直接建的一样不变，上面查不出来。
        let field = HistoryPanel.makeField(), shown = Offscreen.host(HistoryPanelView(model: model, field: field), width: HistoryLayout.width)
        #expect(field.window === shown.window && field.placeholderAttributedString?.string == "搜索")
        #expect(placeholderFaults(field) == [])
        model.toggleActions()
        #expect(await faults("动作菜单") == [])
        model.toggleActions()
        model.type("没有的")
        await rig.settle()
        #expect(await faults("没有匹配") == [])
        rig.panel?.close(); await rig.settle()
    }
    @Test func 设置区() async throws {
        let rig = try Rig { $0.excluded = [ExcludedApp(bundleID: "com.example.vault", name: "密码")] }; _ = try await rig.start()
        await rig.copy("一")
        let context = rig.bench.settingsContext(for: Rig.id)
        #expect(await themeFaults("设置区") { Offscreen.host(VStack { HistoryStatusRow(context); HistorySettingsSection(context) }, width: 588).window } == [])
        await rig.settle()
        context.close()
    }
    @Test(arguments: [true, false]) func 磁盘不够时的状态行与警告条(isFull: Bool) async throws {
        let rig = try Rig(), history = try await rig.start(StoreFaults(commit: { () throws(StoreError) in if isFull { throw .full } }))
        rig.disk.free = isFull ? nil : 0
        await rig.copy("存不下")
        let context = rig.bench.settingsContext(for: Rig.id), model = HistoryPanelModel(history); model.open()
        #expect(await eventually { model.isLoaded && model.warning == (isFull ? .diskFull : .diskLow) })
        await rig.settle()
        // 剩余不够那一行没有按钮，黄字各主题一样，配着下面的设置区一起比。
        #expect(await themeFaults("状态行") { Offscreen.host(VStack { HistoryStatusRow(context); HistorySettingsSection(context) }, width: 588).window } == [])
        #expect(await themeFaults("警告条") { Offscreen.host(HistoryPanelView(model: model, field: HistoryPanel.makeField()), width: HistoryLayout.width).window } == [])
        model.close(); await rig.settle()
        context.close()
    }
    /// 按类型展开、没有清理完那一行，与清理面板。
    @Test func 占用空间与清理面板() async throws {
        var policy = Policy(keep: nil, count: nil, megabytes: nil); policy[.image] = 30
        let faults = StoreFaults(commit: { () throws(StoreError) in throw .full })
        let rig = try await Rig.stocked([Stock(count: 3, favorites: 1), Stock(kind: .image, count: 2, each: 1 << 20)], policy); _ = try await rig.start(faults); await rig.settle()
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        model.appear()
        model.openCleanup()
        let first = try #require(model.cleaner)
        first.cleanup.kinds = [.text]
        #expect(await eventually { first.plan != nil })
        model.clean()
        #expect(await eventually { model.failure != nil && model.progress == nil && model.usage?.count == 5 })
        model.openCleanup()
        let cleaner = try #require(model.cleaner)
        cleaner.cleanup.kinds = [.text, .files]
        #expect(await eventually { cleaner.plan != nil })
        #expect(await themeFaults("清理面板", onPage: true) { Offscreen.host(CleanupSheet(model: cleaner, hasFavorites: true, delete: {}, cancel: {})).window } == [])
        model.closeCleanup()
        #expect(await themeFaults("没有清理完") { Offscreen.host(HistorySettingsSection(model: model), width: 588).window } == [])
        context.close()
    }
    /// 透明的地方铺白，深色里也是白。
    @Test func 缩略图在各主题下逐像素相同() throws {
        let blobs = Blobs(FileManager.default.temporaryDirectory.appending(path: "BlobsTheme-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: blobs.folder) }
        try blobs.prepare()
        #expect(try themeVariants { try Data(contentsOf: try #require(try blobs.stage(PasteboardImage(type: "public.png", data: Rig.png(900, 600)))).thumb) } == 1)
    }
}
