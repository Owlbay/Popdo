import Contracts
import Foundation
import SearchCommon
@testable import SearchIndex
import Testing
import ToolkitTestSupport
import WorkBudget

/// 占着文件组件的编号，只为领到它名下的数据目录与后台活。
final class Holder: Component, FileIndexHolder {
    static let manifest = ComponentManifest(id: "search.files", title: "文件", enabledByDefault: true,
                                            actions: [ActionDescriptor(id: "search.files.sync", title: "核对搜索目录", entries: [.menu, .settings]),
                                                      ActionDescriptor(id: "search.files.refresh", title: "刷新", accepts: [.text], entries: [.settings]),
                                                      ActionDescriptor(id: "search.files.rebuild", title: "重建", accepts: [.text], entries: [.settings])],
                                            optional: [Capability.dataFolder.id, Capability.workload.id, Capability.files.id, Capability.fileIndex.id])
    let fileIndex: (any FileIndex)?
    init(context: ComponentContext) throws(ActionError) { fileIndex = try? context.service(.fileIndex) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) { await fileIndex?.shutdown() }
}

@MainActor final class IndexBench {
    let bench = Bench(plugin: "search", Holder.self), world = World(), center: WorkCenter, pressure: FakePressure
    private(set) var owner: Owner, index: DirectoryIndex
    var settings = FilesSettings()

    init() {
        bench.addHostServices()
        (center, pressure) = bench.addWorkload()
        owner = Owner(component: "search.files", ledger: bench.ledger)
        index = Self.make(owner, bench, world)
    }
    private static func make(_ owner: Owner, _ bench: Bench, _ world: World) -> DirectoryIndex {
        DirectoryIndex(context: bench.capabilities.context(for: owner, manifest: Holder.manifest), disk: world, volumes: world, feed: world, now: { Date(timeIntervalSince1970: 1_790_000_000) })
    }
    var folder: URL { try! bench.fakes.folders.make(.cache, for: "search.files") }
    var held: [String] { bench.ledger.entries(of: "search.files").map(\.label).sorted() }

    /// 关掉再开：旧的停干净，同一份库交给新的实例。
    func restart(then change: () -> Void = {}) async {
        await index.shutdown()
        #expect(held.isEmpty)
        owner.revoke()
        change()
        owner = Owner(component: "search.files", epoch: owner.epoch + 1, ledger: bench.ledger)
        index = Self.make(owner, bench, world)
        index.apply(settings)
    }
    @discardableResult func add(_ path: String, _ title: String? = nil) -> UUID {
        let (volume, relative) = world.locate(path)!
        let root = RootRecord(title: title ?? (path as NSString).lastPathComponent, path: path, volume: volume.key, relative: relative)
        settings.roots.append(root)
        index.apply(settings)
        return root.id
    }
    func pause(_ isPaused: Bool, _ ids: UUID...) {
        for index in settings.roots.indices where ids.isEmpty || ids.contains(settings.roots[index].id) { settings.roots[index].isPaused = isPaused }
        index.apply(settings)
    }
    func remove(_ id: UUID) { settings.roots.removeAll { $0.id == id }; index.apply(settings) }
    func status(_ id: UUID) -> RootStatus { index.roots.first { $0.id == id }! }
    func until(_ condition: @MainActor () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(20)
        while !condition() { if ContinuousClock.now > end { return false }; try? await Task.sleep(for: .milliseconds(2)) }
        return true
    }
    /// 没有正在做的，而且过一小会儿还是这样。
    @discardableResult func settled() async -> Bool {
        while true {
            guard await until({ index.isIdle }) else { return false }
            try? await Task.sleep(for: .milliseconds(15))
            if index.isIdle { return true }
        }
    }
    /// 库里现在收着的全部路径。凡是有环、断线、重名的都会露出来。
    func stored() throws -> [String] { try rows().listed }
    /// 收着的，以及记着略过的。记号对不上普通的行、或指着没有的行，都算出错。
    func rows() throws -> (listed: [String], skipped: [String]) {
        guard let database = try IndexReader.open(in: folder) else { return ([], []) }
        let marked = Set(try database.all("select entry from skipped") { $0.int(0) }), sound = try database.first("select count(*) from skipped s join entry e on e.id = s.entry where e.tree > 0 and e.kind = 3 and s.rule <> ''") { Int($0.int(0)) }
        if sound != marked.count { return (["略过的记号对不上行"], []) }
        let rows = try database.all("select id, parent, name, kind, tree from entry where tree > 0") { ($0.int(0), $0.int(1), $0.text(2), $0.int(3), $0.int(4)) }
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.0, $0) })
        let tops = Dictionary(uniqueKeysWithValues: try database.all("select r.entry, v.key, r.relative from root r join volume v on v.id = r.volume where r.entry <> 0") { ($0.int(0), ($0.text(1), $0.text(2))) })
        var listed: [String] = [], skipped: [String] = []
        for row in rows {
            if row.1 == 0 { continue }
            var names = [row.2], parent = row.1
            while let up = byID[parent], up.1 != 0 { names.append(up.2); parent = up.1; if names.count > 100 { return (["有环"], []) } }
            guard let (volume, relative) = tops[parent] else { return (["断线：\(names)"], []) }
            let path = (world.find(volume)?.path(of: relative) ?? "离线/\(relative)") + "/" + names.reversed().joined(separator: "/")
            if marked.contains(row.0) { skipped.append(path) } else if row.3 != Schema.Kind.passage { listed.append(path) }
        }
        return (listed, skipped)
    }
    /// 等到与全量枚举一致。
    /// - Parameter roots: 不写就是全部已添加的。
    func matches(_ roots: String..., file: String = #fileID, line: Int = #line) async throws -> Bool {
        await settled()
        let all = settings.roots.map(\.path), surveys = (roots.isEmpty ? all : roots).map { world.survey($0, settings.excludes, off: settings.offCacheGroups, added: all) }
        let expected = surveys.reduce(into: Set<String>()) { $0.formUnion($1.listed) }, caches = surveys.reduce(into: Set<String>()) { $0.formUnion($1.skipped) }
        var found: [String] = [], marked: [String] = []
        for _ in 0..<200 {
            (found, marked) = try rows()
            if Set(found) == expected, found.count == expected.count, marked.sorted() == caches.sorted() { return true }
            try await Task.sleep(for: .milliseconds(10))
            await settled()
        }
        Issue.record("多出 \(Set(found).subtracting(expected).sorted().prefix(8))，缺 \(expected.subtracting(found).sorted().prefix(8))，重复 \(found.count - Set(found).count)，略过的多出 \(Set(marked).subtracting(caches).sorted().prefix(8))，缺 \(caches.subtracting(marked).sorted().prefix(8))，\(index.roots.map(\.display))，\(index.failure.map { "\($0)" } ?? "没有出错")，监听 \(world.streamCount)",
                     sourceLocation: SourceLocation(fileID: file, filePath: file, line: line, column: 1))
        return false
    }
    func query(_ text: String, place: FileQuery.Place? = nil, onlyFolders: Bool = false, limit: Int = 200) async throws -> IndexAnswer {
        var query = FileQuery.parse(text)
        query.place = place; query.onlyFolders = onlyFolders
        return try await index.query(query, limit: limit)
    }
    func paths(_ text: String, place: FileQuery.Place? = nil, onlyFolders: Bool = false) async throws -> [String] { try await query(text, place: place, onlyFolders: onlyFolders).hits.map(\.path) }
}
