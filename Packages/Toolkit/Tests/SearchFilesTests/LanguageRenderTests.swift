import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import SwiftUI
import Testing
import ToolkitTestSupport

private let files = "Packages/Toolkit/Sources/Plugins/Search/Files", common = "Packages/Toolkit/Sources/Plugins/Search/Common", look = "Packages/Toolkit/Sources/Shared/Look"

/// 「文件」与「不查找」两组设置，和从它们弹出来的几张表单。588 是设置窗平时的宽度，362 是窗口最小、英文侧栏放宽以后剩下的。写法见 `scripts/languages/README.md`。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private let bench = FilesBench()
    private static let own = ["vendor", ".git", "node_modules", ".build", "*.tmp", "iTerm", "Contracts", "Notes", "Archive", "Downloads", "ct", "warning"]
    /// 规则里的名称，都是磁盘上的。
    private static var tools: [String] {
        CacheRule.all.flatMap(\.cases).flatMap { item in
            (item.matches + item.except).flatMap { match -> [String] in switch match { case .any: []; case .name(let name), .prefix(let name), .suffix(let name), .home(let name): [name]; case .nested(let parent, let name): [parent, name] } }
                + item.signs.flatMap { $0.beside + $0.inside + $0.insideAbsent + ($0.tag.map { [$0.file] } ?? []) }
        }
    }

    private func draw(_ name: String, made: [String] = [], _ make: () throws -> Offscreen) throws {
        #expect(try Gallery.draw("SearchFilesTests-\(name)", from: [files, common, look, look + "/SearchParts.swift"], made: Self.own + made, make) == [], "\(name)")
    }

    @Test func 两组设置() throws {
        var settings = FilesSettings()
        settings.excludes += [.name("vendor"), .suffix("tmp")]; settings.terminal = URL(filePath: "/Applications/iTerm.app")
        settings.aliases = [FolderAlias(place: SavedPlace(VolumeSpot(volume: "v", relative: "a"), path: "/Volumes/Archive/Contracts"), alias: "ct")]
        bench.disk.put("/Applications/iTerm.app"); bench.settings = settings
        let context = bench.bench.settingsContext(for: "search.files")
        for (suffix, width) in [("", CGFloat(588)), ("-最窄", 362)] {
            try draw("文件" + suffix) { Offscreen.host(FilesSection(context: context), width: width) }
            try draw("不查找" + suffix) { Offscreen.host(ExcludeSection(context: context).frame(width: width)) }
        }
        bench.settings = FilesSettings()
        for (suffix, width) in [("", CGFloat(588)), ("-最窄", 362)] { try draw("不查找-默认" + suffix) { Offscreen.host(ExcludeSection(context: context).frame(width: width)) } }
        try draw("添加排除项") { Offscreen.host(ExcludePopover(rules: .constant(ExcludeRule.defaults))) }
        context.close()
    }
    @Test func 开发缓存() async throws {
        try bench.addRoots(); bench.index.skipped = [.web: 1200, .rust: 1]
        _ = try await bench.component()
        let context = bench.bench.settingsContext(for: "search.files"), model = FilesSettingsModel(context: context)
        model.excludes.append(.name("vendor")); model.set(.go, false); model.start()
        for (name, display) in [("数量", RootStatus.Display.current), ("核对", .checking), ("暂缓", .deferred(.memory))] {
            bench.index.roots[0].display = display
            for (suffix, width) in [("", CGFloat(588)), ("-最窄", 362)] { try draw("缓存行-\(name)\(suffix)") { Offscreen.host(CachesRow(model: model) {}, width: width) } }
        }
        bench.index.roots[0].display = .current
        try draw("缓存面板", made: ["Python", "Rust", "Go", "Flutter"]) { Offscreen.host(CachesSheet(model: model) {}) }
        // 面板最高 520，点开的要滚才看得全：照面板里的宽度全画出来。
        try draw("缓存规则", made: ["Python", "Rust", "Go", "Flutter"] + Self.tools) {
            Offscreen.host(VStack(spacing: 0) { ForEach(CacheRule.Group.allCases, id: \.self) { CacheGroupRow(model: model, group: $0, isOpen: .constant(true)) } }, width: 420)
        }
        model.stop(); context.close()
    }
    @Test func 文件夹别名() async throws {
        let context = bench.bench.settingsContext(for: "search.files"), model = FilesSettingsModel(context: context)
        func row(_ path: String, _ text: String, _ state: AliasedFolder.State? = nil) -> FilesSettingsModel.AliasRow { .init(place: SavedPlace(VolumeSpot(volume: "v", relative: path), path: path), text: text, state: state ?? .here(path)) }
        let home = FilesBench.home
        model.rows = [row(home + "/Documents/Contracts", "ct"), row("/Volumes/Archive/Contracts", "ct", .offline), row(home + "/Downloads", "dl", .denied), row(home + "/Notes", "", .gone)]
        try draw("别名", made: ["dl"]) { Offscreen.host(FolderAliasSheet(model: model)) }
        model.rows += [row(home + "/Contracts", "ct")]
        try draw("别名-三个同名", made: ["dl"]) { Offscreen.host(FolderAliasSheet(model: model)) }
        for (name, text) in [("斜杠", "a/b"), ("筛选", "kind:image")] {
            model.rows = [row(home + "/Contracts", text)]
            try draw("别名-\(name)", made: [text]) { Offscreen.host(FolderAliasSheet(model: model)) }
        }
        model.rows = (0..<FilesSettings.aliasLimit).map { row(home + "/Contracts/\($0)", "") }
        try draw("别名-满了") { Offscreen.host(FolderAliasSheet(model: model)) }
        context.close()
    }
}
