import Contracts
import CoreText
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport
import Words

/// 不认界面语言的那一半：中英两种界面下都要过，写法见 `SearchCommonTests/TwoLanguagesTests.swift`。
@MainActor @Suite struct 两种语言 {
    let bench = FilesBench(), home = FilesBench.home
    private func facts(_ kind: FileHit.Kind = .file) -> FileFacts { FileFacts(kind: kind, isHidden: false, modified: Date(timeIntervalSince1970: 1_790_000_000), isPlaceholder: false, size: 1, device: 1, inode: 1) }
    private func browse(_ folder: String, _ text: String) async throws -> FilesBench.Answer {
        let answer = try await bench.start(text, [FileToken.place(.init(root: nil, path: folder)).token])
        await answer.task?.value
        return answer
    }
    private func choose(_ text: String) async throws -> [String] {
        let answer = try await bench.start(text, [FileToken.choosing(text: "").token])
        await answer.task?.value
        return answer.items.map(\.id)
    }

    @Test func 系统搜索给的_照中文_英文写法都留下() async throws {
        let path = home + "/Desktop/报价.md"
        for text in ["桌面/报价", "Desktop/报价"] {
            bench.spotlight.set { $0.names = [[file(path)]] }
            #expect(try await bench.search(text).items.map(\.id) == [path], "\(text)")
        }
    }
    @Test func 走路径_在家目录里筛_两种写法都到桌面() async throws {
        bench.disk.put(home, .found(facts(.folder))); bench.disk.put(home + "/Desktop", .found(facts(.folder))); bench.disk.put(home + "/Desktop/a.md", .found(facts()))
        for name in ["桌面", "Desktop"] {
            #expect(try await browse("\(home)/\(name)", "").items.map(\.id) == [home + "/Desktop/a.md"], "\(name)")
            #expect(try await browse(home, name).items.first?.id == home + "/Desktop", "\(name)")
        }
    }
    @Test func 固定着的自带文件夹_不管存的是哪种写法_都照现在的界面显示() async throws {
        for saved in ["桌面", "Desktop"] {
            bench.settings.pins = [PinnedFile(place: SavedPlace(VolumeSpot(volume: "v", relative: "d"), path: home + "/Desktop", name: saved), isFolder: true)]
            #expect(try await bench.start("").items.first?.title == FolderNames.home["Desktop"], "\(saved)")
        }
    }
    @Test func 从面板添加的_哪种界面下都存中文写法_换了语言才跟着变() async throws {
        let bench = FilesBench(), session = UUID()
        bench.spotlight.set { $0.missing = nil }; bench.disk.lead(FolderNames.cloud)
        func open() async -> FilesBench.Answer {
            let answer = FilesBench.Answer()
            answer.task = bench.bench.router.search("files", SearchRequest(session: session, text: "")) { answer.batches.append($0) }
            await answer.task?.value
            return answer
        }
        for index in [0, 4] { await open().last?.notices.first?.options[index].toggle() }
        guard case .run(let add)? = await open().last?.notices.first?.button?.effect else { throw ActionError.notAccepted }
        try await add()
        #expect(bench.settings.roots.map(\.title) == ["桌面", "文稿", "下载", "iCloud 云盘"])
        #expect(bench.settings.roots.map(\.shownTitle) == bench.settings.roots.map { FolderNames.title(of: $0.path) })
    }
    /// 照缓存规则面板里的宽度与字号排一遍，每一处折行都得在两个名称之间。
    @Test func 缓存规则折行时不拆开名称() {
        func breaks(_ line: String) -> [String] {
            let text = CacheRuleText.wrapping(line) as NSString, font = CTFontCreateUIFontForLanguage(.system, 12, nil)!
            let setter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: text as String, attributes: [.init(kCTFontAttributeName as String): font])), signs = "\u{200B}\u{2060}"
            var start = 0, wrong: [String] = []
            while start < text.length {
                start += CTTypesetterSuggestLineBreak(setter, start, 366)
                // 前一行以空格、标点或汉字收尾才是名称之间。
                if start < text.length, let last = text.substring(to: start).last(where: { !signs.contains($0) }), last.isASCII, last != " " { wrong.append(text.substring(to: start) + "|" + text.substring(from: start)) }
            }
            return wrong
        }
        let english = [".parcel-cache, .angular/cache, .yarn/cache, .yarn/unplugged, .vitepress/cache, and .docusaurus", "__pycache__, .pytest_cache, .mypy_cache, .ruff_cache, .hypothesis, .ipynb_checkpoints, or .nox"]
        for line in CacheRule.Group.allCases.flatMap(CacheRuleText.lines) + english { #expect(breaks(line) == []) }
    }
    @Test func 缓存规则的列举_三样以上与都没有的写法() {
        let lines = CacheRule.Group.allCases.flatMap(CacheRuleText.lines), isChinese = Words.language == .zhHans
        func has(_ chinese: String, _ english: String) { #expect(lines.contains { $0.hasSuffix(isChinese ? chinese : english) }, "\(isChinese ? chinese : english)") }
        has("里面有 lcov.info、coverage-final.json、coverage-summary.json、clover.xml 或 lcov-report", "containing lcov.info, coverage-final.json, coverage-summary.json, clover.xml, or lcov-report")
        has("旁边有 go.mod 或 go.work，且里面有 modules.txt", "next to go.mod or go.work, and containing modules.txt")
        has("没有 *.xcodeproj、*.xcworkspace、Package.swift", "without *.xcodeproj, *.xcworkspace, or Package.swift")
    }
    @Test func 旧版存的目录名_照现在的界面显示_换目录时两种写法都找得到() async throws {
        let id = UUID()
        bench.settings.roots = [RootRecord(id: id, title: "桌面", path: home + "/Desktop", volume: "v", relative: "d")]
        #expect(bench.settings.roots[0].title == "桌面" && bench.settings.roots[0].shownTitle == FolderNames.home["Desktop"])
        for title in ["桌面", "Desktop"] {
            bench.index.roots = [RootStatus(id: id, title: title, path: home + "/Desktop", display: .current)]
            for text in ["桌面", "Desktop"] { #expect(try await choose(text).contains(home + "/Desktop"), "\(title) \(text)") }
        }
    }
}
