import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import SwiftUI
import Testing
import ToolkitTestSupport

/// 设置区。界面用不显示的窗口排版。
@MainActor @Suite struct 文件设置区 {
    let bench = FilesBench()
    @Test func 改设置只动自己那一项_有实例就当场生效_没有不去建() async throws {
        try bench.addRoots()
        let model = FilesSettingsModel(context: bench.bench.settingsContext(for: "search.files"))
        model.start()
        model.searchesContent = true
        #expect(bench.settings.searchesContent && bench.settings.roots.count == 2 && bench.bench.instance(FilesComponent.self) == nil)
        _ = try await bench.component()
        model.excludes.append(.suffix("tmp"))
        #expect(bench.index.applied.last?.excludes.last == .suffix("tmp") && bench.settings.searchesContent && bench.settings.roots.count == 2)
        bench.spotlight.set { $0.missing = nil }
        let answer = try await bench.search("甲")
        answer.last?.controls.first?.toggle()   // 面板上关掉，开着的页面跟着变
        #expect(!model.searchesContent)
        model.stop()
        try await bench.bench.runtime.disable(["search.files"])
        model.excludes.removeAll { $0 == .hidden }
        #expect(!bench.settings.excludes.contains(.hidden))
    }
    @Test func 常用的在前_能清能关_索引不对账() async throws {
        try bench.addRoots()
        _ = try await bench.component()
        bench.disk.folder(FilesBench.work)
        let path = FilesBench.work + "/甲.md", applied = bench.index.applied.count
        bench.disk.put(path, .found(FileFacts(kind: .file, device: 1, inode: 9)))
        bench.spotlight.set { $0.names = [[file(path)]] }
        let model = FilesSettingsModel(context: bench.bench.settingsContext(for: "search.files"))
        model.start()
        #expect(model.putsFrequentFirst && model.settings.opens.isEmpty)
        try await bench.act("open", on: bench.search("甲").items[0])
        #expect(!model.settings.opens.isEmpty)   // 开着的页面跟着变
        model.clearOpens(); #expect(bench.settings.opens.isEmpty && bench.settings.opens.isOn)
        try await bench.act("open", on: bench.search("甲").items[0]); #expect(!bench.settings.opens.isEmpty)
        model.putsFrequentFirst = false
        try await bench.act("open", on: bench.search("甲").items[0])
        #expect(!model.putsFrequentFirst && bench.settings.opens.isEmpty && bench.settings.roots.count == 2)
        #expect(bench.index.applied.count == applied)
    }
    @Test func 页面照画板_点标签的叉就去掉() async throws {
        bench.settings.excludes = [.hidden, .name(".git"), .name("node_modules"), .name(".build"), .suffix("tmp")]
        let context = bench.bench.settingsContext(for: "search.files")
        #expect(Offscreen.host(FilesSection(context: context), width: 588).size.height == 72)
        let page = Offscreen.host(ExcludeSection(context: context), width: 588)
        #expect(page.size.height == 74)   // 组名 22、间距 6、卡片 46
        let remove = try #require(page.elements.first { $0.label == "去掉「*.tmp」" })
        #expect(page.elements.map(\.label).contains("添加排除项"))
        remove.press()
        #expect(bench.settings.excludes.last == .name(".build"))
        bench.settings.excludes = (0..<20).map { .name("目录\($0)") } + [.path("/" + String(repeating: "很长的目录/", count: 30))]
        let many = Offscreen.host(ExcludeSection(context: context).frame(width: 588))
        #expect(many.size.width == 588 && many.size.height > 74 + 34 * 2)
    }
    @Test func 编辑控件的勾选与规则对得上() {
        var rules = ExcludeRule.defaults
        let binding = Binding { rules } set: { rules = $0 }
        let editor = Offscreen.host(ExcludeEditor(rules: binding))
        func box(_ name: String) -> Offscreen.Element? { editor.elements.first { $0.label == name && $0.role == .checkBox } }
        box(".git、node_modules、.build")?.press()
        #expect(rules == [.hidden, .packages])
        box("隐藏文件夹")?.press()
        #expect(rules == [.packages])
        #expect(editor.elements.first { $0.label == "添加排除项" && $0.role == .button }?.isEnabled == false)
    }
}
