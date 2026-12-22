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
}
