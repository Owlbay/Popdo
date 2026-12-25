import Contracts
import Foundation
@testable import SearchCommon
@testable import SearchFiles
@testable import SearchIndex
import Testing
import ToolkitTestSupport

/// 内置规则在真的磁盘上走三条路：扫描、监听、系统搜索。都在自己建的临时目录里，固定在个人目录里的几条由索引那边的测试管。
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) final class 内置规则三条路 {
    private let world: SearchWorld
    init() throws { world = try SearchWorld() }

    /// 每条规则的每个写法、每种标志各一处，相对路径；另有几处同名却没有标志的。
    private static let cases: [(folder: String, files: [String], tag: (file: String, text: String)?)] = CacheRule.all.flatMap { rule in
        rule.cases.enumerated().flatMap { item in
            item.element.matches.enumerated().flatMap { match -> [(String, [String], (String, String)?)] in
                let signs = item.element.signs.isEmpty ? [Sign()] : item.element.signs
                return signs.enumerated().compactMap { sign in
                    let place = "处 \(rule.id)-\(item.offset)-\(match.offset)-\(sign.offset)"
                    let folder: String
                    switch match.element {
                    case .any: folder = "\(place)/随便"
                    case .name(let name): folder = "\(place)/\(name)"
                    case .prefix(let text): folder = "\(place)/\(text)甲"
                    case .suffix(let text): folder = "\(place)/甲\(text)"
                    case .nested(let parent, let name): folder = "\(place)/\(parent)/\(name)"
                    case .home: return nil
                    }
                    let parent = (folder as NSString).deletingLastPathComponent
                    return (folder, sign.element.beside.map { "\(parent)/\($0)" } + sign.element.inside.map { "\(folder)/\($0)" }, sign.element.tag.map { ("\(folder)/\($0.file)", $0.prefix) })
                }
            }
        }
    }
    private static let plain = ["build", "target", "dist", "vendor", "out", "obj", "coverage", "Library", "deps"].map { "普通/\($0)" }

    private func write(_ path: String, _ text: String = "") throws {
        let url = URL(filePath: world.root + "/" + path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    private func contents(_ root: String) throws { for folder in Self.cases.map(\.folder) + Self.plain { try write("\(root)/\(folder)/例顶层.txt"); try write("\(root)/\(folder)/里/例深.txt") } }
    private func signs(_ root: String) throws { for item in Self.cases { for file in item.files { try write("\(root)/\(file)") }; if let tag = item.tag { try write("\(root)/\(tag.file)", tag.text) } } }
    private func indexed(_ root: String) async throws -> Set<String> {
        let id = try #require(world.files.roots.first { $0.path == world.root + "/" + root }).id
        return Set(try await #require(world.index).query(FileQuery(words: ["例"], place: .init(root: id, path: "")), limit: 9999).hits.map { String($0.path.dropFirst(world.root.count + root.count + 2)) })
    }
    /// 系统搜索把里面的文件全都给出来，看过滤器留下哪些。
    private func filtered(_ root: String, isLimited: Bool = false) -> Set<String> {
        let settings = world.files
        var filter = FileFilter(query: FileQuery(words: ["例"]), places: FilePlaces(settings, nil), excludes: ExcludeFilter(settings.excludes, off: settings.offCacheGroups), disk: world.disk, place: isLimited ? world.root + "/" + root : nil, inContents: false)
        let all = FileManager.default.enumerator(atPath: world.root + "/" + root)?.compactMap { $0 as? String } ?? []
        return Set(all.filter { $0.contains("例") }.compactMap { filter.hit(SpotlightFile(path: "\(world.root)/\(root)/\($0)", kind: .file))?.path }.map { String($0.dropFirst(world.root.count + root.count + 2)) })
    }

    private func settles(_ isDone: () async throws -> Bool) async throws -> Bool {
        let clock = ContinuousClock(), start = clock.now
        while clock.now - start < .seconds(15) { if try await isDone() { return true }; try await Task.sleep(for: .milliseconds(20)) }
        return false
    }

    @Test func 每条规则_扫描与监听与系统搜索留下的一样() async throws {
        #expect(Self.cases.count > 90)
        try contents("扫"); try signs("扫"); try write("听/a.txt")
        try world.remember("扫"); try world.remember("听")
        try FilesSettings.edit(world.fakes.vault.preferences("search.files", version: 1)) { $0.excludes = [] }   // 点开头的也要比
        try await world.bench.run("search.files.sync", from: .resume)
        #expect(await soon { world.index?.isIdle == true && world.displays == [.current, .current] })
        let expected = Set(Self.plain.flatMap { ["\($0)/例顶层.txt", "\($0)/里/例深.txt"] } + Self.cases.map(\.folder).filter { $0.hasPrefix("处 web-dist") || $0.hasPrefix("处 py-dist") }.map { "\($0)/例顶层.txt" })
        #expect(try await indexed("扫") == expected)
        #expect(filtered("扫") == expected)
        // 先有内容，扫过了才来标志。
        try contents("听")
        let early = Set((Self.cases.filter { !$0.files.isEmpty || $0.tag != nil }.map(\.folder) + Self.plain).map { "\($0)/里/例深.txt" })
        #expect(try await settles { try await self.indexed("听").isSuperset(of: early) })
        try signs("听")
        #expect(try await settles { try await self.indexed("听") == expected })
        #expect(filtered("听") == expected)
    }
    @Test func 单独添加的缓存文件夹_里面更深的缓存三条路都收() async throws {
        for path in ["build/里/例a.txt", "DerivedData/例b.txt"] { try write("听/target/\(path)"); try write("扫/target/\(path)") }
        try write("扫/Cargo.toml"); try write("听/Cargo.toml")
        try world.remember("扫/target"); try world.remember("听")
        try await world.bench.run("search.files.sync", from: .resume)
        #expect(await soon { world.index?.isIdle == true && world.displays == [.current, .current] })
        #expect(try await indexed("扫/target") == ["build/里/例a.txt", "DerivedData/例b.txt"])
        #expect(filtered("扫/target") == ["build/里/例a.txt", "DerivedData/例b.txt"])
        #expect(try await indexed("听").isEmpty && filtered("听").isEmpty)
        try world.remember("听/target")
        try await world.bench.run("search.files.sync", from: .resume)
        #expect(await soon { world.index?.isIdle == true && world.displays == [.current, .current, .current] })
        try write("听/target/DerivedData/深/例c.txt")
        #expect(await soon { world.index?.isIdle == true && world.index?.roots.last?.count == 7 })
        #expect(try await indexed("听/target") == ["build/里/例a.txt", "DerivedData/例b.txt", "DerivedData/深/例c.txt"])
        #expect(filtered("听/target") == ["build/里/例a.txt", "DerivedData/例b.txt", "DerivedData/深/例c.txt"])
        // 限定在外层，两路也都有。
        let all: Set = ["target/build/里/例a.txt", "target/DerivedData/例b.txt", "target/DerivedData/深/例c.txt"]
        #expect(try await indexed("听") == all && filtered("听", isLimited: true) == all)
    }
}
