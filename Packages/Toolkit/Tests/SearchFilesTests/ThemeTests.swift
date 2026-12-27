import Contracts
import SearchCommon
@testable import SearchFiles
import SwiftUI
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 文件设置换主题 {
    @Test func 设置区() async throws {
        let bench = FilesBench(), context = bench.bench.settingsContext(for: "search.files")
        #expect(await themeFaults("搜索文件") { Offscreen.host(FilesSection(context: context), width: 588).window } == [])
        #expect(await themeFaults("不查找") { Offscreen.host(ExcludeSection(context: context), width: 588).window } == [])
        #expect(await themeFaults("添加排除项", onPage: true) { Offscreen.host(ExcludePopover(rules: .constant(ExcludeRule.defaults))).window } == [])
        // 用了系统的占位色时，换过去的与直接建的一样不变，上面查不出来。
        let shown = Offscreen.host(ExcludePopover(rules: .constant([])))
        func field(_ view: NSView) -> NSTextField? { view as? NSTextField ?? view.subviews.lazy.compactMap(field).first }
        let input = try #require(field(shown.view))
        #expect(input.placeholderAttributedString?.string == "目录名或 *.后缀" && placeholderFaults(input) == [])
        #expect(await fieldFaults(in: shown.window) == [])
        // 只画面板里的一行，字最全的那种。十个开关一起画太久，会挤到并行着的、掐时间的测试。
        let model = FilesSettingsModel(context: context)
        model.excludes.append(.name("vendor")); model.set(.go, false)
        #expect(await themeFaults("开发缓存") { Offscreen.host(CacheGroupRow(model: model, group: .go, isOpen: .constant(true)), width: 420).window } == [])
        bench.settings.aliases = [FolderAlias(place: SavedPlace(VolumeSpot(volume: "boot", relative: "Users/me/合同"), path: "/Users/me/合同"), alias: "ht")]
        let aliases = FilesSettingsModel(context: context)
        aliases.start(); aliases.openAliases()
        #expect(aliases.rows.count == 1)
        #expect(await fieldFaults(in: Offscreen.host(FolderAliasSheet(model: aliases)).window) == [])
        aliases.stop(); context.close()
    }
}
