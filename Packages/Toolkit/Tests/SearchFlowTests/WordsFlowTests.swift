import Contracts
import Foundation
@testable import SearchCommon
@testable import SearchFiles
@testable import SearchIndex
import Testing
import ToolkitTestSupport

/// 日常叫法在索引、系统搜索、当场往下找三路上的结论一样。同一棵真的树，在自己建的临时目录里。
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) final class 日常叫法三条路 {
    private let world: SearchWorld
    init() throws { world = try SearchWorld() }
    private var top: String { world.root + "/树" }

    /// 级别，与是不是换了字才对上的。
    private static func mark(_ hit: FileHit) -> String { "\(hit.level)\(hit.isReworded ? " 换字" : "")" }
    private func indexed(_ query: FileQuery) async throws -> [String: String] {
        let id = try #require(world.files.roots.first).id
        var query = query; query.place = .init(root: id, path: "")
        return Dictionary(uniqueKeysWithValues: try await #require(world.index).query(query, limit: 9999).hits.map { ($0.path, Self.mark($0)) })
    }
    private func filter(_ query: FileQuery) -> FileFilter {
        let settings = world.files
        return FileFilter(query: query, places: FilePlaces(settings, nil), excludes: ExcludeFilter(settings.excludes, off: settings.offCacheGroups), disk: world.disk, place: top, inContents: false)
    }
    /// 系统搜索照条件只给名称对得上的，再过一遍过滤器。
    private func asked(_ query: FileQuery) throws -> [String: String] {
        let predicate = SystemSpotlight.predicate(for: SpotlightSearch(query, scopes: [top], inContents: false))
        var filter = filter(query), found: [String: String] = [:]
        for path in try #require(FileManager.default.enumerator(atPath: top)).compactMap({ $0 as? String }).map({ "\(top)/\($0)" }) {
            guard case .found(let facts) = world.disk.look(path) else { continue }
            let item: [String: Any] = [NSMetadataItemFSNameKey: (path as NSString).lastPathComponent, NSMetadataItemFSContentChangeDateKey: facts.modified!]
            guard predicate.evaluate(with: item) else { continue }
            if let hit = filter.hit(SpotlightFile(path: path, kind: facts.kind, modified: facts.modified, size: facts.size)) { found[path] = Self.mark(hit) }
        }
        return found
    }
    /// 这一层加上更深的。
    private func walked(_ query: FileQuery) async throws -> [String: String] {
        guard case .found(let contents) = world.disk.list(top, limit: 9999) else { return [:] }
        let walk = FolderWalk()
        walk.run(from: contents, filter(query), world.disk)
        var hits = FolderLevel(contents).hits(query, isBare: false, showsHidden: false, byTime: false, NameKeys()).shown
        for await more in walk.found { hits += more }
        #expect(walk.isComplete)
        return Dictionary(uniqueKeysWithValues: hits.map { ($0.path, Self.mark($0)) })
    }

    @Test func 截图与截屏_新的时间叫法_三路结论一样() async throws {
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now)
        let names = ["截图.png", "截图说明.md", "截屏2026-12-25.png", "里/旧截图.png", "里/截屏 报价.png", "里/更里/截屏.md", "里/截图合集/a.md", "里/截屏合集/b.md", "报价.md", "里/报价 2.md"]
        for (index, name) in names.enumerated() {
            let path = try world.file("树/" + name), day = try #require(calendar.date(byAdding: .day, value: -index, to: today))
            try FileManager.default.setAttributes([.modificationDate: day], ofItemAtPath: path)
        }
        try world.remember("树"); try await world.bench.run("search.files.sync", from: .resume)
        #expect(await soon { world.index?.isIdle == true && world.displays == [.current] })
        let expected: [(text: String, names: [String: String]?)] = [
            ("截图", ["截图.png": "0", "截图说明.md": "1", "截屏2026-12-25.png": "3 换字", "里/旧截图.png": "3", "里/截屏 报价.png": "3 换字", "里/更里/截屏.md": "3 换字", "里/截图合集": "1", "里/截屏合集": "3 换字"]),
            ("截屏", ["截图.png": "3 换字", "截图说明.md": "3 换字", "截屏2026-12-25.png": "1", "里/旧截图.png": "3 换字", "里/截屏 报价.png": "1", "里/更里/截屏.md": "0", "里/截图合集": "3 换字", "里/截屏合集": "1"]),
            ("截图 报价", ["里/截屏 报价.png": "3 换字"]), ("\"截图\"", ["截图.png": "0", "截图说明.md": "1", "里/旧截图.png": "3", "里/截图合集": "1"]),
            ("报价 -截图", ["报价.md": "0", "里/报价 2.md": "1"]), ("改于:前天 ext:png", ["截屏2026-12-25.png": "3"]), ("改于:最近7天 报价", ["里/截屏 报价.png": "3"]), ("改于:上周 ext:md,png", nil),
        ]
        for (text, names) in expected {
            let query = FileQuery.parse(text), one = try await indexed(query), two = try asked(query), three = try await walked(query)
            #expect(one == two && two == three, "\(text)")
            if let names { #expect(one == Dictionary(uniqueKeysWithValues: names.map { (top + "/" + $0.key, $0.value) }), "\(text)") } else { #expect(!one.isEmpty, "\(text)") }
        }
    }
}
