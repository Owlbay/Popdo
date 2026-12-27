import Foundation
@testable import SearchCommon
import Testing
import ToolkitTestSupport

/// 规格 search-extras 第 5 节「文件夹别名」：存与写法。
@MainActor @Suite struct 文件夹别名的记录 {
    private func alias(_ relative: String, _ text: String) -> FolderAlias { FolderAlias(place: SavedPlace(VolumeSpot(volume: "v", relative: relative), path: "/盘/" + relative), alias: text) }

    /// 样本是加别名以前存下的，写死在这里。
    @Test func 旧偏好读得出来_别名缺字段只丢那一条() throws {
        let old = #"{"searchesContent":true,"excludes":[],"roots":[{"id":"6B1C7E0A-3F55-4C1C-9C1E-0D7E0F0A1B2C","title":"工作","path":"/w","volume":"v","relative":"w","isPaused":false}],"pinnedFiles":[{"place":{"volume":"v","relative":"甲","path":"/甲","name":"甲"},"isFolder":true,"pinnedAt":5}]}"#
        var settings = FilesSettings.load(MemoryPreferences(Data(old.utf8)))
        #expect(settings.searchesContent && settings.roots.map(\.title) == ["工作"] && settings.pins.map(\.place.name) == ["甲"] && settings.aliases.isEmpty)
        #expect(!String(decoding: try JSONEncoder().encode(settings), as: UTF8.self).contains("folderAliases"))
        settings.aliases = [alias("合同", "ht"), alias("报价", "bj"), alias("素材", "sc")]
        #expect(FilesSettings.load(MemoryPreferences(try JSONEncoder().encode(settings))) == settings)
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any]), aliases = try #require(json["folderAliases"] as? [[String: Any]])
        aliases[1]["place"] = nil; json["folderAliases"] = aliases
        let read = FilesSettings.load(MemoryPreferences(try JSONSerialization.data(withJSONObject: json)))
        #expect(read.aliases.map(\.alias) == ["ht", "sc"] && read.roots == settings.roots && read.pins == settings.pins)
    }
    @Test func 改名移动后跟着改_没有固定项也改_里面的一起() {
        var settings = FilesSettings()
        settings.aliases = [alias("甲", "a"), alias("甲/里", "b"), alias("甲二", "c")]
        #expect(settings.follow(from: VolumeSpot(volume: "v", relative: "甲"), to: VolumeSpot(volume: "新", relative: "乙"), path: "/新盘/乙").isEmpty)
        #expect(settings.aliases.map(\.place.path) == ["/新盘/乙", "/新盘/乙/里", "/盘/甲二"] && settings.aliases.map(\.alias) == ["a", "b", "c"] && settings.aliases.map(\.place.name) == ["乙", "里", "甲二"])
    }
    @Test func 斜杠与筛选的写法不能当别名() {
        for text in ["a/b", "／", "~/合同"] { #expect(FolderAlias.problem(in: text) == "别名里不能有 /", "\(text)") }
        for text in ["种类:图片", "种类:", "种类：", "KIND:x", "改于:", "dm:7d", "大小:", "size:>1mb", "ext:pdf", "*.psd", "-草稿", "甲 -乙"] { #expect(FolderAlias.problem(in: text) == "这是筛选的写法，不能当别名", "\(text)") }
        for text in ["ht", "合同", "种类", "我的 合同", "a:b", "a-b", "v1.2", "2026"] { #expect(FolderAlias.problem(in: text) == nil, "\(text)") }
        #expect(FolderAlias.trimmed("  ht \n") == "ht" && FolderAlias.trimmed(String(repeating: "长", count: 40)).count == 32)
    }
}
