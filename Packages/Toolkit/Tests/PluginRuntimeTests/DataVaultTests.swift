import Contracts
import Foundation
import PluginRuntime
import Testing

@MainActor @Suite final class 组件数据 {
    let folder = FileManager.default.temporaryDirectory.appending(path: "vault-\(UUID().uuidString)")
    let vault: DataVault
    init() { vault = DataVault(root: folder.appending(path: "Data")) }
    deinit {
        // 有的用例把目录改成只读，先改回来才删得掉。
        _ = try? Process.run(URL(filePath: "/bin/chmod"), arguments: ["-R", "u+w", folder.path]).waitUntilExit()
        try? FileManager.default.removeItem(at: folder)
    }
    @discardableResult func write(_ id: ComponentID, _ name: String = "x", bytes: Int = 10) throws -> URL {
        let url = try vault.directory(for: id).appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
        return url
    }
    func allow(_ url: URL, _ mode: Int) throws { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path) }

    @Test func 清除只动本组件目录_另存的文件与别的组件不受影响() async throws {
        let exported = folder.appending(path: "另存.png")
        try write("a"); try write("a", "缓存/y", bytes: 5); try write("b")
        try Data(count: 3).write(to: exported)
        // 组件目录里若有指向外面的链接，只删链接本身。
        try FileManager.default.createSymbolicLink(at: try vault.directory(for: "a").appending(path: "link"), withDestinationURL: exported)
        #expect(await vault.bytes(of: "a") >= 15)
        #expect(await vault.bytes(of: "没有") == 0)
        try await vault.erase("a"); try await vault.erase("a")            // 没有数据时再清一次也无妨
        #expect(await vault.bytes(of: "a") == 0)
        #expect(await vault.bytes(of: "b") == 10)
        #expect(try Data(contentsOf: exported).count == 3)
    }

    @Test func 清不动时原数据原样保留() async throws {
        let file = try write("a"), root = folder.appending(path: "Data")
        try allow(root, 0o555)
        await #expect(throws: ActionError.failed(.file, "没有清除，原来的数据都还在")) { try await vault.erase("a") }
        #expect(FileManager.default.fileExists(atPath: file.path) && !FileManager.default.fileExists(atPath: root.appending(path: ".erasing").path))
        try allow(root, 0o755)
        try await vault.erase("a")
        #expect(await vault.bytes(of: "a") == 0)
    }

    @Test func 删到一半失败会如实报告_剩下的仍计入占用_可以再清() async throws {
        let locked = try write("a", "锁住/x").deletingLastPathComponent()
        try allow(locked, 0o555)
        await #expect(throws: ActionError.failed(.file, "数据没有清除干净，可以再清除一次")) { try await vault.erase("a") }
        #expect(await vault.bytes(of: "a") == 10)
        #expect(try FileManager.default.contentsOfDirectory(atPath: vault.directory(for: "a").path).isEmpty)   // 组件读不到残留
        let left = try #require(FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String]).first { $0.hasSuffix("锁住") }
        try allow(folder.appending(path: try #require(left)), 0o755)
        try await vault.erase("a")
        #expect(await vault.bytes(of: "a") == 0)
    }

    // MARK: 按类

    @discardableResult func put(_ id: ComponentID, _ kind: DataClass, _ name: String, bytes: Int) throws -> URL {
        let url = try vault.directory(for: id, kind: kind).appending(path: name)
        try Data(count: bytes).write(to: url)
        return url
    }
    func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test func 按类取目录_按需创建且只有本人能进() throws {
        for kind in DataClass.allCases { #expect(vault.existingDirectory(for: "a", kind: kind) == nil) }
        #expect(!exists(folder.appending(path: "Data")))   // 只问有没有，不留下目录
        let cache = try vault.directory(for: "a", kind: .cache)
        #expect(cache.path == folder.appending(path: "Data/a/cache").path)
        #expect(try mode(cache) == 0o700 && mode(cache.deletingLastPathComponent()) == 0o700)
        #expect(vault.existingDirectory(for: "a", kind: .cache)?.path == cache.path && vault.existingDirectory(for: "a", kind: .content) == nil)
        // 早先用默认权限建的，再取时收紧。
        try allow(cache, 0o755); _ = try vault.directory(for: "a", kind: .cache)
        #expect(try mode(cache) == 0o700)
        // 同名的文件不是目录。
        try write("b", "cache")
        #expect(vault.existingDirectory(for: "b", kind: .cache) == nil)
        #expect(throws: ActionError.failed(.file, "无法创建数据目录")) { try vault.directory(for: "b", kind: .cache) }
    }

    @Test func 按类量大小_没分类的旧组件都算内容() async throws {
        #expect(await vault.usage(of: "没有").isEmpty)
        try write("旧", bytes: 10); try write("旧", "缩略图/y", bytes: 5)
        #expect(await vault.usage(of: "旧") == [.content: 15])
        try put("a", .content, "x", bytes: 1); try put("a", .cache, "y", bytes: 20); try put("a", .recovery, "z", bytes: 300)
        #expect(await vault.usage(of: "a") == [.content: 1, .cache: 20, .recovery: 300])
        #expect(await vault.bytes(of: "a") == 321)
    }

    @Test func 量到一半取消就不再往下走() async throws {
        try put("a", .cache, "x", bytes: 10)
        let task = Task { withUnsafeCurrentTask { $0?.cancel() }; return await vault.usage(of: "a") }
        #expect(await task.value.isEmpty)
        #expect(await vault.usage(of: "a") == [.cache: 10])
    }

    @Test func 硬链接只计一次_记在清掉缓存后仍留着它的那一类() async throws {
        let files = FileManager.default
        let kept = try put("a", .content, "x", bytes: 100), segment = try put("a", .recovery, "z", bytes: 40), cache = try vault.directory(for: "a", kind: .cache)
        try files.linkItem(at: kept, to: kept.deletingLastPathComponent().appending(path: "x2"))
        try files.linkItem(at: kept, to: cache.appending(path: "x3"))
        try files.linkItem(at: segment, to: cache.appending(path: "z2"))
        try put("a", .cache, "只在缓存", bytes: 7)
        #expect(await vault.usage(of: "a") == [.content: 100, .cache: 7, .recovery: 40])
        try await vault.erase("a", kind: .cache)
        #expect(await vault.usage(of: "a") == [.content: 100, .recovery: 40])
    }

    @Test func 整个清除也不碰没录完的片段() async throws {
        let segment = try put("a", .recovery, "段落", bytes: 30)
        try Data("原样".utf8).write(to: segment)
        try write("a"); try put("a", .content, "x", bytes: 1); try put("a", .cache, "y", bytes: 2)
        try await vault.erase("a"); try await vault.erase("a")
        #expect(try Data(contentsOf: segment) == Data("原样".utf8))
        #expect(await vault.usage(of: "a") == [.recovery: 6])
        #expect(try FileManager.default.contentsOfDirectory(atPath: vault.directory(for: "a").path) == ["recovery"])
        await #expect(throws: ActionError.notAccepted) { try await vault.erase("a", kind: .recovery) }
        #expect(exists(segment))
    }

    @Test func 只清一类_其余原样() async throws {
        let old = try write("a"), content = try put("a", .content, "x", bytes: 1), cache = try put("a", .cache, "y", bytes: 2), segment = try put("a", .recovery, "z", bytes: 3)
        let other = try put("b", .cache, "y", bytes: 2)
        try await vault.erase("a", kind: .cache)
        #expect(!exists(cache) && exists(old) && exists(content) && exists(segment) && exists(other))
        try await vault.erase("a", kind: .content)
        #expect(!exists(old) && !exists(content) && exists(segment) && exists(other))
        try await vault.erase("没有", kind: .cache)   // 没有数据时清一次也无妨
        #expect(!exists(folder.appending(path: "Data/.erasing")))
    }

    @Test func 有一项移不动时已移走的放回去() async throws {
        // 锁定的文件移不动。内容先移走，轮到缓存时失败。
        let content = try put("a", .content, "x", bytes: 1), segment = try put("a", .recovery, "z", bytes: 3)
        let cache = try put("a", .cache, "y", bytes: 2).deletingLastPathComponent()
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: cache.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: cache.path) }
        await #expect(throws: ActionError.failed(.file, "没有清除，原来的数据都还在")) { try await vault.erase("a") }
        #expect(exists(content) && exists(segment) && exists(cache.appending(path: "y")))
        #expect(await vault.usage(of: "a") == [.content: 1, .cache: 2, .recovery: 3])
    }

    @Test func 按类清到一半失败_剩下的仍算在原来那一类_清别的类不顺手删它() async throws {
        let locked = try vault.directory(for: "a", kind: .cache).appending(path: "锁住")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try Data(count: 5).write(to: locked.appending(path: "y")); try allow(locked, 0o555)
        try put("a", .content, "z", bytes: 1)
        await #expect(throws: ActionError.failed(.file, "数据没有清除干净，可以再清除一次")) { try await vault.erase("a", kind: .cache) }
        #expect(vault.existingDirectory(for: "a", kind: .cache) == nil)   // 组件读不到残留
        #expect(await vault.usage(of: "a") == [.content: 1, .cache: 5])
        try await vault.erase("a", kind: .content)
        #expect(await vault.usage(of: "a") == [.cache: 5])
        let left = try #require(FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String]).first { $0.hasSuffix("锁住") }
        try allow(folder.appending(path: try #require(left)), 0o755)
        try await vault.erase("a", kind: .cache)
        #expect(await vault.usage(of: "a").isEmpty)
    }
}
