import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing

@Suite struct 文件结果行 {
    private let home = FilePlaces.home, id = UUID()
    private var places: FilePlaces { FilePlaces(roots: [.init(id: UUID(), title: "工作目录", path: "\(home)/Work"), .init(id: id, title: "合同", path: "\(home)/Work/Contracts"), .init(id: UUID(), title: "归档盘", path: "/Volumes/A")]) }

    @Test func 候选省去转写后仍按同一规则打分() {
        for (name, text) in [("项目周报.pdf", "项目周报"), ("项目周报-1.pdf", "项目"), ("合同草稿.md", "ext:md"),
                             ("截屏-3.png", "截图-3"), ("项目周报.txt", "xmzb"), ("项目周报.txt", "项目 zhoubao"),
                             ("项目周报.txt", "\"周报\""), ("项目周报.txt", "\"周报\" xm"), ("老项目周报.txt", "项目")] {
            let matcher = FileMatcher(.parse(text))
            let full = Names.key(name), candidate = matcher.keyForCandidate(name)
            let level = matcher.level(full)
            #expect(level != nil)
            #expect(matcher.level(candidate) == level)
            if let level { #expect(matcher.isReworded(candidate, level: level) == matcher.isReworded(full, level: level)) }
        }
    }

    @Test func 副标题从最里层的已添加目录写起_不在里面的从个人目录写起() {
        let table = [("\(home)/Work/说明/a.md", "工作目录 / 说明"), ("\(home)/Work/a.md", "工作目录"), ("\(home)/Work/Contracts/2026/a.pdf", "合同 / 2026"), ("\(home)/Work/Contracts", "个人 / Work"),
                     ("\(home)/Documents/甲/a.md", "个人 / 文稿 / 甲"), ("\(home)/a.md", "个人"), ("\(home)/甲/Documents/a.md", "个人 / 甲 / Documents"),
                     ("/Volumes/A/甲/a.md", "归档盘 / 甲"), ("/Volumes/B/甲/a.md", "B / 甲"), ("/opt/x/a.md", "opt / x"), ("/a.md", "/"),
                     ("\(home)/Library/Mobile Documents/com~apple~CloudDocs/a.md", "iCloud 云盘"), ("\(home)/Library/Mobile Documents/com~apple~CloudDocs/甲/a.md", "iCloud 云盘 / 甲")]
        for (path, expected) in table { #expect(places.subtitle(of: path) == expected, "\(path)") }
    }
    @Test func 目录线索认得显示名_也认得已添加目录上面的几级() {
        var filter = FileFilter(query: .parse("文稿/报价"), places: places, excludes: ExcludeFilter([]), disk: nil, place: nil, inContents: false)
        #expect(filter.hit(SpotlightFile(path: "\(home)/Documents/甲/报价.md")) != nil && filter.hit(SpotlightFile(path: "\(home)/甲/报价.md")) == nil)
        for clue in ["合同", "ht", "contracts", "工作", "工作目录/合同"] {
            filter = FileFilter(query: .parse("\(clue)/报价"), places: places, excludes: ExcludeFilter([]), disk: nil, place: nil, inContents: false)
            #expect(filter.hit(SpotlightFile(path: "\(home)/Work/Contracts/报价.md")) != nil, "\(clue)")
        }
    }
    @Test func 只要目录时_包按名称认_点开头的目录不算() {
        var filter = FileFilter(query: FileQuery(words: ["rtfd"], onlyFolders: true), places: places, excludes: ExcludeFilter([]), disk: nil, place: nil, inContents: false)
        #expect(filter.hit(SpotlightFile(path: "\(home)/甲/.rtfd", kind: .folder)) != nil && filter.hit(SpotlightFile(path: "\(home)/甲/a.rtfd", kind: .folder)) == nil)
    }
    @Test func 日期不是今年的带年份() {
        func day(_ year: Int, _ month: Int, _ day: Int) -> Date { Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day, hour: 12))! }
        #expect(FileRows.date(day(2026, 12, 20), now: day(2026, 12, 24)) == "12月20日" && FileRows.date(day(2025, 8, 3), now: day(2026, 1, 1)) == "2025年8月3日")
        #expect(FileRows.size(1_200_000) == "1.2 MB" && FileRows.size(1_200_000) == "1.2 MB" && FileRows.size(0) != FileRows.size(1))
    }
    @Test func 名称与上级从最后一个斜杠拆_与系统的拆法一样() {
        for path in ["/", "/甲", "/甲/乙 丙.md", "/a/b.c/.藏", "/甲/e\u{301}.txt", "/甲/乙/", "没有斜杠"] { #expect(FileHit(path: path, kind: .file, level: 0).name == (path as NSString).lastPathComponent, "\(path)") }
        for path in ["/甲", "/甲/乙 丙.md", "/a/b.c/.藏"] { #expect(FilePlaces.parent(of: path) == (path as NSString).deletingLastPathComponent, "\(path)") }
        #expect(FilePlaces.steps(to: "/甲", from: "/") == nil && FilePlaces.steps(to: "/甲/乙", from: "/") == "甲" && FilePlaces.steps(to: "/甲/乙/丙/丁", from: "/甲") == "乙 / 丙")
        #expect(FilePlaces.steps(to: "/甲/乙", from: "/甲") == nil && FilePlaces.steps(to: "/甲乙/丙", from: "/甲") == nil && FilePlaces.steps(to: "/甲", from: "/甲") == nil)
    }
    @Test func 预览栏由后缀决定() {
        func preview(_ name: String, _ kind: FileHit.Kind = .file) -> Bool { FileRows.hasPreview(FileHit(path: "/\(name)", kind: kind, level: 0)) }
        for name in ["a.pdf", "a.PNG", "a.heic", "a.mp4", "a.mp3", "a.docx", "a.pages", "a.key", "a.pptx", "a.numbers", "a.xlsx"] { #expect(preview(name), "\(name)") }
        for name in ["a.md", "a.txt", "a.swift", "a.json", "a.zip", "a", "a.没见过"] { #expect(!preview(name), "\(name)") }
        #expect(!preview("报价记录", .folder) && !preview("a.pdf", .link) && preview("a.numbers", .folder))
        let row = FileRows.row(FileHit(path: "/a.pdf", kind: .file, level: 1, modified: .init(timeIntervalSince1970: 0), size: 1_200_000), in: places, actions: [])
        #expect(row.preview?.details.map(\.label) == ["修改", "大小"] && row.preview?.file?.path == "/a.pdf")
    }
}

/// 正式实现。只碰自己的临时目录；查询在没有内容的目录里进行。
@Suite final class 系统的两件 {
    private let root = FileManager.default.temporaryDirectory.appending(path: "SearchFiles-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }

    @Test func 看一眼认得出种类_隐藏标志与读不读得了() throws {
        let disk = SystemFileDisk(), a = root.appending(path: "a.md"), link = root.appending(path: "b"), folder = root.appending(path: "c")
        try Data("x".utf8).write(to: a)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: a)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func facts(_ url: URL) -> FileFacts? { if case .found(let facts) = disk.look(url.path) { facts } else { nil } }
        #expect(facts(a)?.kind == .file && facts(link)?.kind == .link && facts(folder)?.kind == .folder && facts(a)?.isReadable == true && facts(a)?.isHidden == false)
        #expect(chflags(folder.path, UInt32(UF_HIDDEN)) == 0 && facts(folder)?.isHidden == true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: a.path)
        #expect(facts(a)?.isReadable == false)
        #expect(disk.look(root.appending(path: "没有").path) == .missing && disk.look(a.appending(path: "x").path) == .missing)
    }
    @Test func 条件写成系统认得的样子_标点不当通配符() {
        func text(_ words: [String], _ extensions: [String] = [], contents: Bool = false, folders: Bool = false) -> String {
            SystemSpotlight.predicate(for: SpotlightSearch(scopes: [], words: words, extensions: extensions, inContents: contents, onlyFolders: folders)).predicateFormat
        }
        #expect(text(["报价", "a*(b"]) == #"kMDItemFSName LIKE[cd] "*报价*" AND kMDItemFSName LIKE[cd] "*a??b*""#)
        #expect(text(["付款 \"x"], contents: true) == #"kMDItemTextContent CONTAINS[cd] "付款 \"x""#)
        #expect(text(["截图"]) == #"kMDItemFSName LIKE[cd] "*截图*" OR kMDItemFSName LIKE[cd] "*截屏*""# && text(["截屏", "a"]) == #"(kMDItemFSName LIKE[cd] "*截屏*" OR kMDItemFSName LIKE[cd] "*截图*") AND kMDItemFSName LIKE[cd] "*a*""#)
        #expect(text(["截图"], contents: true) == #"kMDItemTextContent CONTAINS[cd] "截图""#)
        #expect(text([], ["pdf"]) == #"kMDItemFSName LIKE[c] "*.pdf""#)
        #expect(text(["a"], ["pdf", "md"], folders: true) == #"kMDItemFSName LIKE[cd] "*a*" AND (kMDItemFSName LIKE[c] "*.pdf" OR kMDItemFSName LIKE[c] "*.md") AND (kMDItemContentTypeTree == "public.folder" OR kMDItemContentTypeTree == "public.symlink")"#)
    }
    @Test func 筛选也写进条件_一个条件都没有时不给空的() throws {
        func text(_ query: FileQuery, contents: Bool = false) -> String { SystemSpotlight.predicate(for: SpotlightSearch(query, scopes: [], inContents: contents)).predicateFormat }
        for (name, type) in [("图片", FileType.image), ("代码", .code), ("影片", .movie), ("压缩包", .archive)] {
            #expect(text(.parse("种类:\(name) a")) == #"kMDItemFSName LIKE[cd] "*a*" AND ("# + type.identifiers.map { "kMDItemContentTypeTree == \"\($0)\"" }.joined(separator: " OR ") + ")")
        }
        #expect(text(.parse("大小:>1mb 大小:<=1gb")) == "kMDItemFSSize > 1000000 AND kMDItemFSSize <= 1000000000")
        let today = FilePeriod.today.range()
        #expect(SystemSpotlight.predicate(for: SpotlightSearch(.parse("改于:今天"), scopes: [], inContents: false)) == NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "kMDItemFSContentChangeDate >= %@", today.lowerBound as NSDate), NSPredicate(format: "kMDItemFSContentChangeDate < %@", today.upperBound as NSDate)]))
        #expect(text(FileQuery()) == #"kMDItemFSName LIKE "*""#)
        // 与名称完全相同的那一个，不管别的条件都要；正文一路不管。
        let query = FileQuery.parse("~/Desktop/大小:>1mb a.txt")
        #expect(text(query) == #"(kMDItemFSName LIKE[cd] "*a?txt*" AND kMDItemFSSize > 1000000) OR kMDItemFSName LIKE[cd] "大小??1mb?a?txt" OR kMDItemFSName LIKE[cd] "a?txt""#)
        #expect(text(query, contents: true) == #"kMDItemTextContent CONTAINS[cd] "a.txt" AND kMDItemFSSize > 1000000"#)
    }
    @Test func 真的查一次能结束_不再读就停() async throws {
        let search = SpotlightSearch(scopes: [root.path], words: ["没有这个文件"], extensions: [], inContents: false, onlyFolders: false), spotlight = SystemSpotlight()
        // 系统对条件的写法很挑，不认得就抛异常，所以每种都真的问一次。
        var all = [search, search, search, search, search]
        all[1].inContents = true
        all[2].words = []; all[2].extensions = ["pdf"]
        all[3].words = ["a*(b", "\"x\""]; all[3].extensions = ["pdf", "tar.gz"]
        all[4].onlyFolders = true
        all += ["种类:图片", "种类:代码 种类:文稿 a", "改于:今天", "改于:今天 改于:昨天 大小:>1mb 大小:<1gb *.pdf,md", "大小:>=0b \"a/b\"", "\(root.path)/x", "\(root.path)/种类:图片 x", "\(root.path)/-x"].map { SpotlightSearch(.parse($0), scopes: [root.path], inContents: false) }
        all.append(SpotlightSearch(.parse("种类:文稿 a"), scopes: [root.path], inContents: true))
        all.append(all[5]); all[all.count - 1].onlyFolders = true
        var count = 0
        for search in all { for try await files in spotlight.find(search) { count += files.count } }
        #expect(count == 0)
        let reading = Task { for try await _ in spotlight.find(search) {} }
        reading.cancel()
        _ = await reading.result
    }
}
