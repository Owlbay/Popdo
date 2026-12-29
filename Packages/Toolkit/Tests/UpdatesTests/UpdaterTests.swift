import Foundation
import Synchronization
import Testing
@testable import Updates

@Suite(.timeLimit(.minutes(2))) struct 下载与核对 {
    private func rejects(_ expected: UpdateError, _ release: FakeRelease, updater: Updater? = nil, asksArchive: Bool, _ comment: Comment) async throws {
        let updater = try updater ?? release.updater(), found = try #require(try await updater.newest())
        await #expect(throws: expected, comment) { try await updater.download(found) { _ in } }
        #expect(release.scratch.leftovers.isEmpty, comment)
        #expect(release.transport.asked.contains(release.archive) == asksArchive, comment)
    }

    @Test func 全都对就解开放好_进度只增不减() async throws {
        let release = try FakeRelease(), updater = try release.updater(), found = try #require(try await updater.newest())
        let seen = Mutex<[Int]>([])
        let staged = try await updater.download(found) { percent in seen.withLock { $0.append(percent) } }
        #expect(staged.version == release.version && staged.app.lastPathComponent == "Popdo.app" && staged.app.path.hasPrefix(release.scratch.url.path))
        #expect(!release.scratch.leftovers.contains { $0.hasSuffix(".zip") })   // 压缩包用完就删
        let percents = seen.withLock { $0 }
        #expect(percents == percents.sorted() && Set(percents).count == percents.count && percents.last == 100)
        try await updater.verify(staged)
        try Data("改了".utf8).write(to: staged.app.appending(path: "Contents/Resources/字.txt"))
        await #expect(throws: UpdateError.brokenCode) { try await updater.verify(staged) }
    }
    /// 标识、版本、构建号都照抄，签名也完整，但不是下载的那一份。
    @Test func 换成另一份同版本的包认得出_拷走的认得() async throws {
        let release = try FakeRelease(), updater = try release.updater(), staged = try await updater.download(#require(try await updater.newest())) { _ in }
        let copy = release.scratch.url.appending(path: "拷走的.app"), other = try Scratch()
        try FileManager.default.copyItem(at: staged.app, to: copy)
        try await staged.verify(at: copy)
        let fake = try FakeApp.make(in: other.url) { try Data("别的内容".utf8).write(to: $0.appending(path: "Contents/Resources/字.txt")) }
        try await staged.manifest.verifyPackage(at: fake)
        await #expect(throws: UpdateError.wrongPackage) { try await staged.verify(at: fake) }
        try FileManager.default.removeItem(at: staged.app)
        try FileManager.default.moveItem(at: fake, to: staged.app)
        await #expect(throws: UpdateError.wrongPackage) { try await updater.verify(staged) }
    }
    @Test func 压缩包改一个字节_大小不符() async throws {
        let zip = FakeApp.good
        for index in [0, zip.count / 2, zip.count - 1] {
            var changed = zip
            changed[index] ^= 1
            let release = try FakeRelease()
            try release.publish(zip, served: changed)
            try await rejects(.wrongArchive, release, asksArchive: true, "第 \(index) 字节")
        }
        for (served, expected) in [(zip.dropLast(), UpdateError.wrongArchive), (zip + Data([0]), .tooLarge), (Data(), .wrongArchive)] {
            let release = try FakeRelease()
            try release.publish(zip, served: Data(served))
            try await rejects(expected, release, asksArchive: true, "\(served.count) 字节")
        }
    }
    @Test func 签名与清单不对的不去下载压缩包() async throws {
        let good = FakeApp.good, forged = try FakeRelease(), unsigned = try FakeRelease(), long = try FakeRelease(), wrong = try FakeRelease(), low = try FakeRelease(), new = try FakeRelease()
        forged.transport[forged.signature] = .data(try UpdateManifest.signature(for: Data("别的".utf8), with: forged.secret))
        try await rejects(.badSignature, forged, asksArchive: false, "签名不对")
        unsigned.transport[unsigned.signature] = nil
        try await rejects(.status(404), unsigned, asksArchive: false, "没有签名")
        long.transport[long.manifest] = .data(Data(count: Updater.manifestLimit + 1))
        try await rejects(.tooLarge, long, asksArchive: false, "清单太长")
        try wrong.publish(good, version: "0.4.0")
        try await rejects(.wrongRelease, wrong, asksArchive: false, "版本与标签不符")
        try low.publish(good, build: 2)
        try await rejects(.notNewer, low, asksArchive: false, "构建号不升")
        try new.publish(good, system: "27.0")
        try await rejects(.systemTooOld(needs: #require(SystemVersion("27.0"))), new, asksArchive: false, "系统太旧")
    }
    @Test func 包里的东西不对() async throws {
        let scratch = try Scratch(), other = try Scratch()
        try await rejects(.wrongPackage, FakeRelease(zip: FakeApp.zip(FakeApp.make(in: scratch.url, version: "0.2.9"))), asksArchive: true, "包里是另一个版本")
        let app = try FakeApp.make(in: other.url)
        try Data("改了".utf8).write(to: app.appending(path: "Contents/Resources/字.txt"))
        try await rejects(.brokenCode, FakeRelease(zip: FakeApp.zip(app)), asksArchive: true, "签名不完整")
        try await rejects(.badArchive, FakeRelease(zip: Data("不是压缩包".utf8)), asksArchive: true, "不是压缩包")
        try await rejects(.badArchive, FakeRelease(zip: rawZip([("Popdo.app/", 0o040755, ""), ("../x", 0o100644, "x")])), asksArchive: true, "路径穿越")
    }
    @Test func 磁盘不够() async throws {
        let release = try FakeRelease(), needs = FakeApp.good.count * 4
        try await rejects(.diskFull(needs: needs), release, updater: release.updater { needs - 1 }, asksArchive: false, "先看够不够")
        #expect(try await release.updater { needs }.download(#require(try await release.updater().newest())) { _ in }.version == release.version)
        let half = try FakeRelease()
        half.transport[half.archive] = .error(CocoaError(.fileWriteOutOfSpace))
        try await rejects(.diskFull(needs: needs), half, asksArchive: true, "写到一半满了")
        #expect(Updater.isDiskFull(CocoaError(.fileWriteUnknown, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC)])) && !Updater.isDiskFull(CocoaError(.fileWriteNoPermission)))
    }
    @Test func 没有公钥只读列表_不下载() async throws {
        let release = try FakeRelease(), updater = try release.updater(hasKey: false), found = try #require(try await updater.newest())
        await #expect(throws: UpdateError.badSignature) { try await updater.download(found) { _ in } }
        #expect(release.transport.asked == [FakeRelease.list] && release.scratch.leftovers.isEmpty)
    }

    /// 停在收清单、收签名、收压缩包时取消。
    @Test func 收到一半取消_不留文件() async throws {
        for name in ["清单", "签名", "压缩包"] {
            let release = try FakeRelease(), updater = try release.updater(), found = try #require(try await updater.newest())
            let place = name == "清单" ? release.manifest : name == "签名" ? release.signature : release.archive
            release.transport[place] = .hang
            let task = Task { try await updater.download(found) { _ in } }
            #expect(await waits { release.transport.asked.contains(place) })
            task.cancel()
            await #expect(throws: CancellationError.self, "\(name)") { try await task.value }
            #expect(release.scratch.leftovers.isEmpty, "\(name)")
        }
    }
    @Test func 收完马上取消_不解开也不留文件() async throws {
        let release = try FakeRelease(), updater = try release.updater(), found = try #require(try await updater.newest())
        let task = Task { try await updater.download(found) { if $0 == 100 { withUnsafeCurrentTask { $0?.cancel() } } } }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(release.scratch.leftovers.isEmpty)
    }
    /// 解开与核对中间没有可以停的地方，换许多个时刻取消。
    @Test func 随便什么时候取消_要么没有文件要么是完整的一份() async throws {
        let release = try FakeRelease(), updater = try release.updater(), found = try #require(try await updater.newest())
        let clock = ContinuousClock()
        let whole = try await clock.measure { updater.discard(try await updater.download(found) { _ in }) }
        var cancelled = 0
        for step in 0..<24 {
            let task = Task { try await updater.download(found) { _ in } }
            try await Task.sleep(for: whole * step / 20)
            task.cancel()
            do { let staged = try await task.value; try await updater.verify(staged); try FileManager.default.removeItem(at: staged.folder) } catch is CancellationError { cancelled += 1 }
            #expect(await waits { release.scratch.leftovers.isEmpty }, "第 \(step) 次")
        }
        #expect(cancelled > 0)
    }
    @Test func 启动时清掉剩下的_不碰别的() async throws {
        let release = try FakeRelease(), updater = try release.updater(), root = release.scratch.url
        updater.clearLeftovers()   // 目录还没有
        for path in ["Updates/旧的/package", "别的"] { try FileManager.default.createDirectory(at: root.appending(path: path), withIntermediateDirectories: true) }
        updater.clearLeftovers()
        #expect(await waits { release.scratch.leftovers.isEmpty })
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "别的").path))
    }
}
