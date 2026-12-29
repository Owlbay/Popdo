@testable import CaptureShelf
import Contracts
import CoreGraphics
import Foundation
import ImageIO
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 临时文件 {
    @Test func 要用时才写_一张图一个_再要给同一个() async throws {
        let rig = try Rig(), item = try await rig.add()
        await rig.settle()
        #expect(rig.isClean)
        async let one = rig.shelf.file(for: item), two = rig.shelf.file(for: item)
        let (first, second) = try await (one, two), third = try await rig.shelf.file(for: item)
        #expect(first == second && second == third && rig.files.count == 1 && first.lastPathComponent == item.fileName + ".png")
        let folder = first.deletingLastPathComponent()
        #expect(try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int == 0o700)
        let source = try #require(CGImageSourceCreateWithURL(first as CFURL, nil)), picture = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.png" && picture.width == 200 && picture.height == 100)
        // 用户在外面清掉了：图还在内存里，再写一份。
        try FileManager.default.removeItem(at: folder)
        let fourth = try await rig.shelf.file(for: item)
        #expect(FileManager.default.fileExists(atPath: fourth.path) && rig.files.count == 1)
    }
    @Test func 还没编完就要_等它编完() async throws {
        let rig = try Rig(), item = try await rig.add(1600, 1200)
        let file = try await rig.shelf.file(for: item)
        #expect(FileManager.default.fileExists(atPath: file.path) && item.png != nil)
    }

    @Test func 移出十分钟后删_只用一个延时任务_没写过的不等() async throws {
        let rig = try Rig { $0.timeout = .never }
        let items = [try await rig.add(), try await rig.add(), try await rig.add()]
        let first = try await rig.shelf.file(for: items[0]), second = try await rig.shelf.file(for: items[1])
        rig.shelf.remove(items[2])
        #expect(rig.time.pending.isEmpty)
        rig.shelf.remove(items[0])
        rig.time.advance(.seconds(60))
        rig.shelf.remove(items[1])
        #expect(rig.time.pending == [.seconds(540)] && rig.files.count == 2 && rig.entries.isEmpty)
        rig.time.advance(.seconds(539))
        #expect(FileManager.default.fileExists(atPath: first.path))
        rig.time.advance(.seconds(1))
        #expect(!FileManager.default.fileExists(atPath: first.path) && FileManager.default.fileExists(atPath: second.path) && rig.time.pending == [.seconds(60)])
        rig.time.advance(.seconds(60))
        #expect(rig.isClean && rig.time.pending.isEmpty)
    }
    @Test func 移出的图不再给文件和像素() async throws {
        let rig = try Rig(), item = try await rig.add()
        rig.shelf.remove(item)
        await #expect(throws: ActionError.stale) { try await rig.shelf.file(for: item) }
        await #expect(throws: ActionError.stale) { try await rig.shelf.image(of: item) }
        #expect(rig.isClean)
    }

    @Test func 没编完就移出_放掉像素_后面的接着编() async throws {
        let rig = try Rig(), first = try await rig.add(2400, 1600)   // 够大，此时多半还在编；机器太慢、已经编完的，下面照样成立
        rig.shelf.remove(first)
        #expect(first.image == nil && first.thumbnail == nil && rig.bench.ledger.entries(of: Rig.id).allSatisfy { $0.bytes == 0 })
        let second = try await rig.add()
        await rig.settle()
        #expect(first.png == nil && second.png != nil && rig.entries.count == 2)
    }
    @Test func 写到一半移出_不留文件() async throws {
        let rig = try Rig(), item = try await rig.add(2400, 1600)
        await rig.settle()
        let shelf = rig.shelf, asked = Task { try? await shelf.file(for: item) }
        await Task.yield()
        shelf.remove(item)
        #expect(await asked.value == nil)
        #expect(await eventually { rig.entries.isEmpty } && rig.isClean && rig.time.pending.isEmpty)
    }

    @Test func 关掉后目录空_账上为零_没有监听与任务() async throws {
        let rig = try Rig(), kept = try await rig.add(), gone = try await rig.add()
        _ = try await rig.shelf.file(for: kept); _ = try await rig.shelf.file(for: gone)
        rig.shelf.remove(gone)
        #expect(rig.files.count == 2)
        try await rig.bench.runtime.disable([Rig.id])
        #expect(rig.isClean && rig.entries.isEmpty && rig.bench.events.observerCount == 0 && rig.time.pending.isEmpty && rig.view == nil)
        #expect(rig.bench.instance(ShelfComponent.self) == nil && rig.bench.failures.isEmpty)
    }
    @Test func 正在编码和写文件时关掉_不留半份() async throws {
        let rig = try Rig()
        let item = try await rig.add(2400, 1600); try await rig.add(2400, 1600)
        let shelf = rig.shelf, asked = Task { try? await shelf.file(for: item) }
        await Task.yield()
        try await rig.bench.runtime.disable([Rig.id])
        #expect(rig.isClean && rig.entries.isEmpty && rig.shelf.items.isEmpty)
        #expect(await asked.value == nil)
        #expect(rig.isClean && rig.entries.isEmpty)
    }
    @Test func 没有数据目录时给不出文件_别的照常() async throws {
        let rig = try Rig(without: [Capability.dataFolder.id]), item = try await rig.add()
        await rig.settle()
        #expect(!rig.shelf.canMakeFiles && rig.isOpen)
        await #expect(throws: ActionError.missing(Capability.dataFolder.id)) { try await rig.shelf.file(for: item) }
        let image = try await rig.shelf.image(of: item)
        #expect(image.width == 200); image.release()
    }

    @Test func 上次留下的才去清_不碰这次写的() async throws {
        let rig = try Rig(), folders = rig.fakes.folders
        let probe = ResumeProbe(preferences: rig.fakes.vault.preferences(Rig.id, version: 1)) { folders.existing($0, of: Rig.id) }
        #expect(!ShelfComponent.wantsResume(probe))
        let cache = try folders.make(.cache, for: Rig.id), old = cache.appending(path: UUID().uuidString)
        #expect(!ShelfComponent.wantsResume(probe))
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: false)
        try Data("旧".utf8).write(to: old.appending(path: "截图.png"))
        #expect(ShelfComponent.wantsResume(probe))
        let items = [try await rig.add(), try await rig.add()]
        let file = try await rig.shelf.file(for: items[0]), leaving = try await rig.shelf.file(for: items[1])
        rig.shelf.remove(items[1])
        try await rig.bench.run(ShelfComponent.sweep, from: .resume)
        #expect(!FileManager.default.fileExists(atPath: old.path) && Set(rig.files.map(\.lastPathComponent)) == [file.lastPathComponent, leaving.lastPathComponent])
    }
}
