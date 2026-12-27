import Foundation
import SearchCommon
@testable import SearchIndex
import Testing

/// 不认界面语言的那一半：中英两种界面下都要过，写法见 `SearchCommonTests/TwoLanguagesTests.swift`。
@MainActor @Suite struct 两种语言 {
    let bench = IndexBench(), home = URL.homeDirectory.path

    @Test(arguments: ["整个家目录", "Desktop", "桌面", "杂物"]) func 自带文件夹的中文_英文写法都找得到同一个文件(_ title: String) async throws {
        let isWhole = title == "整个家目录", file = home + "/Desktop/a.txt"
        bench.world.make(file); bench.world.make(home + "/Documents/b.txt"); bench.world.make(home + "/Work/Desktop/c.txt")
        bench.add(isWhole ? home : home + "/Desktop", title)
        #expect(try await bench.matches())
        for text in ["桌面/a", "Desktop/a", "desktop/a"] { #expect(try await bench.paths(text).contains(file), "\(text)") }
        #expect(try await bench.paths("桌面/c").isEmpty)   // 别处叫 Desktop 的不是桌面
        if isWhole { #expect(try await bench.paths("文稿/b") == [home + "/Documents/b.txt"]) }
    }
    /// 译名只在内存里：库里存了，换一次语言就得重建。
    @Test func 库里没有界面上的写法() async throws {
        bench.world.make(home + "/Desktop/a.txt")
        let id = bench.add(home + "/Desktop", "桌面")
        #expect(try await bench.matches())
        #expect(bench.status(id).title == FolderNames.home["Desktop"])
        await bench.index.shutdown()
        let files = try FileManager.default.contentsOfDirectory(at: bench.folder, includingPropertiesForKeys: nil), data = try files.map { try Data(contentsOf: $0) }
        #expect(data.contains { $0.range(of: Data("a.txt".utf8)) != nil } && data.allSatisfy { $0.range(of: Data("桌面".utf8)) == nil })
    }
}
