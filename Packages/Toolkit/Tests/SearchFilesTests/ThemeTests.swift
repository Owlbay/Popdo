import Contracts
import SearchCommon
@testable import SearchFiles
import SwiftUI
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 文件设置换主题 {
    @Test func 设置区() async {
        let bench = FilesBench(), context = bench.bench.settingsContext(for: "search.files")
        #expect(await themeFaults("搜索文件") { Offscreen.host(FilesSection(context: context), width: 588).window } == [])
        #expect(await themeFaults("不查找") { Offscreen.host(ExcludeSection(context: context), width: 588).window } == [])
        #expect(await themeFaults("添加排除项", onPage: true) { Offscreen.host(ExcludePopover(rules: .constant(ExcludeRule.defaults))).window } == [])
        context.close()
    }
}
