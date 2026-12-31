import Contracts
import Darwin
import Foundation
import SearchCommon
@testable import SearchIndex
import Testing
import ToolkitTestSupport

/// 三个端口的正式实现，只在自己建的临时目录上跑。
@MainActor @Suite(.serialized) final class 真实的磁盘与事件 {
    let folder: URL, root: String
    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "SearchIndex-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        root = SystemVolumes().locate(folder.path).map { $0.volume.path(of: $0.relative) }!
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func write(_ path: String, _ text: String = "内容") throws {
        let file = URL(filePath: root + "/" + path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    @Test func 位置写成卷加相对路径_两边换得回来() throws {
        let volumes = SystemVolumes(), (volume, relative) = try #require(volumes.locate(root))
        #expect(volume.path == "/" && volume.isLocal && volume.hasStableIDs && UUID(uuidString: volume.key) != nil)
        #expect(!relative.hasPrefix("/") && root == "/" + relative && volumes.find(volume.key) == volume)
        #expect(volumes.locate("/")?.relative == "" && volumes.locate("/")?.volume.path == "/")
        #expect(volumes.locate(root + "/没有") == nil && volumes.find("没有这块盘") == nil)
        // 从链接进来的，记它真正的位置。
        try write("真的/文件.txt")
        try FileManager.default.createSymbolicLink(atPath: root + "/链接", withDestinationPath: root + "/真的")
        #expect(volumes.locate(root + "/链接")?.relative == relative + "/真的")
    }
    @Test func 列目录只看属性_链接不跟_读不了的分得清() throws {
        let disk = SystemFileTree()
        try write("甲/一.txt", "12345"); try write("甲/.藏/二.txt"); try write("锁着/三.txt")
        try FileManager.default.createSymbolicLink(atPath: root + "/甲/链接", withDestinationPath: root)
        chflags(root + "/甲/一.txt", UInt32(UF_HIDDEN))
        guard case .items(let items) = disk.list(root + "/甲") else { Issue.record("列不出来"); return }
        #expect(Set(items.map(\.name)) == ["一.txt", ".藏", "链接"])
        let file = try #require(items.first { $0.name == "一.txt" })
        #expect(file.size == 5 && file.kind == .file && file.isHidden && !file.isPlaceholder && file.inode > 0 && disk.look(root + "/甲/一.txt") == .found(file))
        #expect(items.first { $0.name == "链接" }?.kind == .link && items.first { $0.name == ".藏" }?.kind == .folder)
        chmod(root + "/锁着", 0)
        defer { chmod(root + "/锁着", 0o755) }
        #expect(disk.list(root + "/锁着") == .denied && !disk.canEnter(root + "/锁着") && disk.look(root + "/锁着/三.txt") == .denied)
        #expect(disk.obstacle(root + "/锁着") == .forbidden && disk.obstacle(root + "/甲") == nil && disk.obstacle(root + "/没有") == .failed)
        #expect(disk.list(root + "/没有") == .missing && disk.look(root + "/没有") == .missing && disk.list(root + "/甲/一.txt") == .missing)
    }
    @Test func 系统事件从上次听到的地方接着来_里外的改动一条不漏() async throws {
        let feed = SystemChangeFeed(), (volume, relative) = try #require(SystemVolumes().locate(root)), start = feed.position(of: volume)
        #expect(start.history != nil && start.current > 0)
        try write("先前/一.txt")
        var seen: Set<String> = [], last: UInt64 = 0
        for await batch in feed.watch(relative, on: volume, after: start.current) {
            seen.formUnion(batch.events.map(\.path)); last = max(last, batch.last)
            if seen.contains(relative + "/先前/一.txt") { break }
        }
        #expect(last >= start.current && !seen.contains { $0.hasPrefix("/") })
    }
    /// 规则刚改、或目录暂停着时，库里还有排除了的旧行。
    @Test func 工具只读查询_排除的不占名额_单独添加过的照收() async throws {
        let bench = IndexBench(), index = DirectoryIndex(context: bench.bench.capabilities.context(for: bench.owner, manifest: Holder.manifest))
        for number in 0..<30 { try write("旧/报告\(number).txt") }
        try write("旧/单独/报告甲.txt"); try write("旧/单独/不要/报告乙.txt"); try write("留着/名称长得多的一份报告.txt")
        let (volume, relative) = try #require(SystemVolumes().locate(root))
        func record(_ path: String) -> RootRecord { RootRecord(title: "临时", path: root + path, volume: volume.key, relative: relative + path) }
        bench.settings.roots = [record("")]
        index.apply(bench.settings)
        #expect(await bench.until { index.isIdle && index.roots.first?.display == .current })
        func names(_ tool: ReadOnlyIndex, _ limit: Int) async throws -> (Set<String>, Bool) {
            let answer = try await tool.search(FileQuery(words: ["报告"]), limit: limit)
            return (Set(answer.hits.map { String($0.path.dropFirst(root.count + 1)) }), answer.truncated)
        }
        let outer = try ReadOnlyIndex(folder: bench.folder, records: bench.settings.roots, excluding: [root + "/旧"])
        #expect(try await names(outer, 5) == (["留着/名称长得多的一份报告.txt"], false))
        #expect(try outer.fileID(at: root + "/旧/报告1.txt") == nil && outer.fileID(at: root + "/旧/单独/报告甲.txt") == nil && outer.fileID(at: root + "/留着/名称长得多的一份报告.txt") != nil)

        // 自己添加的目录不受套着它的规则约束，它里面的照旧排除。
        bench.settings.roots.append(record("/旧/单独"))
        index.apply(bench.settings)
        #expect(await bench.until { index.isIdle && index.roots.allSatisfy { $0.display == .current } })
        let both = try ReadOnlyIndex(folder: bench.folder, records: bench.settings.roots, excluding: [root + "/旧", root + "/旧/单独/不要"])
        #expect(try await names(both, 5) == (["留着/名称长得多的一份报告.txt", "旧/单独/报告甲.txt"], false))
        #expect(try both.fileID(at: root + "/旧/单独/报告甲.txt") != nil && both.fileID(at: root + "/旧/单独/不要/报告乙.txt") == nil && both.fileID(at: root + "/旧/报告1.txt") == nil)
        await index.shutdown()
    }
    @Test func 真的文件系统上_新建改名移动删除都在两秒内可见_关着时的改动也补得上() async throws {
        let bench = IndexBench()
        var index = DirectoryIndex(context: bench.bench.capabilities.context(for: bench.owner, manifest: Holder.manifest))
        try write("合同/甲.txt"); try write("合同/旧/乙.txt"); try write("node_modules/丙.txt")
        let (volume, relative) = try #require(SystemVolumes().locate(root))
        bench.settings.roots = [RootRecord(title: "临时", path: root, volume: volume.key, relative: relative)]
        index.apply(bench.settings)
        func names(_ word: String) async -> [String] {
            ((try? await index.query(FileQuery(words: [word]), limit: 100))?.hits ?? []).map { String($0.path.dropFirst(root.count + 1)) }.sorted()
        }
        func wait(_ word: String, _ expected: [String]) async -> Duration {
            let clock = ContinuousClock(), start = clock.now
            while await names(word) != expected { if clock.now - start > .seconds(20) { return .seconds(99) }; try? await Task.sleep(for: .milliseconds(10)) }
            return clock.now - start
        }
        #expect(await wait("txt", ["合同/旧/乙.txt", "合同/甲.txt"]) < .seconds(20))
        #expect(await bench.until { index.isIdle })
        // 2 秒是规格对用户电脑的要求。CI 的虚拟机忙时系统事件自己就会迟到，在那里只拦一直看不到的。
        let limit: Duration = ProcessInfo.processInfo.environment["CI"] == nil ? .seconds(2) : .seconds(10)
        try write("合同/丁.txt")
        #expect(await wait("丁", ["合同/丁.txt"]) < limit)
        try FileManager.default.moveItem(atPath: root + "/合同/甲.txt", toPath: root + "/合同/改了名.txt")
        #expect(await wait("改了名", ["合同/改了名.txt"]) < limit)
        #expect(await names("甲").isEmpty)
        try FileManager.default.moveItem(atPath: root + "/合同/旧", toPath: root + "/搬走")
        #expect(await wait("乙", ["搬走/乙.txt"]) < limit)
        try FileManager.default.removeItem(atPath: root + "/搬走")
        #expect(await wait("乙", []) < limit)
        await index.shutdown()
        #expect(bench.held.isEmpty)
        try write("合同/关着时.txt"); try FileManager.default.removeItem(atPath: root + "/合同/丁.txt")
        index = DirectoryIndex(context: bench.bench.capabilities.context(for: bench.owner, manifest: Holder.manifest))
        index.apply(bench.settings)
        #expect(await wait("关着时", ["合同/关着时.txt"]) < .seconds(20))
        #expect(await wait("丁", []) < .seconds(5))
        chmod(root, 0)
        #expect(await names("改了名").isEmpty)
        chmod(root, 0o755)
        await index.shutdown()
        #expect(bench.held.isEmpty)
    }
    @Test func 关掉一个文件夹的读权限_报出的是它_恢复后重看就消失() async throws {
        let bench = IndexBench(), index = DirectoryIndex(context: bench.bench.capabilities.context(for: bench.owner, manifest: Holder.manifest))
        try write("合同/甲.txt"); try write("锁着/乙.txt")
        chmod(root + "/锁着", 0)
        defer { chmod(root + "/锁着", 0o755) }
        let (volume, relative) = try #require(SystemVolumes().locate(root))
        bench.settings.roots = [RootRecord(title: "临时", path: root, volume: volume.key, relative: relative)]
        index.apply(bench.settings)
        #expect(await bench.until { index.roots[0].display == .unreadable })
        #expect(index.roots[0].unreadable == .init(count: 1, folders: [.init(path: root + "/锁着", reason: .forbidden)]))
        chmod(root + "/锁着", 0o755)
        index.apply(bench.settings)
        #expect(await bench.until { index.isIdle && index.roots[0].display == .current })
        let hits = try await index.query(FileQuery(words: ["乙"]), limit: 9).hits
        #expect(index.roots[0].unreadable == nil && hits.map(\.path) == [root + "/锁着/乙.txt"])
        await index.shutdown()
        #expect(bench.held.isEmpty)
    }
    /// 自己改、上一级改，各在开着与关着时。
    @Test(arguments: [true, false]) func 只改了大小写的目录_之后的改动照样跟得上_重启也是(isParent: Bool) async throws {
        let isStrict = try URL(filePath: root).resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames
        if isStrict == true { return }
        let bench = IndexBench()
        func make() -> DirectoryIndex { DirectoryIndex(context: bench.bench.capabilities.context(for: bench.owner, manifest: Holder.manifest)) }
        try write("area/work/one.txt")
        let (volume, relative) = try #require(SystemVolumes().locate(root + "/area/work"))
        bench.settings.roots = [RootRecord(title: "临时", path: root + "/area/work", volume: volume.key, relative: relative)]
        var index = make()
        index.apply(bench.settings)
        func wait(_ word: String, _ path: String) async -> Bool {
            for _ in 0..<500 {
                if let hits = try? await index.query(FileQuery(words: [word]), limit: 9).hits, hits.map(\.path) == [root + "/" + path] { return true }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return false
        }
        #expect(await wait("one", "area/work/one.txt"))
        #expect(await bench.until { index.isIdle })
        let (from, to) = isParent ? ("area", "Area") : ("area/work", "area/Work"), now = isParent ? "Area/work" : "area/Work"
        #expect(rename(root + "/" + from, root + "/" + to) == 0)
        try write(now + "/two.txt")
        #expect(await wait("two", now + "/two.txt"))
        #expect(await bench.until { index.isIdle && index.roots[0].path == root + "/" + now && index.roots[0].isWatched })
        try write(now + "/three.txt")
        #expect(await wait("three", now + "/three.txt"))
        await index.shutdown()
        #expect(rename(root + "/" + to, root + "/" + from) == 0)
        try write("area/work/four.txt")
        index = make(); index.apply(bench.settings)
        #expect(await wait("four", "area/work/four.txt"))
        #expect(await bench.until { index.isIdle })
        try write("area/work/five.txt")
        #expect(await wait("five", "area/work/five.txt"))
        await index.shutdown()
        #expect(bench.held.isEmpty)
    }
}
