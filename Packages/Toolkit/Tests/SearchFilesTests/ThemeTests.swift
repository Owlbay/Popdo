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
        context.close()
    }
}
