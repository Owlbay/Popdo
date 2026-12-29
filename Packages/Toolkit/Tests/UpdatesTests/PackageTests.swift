import CryptoKit
import Foundation
import Testing
@testable import Updates

@Suite struct 解开压缩包 {
    private let scratch: Scratch
    init() throws { scratch = try Scratch() }
    private func unpack(_ zip: Data) throws -> URL {
        let place = scratch.url.appending(path: UUID().uuidString), archive = place.appendingPathExtension("zip")
        try zip.write(to: archive)
        return try UpdateArchive.unpack(archive, into: place)
    }
    private static let folder = (name: "Popdo.app/", mode: 0o040755, body: "")
    private func rejects(_ entries: [(name: String, mode: Int, body: String)], _ comment: Comment) { #expect(throws: (any Error).self, comment) { try unpack(rawZip([Self.folder] + entries)) } }

    @Test func 系统打的包解得开_内容与权限一样() throws {
        let app = try unpack(FakeApp.good), files = FileManager.default
        #expect(try files.contentsOfDirectory(atPath: app.deletingLastPathComponent().path) == ["Popdo.app"])
        #expect(try files.subpathsOfDirectory(atPath: app.path).sorted() == ["Contents", "Contents/Info.plist", "Contents/MacOS", "Contents/MacOS/Popdo", "Contents/Resources", "Contents/Resources/字.txt", "Contents/_CodeSignature", "Contents/_CodeSignature/CodeResources"])
        #expect(files.isExecutableFile(atPath: app.path + "/Contents/MacOS/Popdo") && !files.isExecutableFile(atPath: app.path + "/Contents/Info.plist"))
        #expect(try String(contentsOf: app.appending(path: "Contents/Resources/字.txt"), encoding: .utf8) == String(repeating: "资源", count: 5000))
    }
    /// `ditto` 会给带扩展属性的文件另写一份 `._名字`，写到盘上签名就不对了。
    @Test func 扩展属性的附带文件不写到盘上() throws {
        let source = try FakeApp.make(in: scratch.url) { app in
            let value = Data("值".utf8), path = app.appending(path: "Contents/Resources/字.txt").path
            #expect(value.withUnsafeBytes { setxattr(path, "local.popdo.test", $0.baseAddress, $0.count, 0, 0) } == 0)
        }
        let zip = try FakeApp.zip(source)
        #expect(zip.range(of: Data("._字.txt".utf8)) != nil)
        let app = try unpack(zip)
        #expect(try !FileManager.default.subpathsOfDirectory(atPath: app.path).contains { $0.contains("._") })
        // 没有对应文件的不是附带文件，照样写出来，由签名去拦。
        #expect(FileManager.default.fileExists(atPath: try unpack(rawZip([Self.folder, ("Popdo.app/._x", 0o100644, "x")])).path + "/._x"))
    }
    @Test func 路径指到外面的不解() throws {
        for name in ["../x", "/Popdo.app/x", "Popdo.app/../x", "Popdo.app/a/../../../x", "Popdo.app/./x", "Popdo.app//x", "", "x", "Popdo.app.evil/x", "__MACOSX/x", "popdo.app/x", "Popdo.app/a\0b", "Popdo.app/.."] {
            #expect(throws: UpdateError.badArchive, "\(name)") { try unpack(rawZip([Self.folder, (name, 0o100644, "x")])) }
        }
        #expect(throws: UpdateError.badArchive) { try unpack(rawZip([Self.folder, ("Other.app/", 0o040755, "")])) }
        #expect(!FileManager.default.fileExists(atPath: scratch.url.appending(path: "x").path))
    }
    @Test func 指到外面的链接不收_里面的可以() throws {
        let link = 0o120755
        for target in ["/etc/hosts", "..", "../..", "../../x", "没有这个", "", "a/../../.."] { rejects([("Popdo.app/a/", 0o040755, ""), ("Popdo.app/l", link, target)], "\(target)") }
        // 写法上在里面，经过另一个链接就到了外面。
        rejects([("Popdo.app/p/q/", 0o040755, ""), ("Popdo.app/p/q/b", link, "../.."), ("Popdo.app/a", link, "p/q/b/..")], "经过别的链接")
        rejects([("Popdo.app/a", link, "b"), ("Popdo.app/b", link, "a")], "绕圈")
        let app = try unpack(rawZip([Self.folder, ("Popdo.app/a/x", 0o100644, "内容"), ("Popdo.app/l", link, "a/x")]))
        #expect(try String(contentsOf: app.appending(path: "l"), encoding: .utf8) == "内容")
    }
    @Test func 不能顺着链接写到外面() throws {
        let outside = scratch.url.appending(path: "外面")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        for target in [outside.path, "../../外面"] {
            rejects([("Popdo.app/l", 0o120755, target), ("Popdo.app/l/x", 0o100644, "坏的")], "\(target)")
            rejects([("Popdo.app/l/x", 0o100644, "坏的"), ("Popdo.app/l", 0o120755, target)], "\(target)")
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
    }
    @Test func 重名_设备与读不懂的不解() throws {
        rejects([("Popdo.app/x", 0o100644, "一"), ("Popdo.app/x", 0o100644, "二")], "重名")
        rejects([("Popdo.app/x", 0o020644, "")], "设备")
        rejects([("Popdo.app", 0o100644, "x")], "应用本身是个文件")
        let good = FakeApp.good
        for bad in [Data(), Data("PK".utf8), Data(count: 5000), good.dropLast(), good.dropFirst(), good + Data([0]), good.prefix(good.count / 2)] { #expect(throws: UpdateError.badArchive) { try unpack(Data(bad)) } }
    }
    /// 逐处改坏目录：可以解不开，不能崩，也不能写到外面。
    @Test func 改坏的目录不会读越界() throws {
        let good = rawZip([Self.folder, ("Popdo.app/a", 0o100644, "内容"), ("Popdo.app/l", 0o120755, "a")])
        for index in good.indices { for value in [0, 0x7F, 0xFF] as [UInt8] { var bad = good; bad[index] = value; _ = try? unpack(bad) } }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.url.path).allSatisfy { UUID(uuidString: $0.replacingOccurrences(of: ".zip", with: "")) != nil })
    }
    @Test func 压缩包带隔离标记_解出来的也带() throws {
        let archive = scratch.url.appending(path: "a.zip"), mark = Data("0083;00000000;Popdo;".utf8)
        try FakeApp.good.write(to: archive)
        #expect(UpdateArchive.quarantine(of: try UpdateArchive.unpack(archive, into: scratch.url.appending(path: "无"))) == UpdateArchive.quarantine(of: archive))
        #expect(mark.withUnsafeBytes { setxattr(archive.path, UpdateArchive.quarantineName, $0.baseAddress, $0.count, 0, 0) } == 0)
        let app = try UpdateArchive.unpack(archive, into: scratch.url.appending(path: "有"))
        for path in ["", "Contents/MacOS/Popdo", "Contents/Info.plist"] { #expect(UpdateArchive.quarantine(of: app.appending(path: path)) != nil, "\(path)") }
    }
}

@Suite struct 核对应用包 {
    private let scratch: Scratch
    init() throws { scratch = try Scratch() }
    private func manifest(_ version: String = "0.3.0", build: Int = 3) throws -> UpdateManifest {
        UpdateManifest(version: try #require(AppVersion(version)), build: build, minimumSystem: try #require(SystemVersion("15.0")), size: 1, sha256: SHA256.hash(data: Data()))
    }

    @Test func 对得上的通过_改了名也认() async throws {
        let app = try FakeApp.make(in: scratch.url), moved = scratch.url.appending(path: ".Popdo-new")
        try await manifest().verifyPackage(at: app)
        try FileManager.default.moveItem(at: app, to: moved)
        try await manifest().verifyPackage(at: moved)
    }
    /// 占着协作线程验签，个数一到核数就全部卡死，那时 `Task.sleep` 和测试的时限也不会再醒。所以用一条系统线程看着，卡住就让进程报错退出。
    @Test func 同时验的比核数多也都验得完() async throws {
        let app = try FakeApp.make(in: scratch.url), manifest = try manifest(), finished = DispatchSemaphore(value: 0)
        Thread.detachNewThread { if finished.wait(timeout: .now() + 20) == .timedOut { fatalError("验签占满了协作线程，全部卡死") } }
        defer { finished.signal() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<ProcessInfo.processInfo.activeProcessorCount * 2 { group.addTask { try await manifest.verifyPackage(at: app) } }
            try await group.waitForAll()
        }
    }
    @Test func 标识_版本_构建号_架构不对的拒绝() async throws {
        let app = try FakeApp.make(in: scratch.url)
        await #expect(throws: UpdateError.wrongPackage) { try await manifest("0.3.1").verifyPackage(at: app) }
        await #expect(throws: UpdateError.wrongPackage) { try await manifest(build: 4).verifyPackage(at: app) }
        let other = try Scratch(), intel = try Scratch()
        await #expect(throws: UpdateError.wrongPackage) { try await manifest().verifyPackage(at: FakeApp.make(in: other.url, identifier: "local.popdo.other")) }
        let thin = try FakeApp.make(in: intel.url) { app in
            let program = app.path + "/Contents/MacOS/Popdo"
            try #require(try tool("/usr/bin/lipo", program, "-thin", "x86_64", "-output", program) == 0)
        }
        await #expect(throws: UpdateError.wrongPackage) { try await manifest().verifyPackage(at: thin) }
        await #expect(throws: UpdateError.wrongPackage) { try await manifest().verifyPackage(at: scratch.url.appending(path: "没有")) }
        let link = scratch.url.appending(path: "链接.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        await #expect(throws: UpdateError.wrongPackage) { try await manifest().verifyPackage(at: link) }
    }
    @Test func 签名不完整的拒绝() async throws {
        let changes: [(String, (URL) throws -> Void)] = [
            ("改资源", { try Data("改了".utf8).write(to: $0.appending(path: "Contents/Resources/字.txt")) }),
            ("多一个", { try Data().write(to: $0.appending(path: "Contents/Resources/多.txt")) }),
            ("少一个", { try FileManager.default.removeItem(at: $0.appending(path: "Contents/Resources/字.txt")) }),
            ("包的根上多一个", { try Data().write(to: $0.appending(path: "多.txt")) }),
            ("没有清单", { try FileManager.default.removeItem(at: $0.appending(path: "Contents/_CodeSignature")) }),
            ("改程序", { app in
                let program = app.appending(path: "Contents/MacOS/Popdo")
                var bytes = try Data(contentsOf: program)
                let slice = bytes.count - 60_000 > 0 ? bytes.count - 60_000 : bytes.count / 2
                for index in stride(from: slice, to: bytes.count, by: 512) { bytes[index] ^= 0xFF }
                try bytes.write(to: program)
            }),
        ]
        for (name, change) in changes {
            let place = try Scratch(), app = try FakeApp.make(in: place.url)
            try await manifest().verifyPackage(at: app)
            try change(app)
            await #expect(throws: UpdateError.brokenCode, "\(name)") { try await manifest().verifyPackage(at: app) }
        }
        let bare = try Scratch()
        await #expect(throws: UpdateError.brokenCode) { try await manifest().verifyPackage(at: FakeApp.make(in: bare.url, signs: false)) }
    }
}
