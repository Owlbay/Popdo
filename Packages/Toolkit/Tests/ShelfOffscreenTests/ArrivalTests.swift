@testable import CaptureShelf
import Contracts
import CoreGraphics
import Foundation
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 上架 {
    @Test func 清单照规格() throws {
        let manifest = ShelfComponent.manifest, add = try #require(manifest.actions.first { $0.id == ShelfComponent.add })
        #expect(manifest.id == Rig.id && manifest.title == "拖放架" && manifest.symbol == "tray" && !manifest.enabledByDefault && manifest.permissions.isEmpty && manifest.settingsVersion == 1)
        #expect(manifest.data == [DataDeclaration(kind: .cache, title: "拖出时的临时图片")] && manifest.resume == ShelfComponent.sweep)
        #expect(add.accepts == [.image] && add.entries == [.captured, .selectionToolbar, .editorToolbar, .pinMenu, .resultPanel, .intake])
        #expect(!add.replacesSource && add.effects.isEmpty && add.placement == .init(.primary, 75) && add.failureTitle == "没有放上拖放架")
        for id in [ShelfComponent.toggle, ShelfComponent.focus, ShelfComponent.clear] {
            let action = try #require(manifest.actions.first { $0.id == id })
            #expect(action.role == .whileLive && action.entries == [.menu, .search, .hotkey] && action.suggestedKey == nil)
        }
        #expect(manifest.actions.first { $0.id == ShelfComponent.sweep }?.entries == [.resume])
    }

    @Test(arguments: ShelfStyle.allCases) func 自动来的按样式展开_主动放上的总是展开(style: ShelfStyle) async throws {
        let rig = try Rig { $0.style = style }
        try await rig.add()
        #expect(rig.isOpen == (style != .tab) && rig.view?.style == style && rig.view?.log == ["自动"])
        try await rig.add(from: .selectionToolbar)
        #expect(rig.isOpen && rig.shelf.items.count == 2 && rig.view?.log == ["自动", "主动"])
        await rig.settle()
    }

    @Test func 单张过大_自动的不出声_主动的抛错() async throws {
        let rig = try Rig(), wide = 8192, tall = ShelfComponent.largest / 4 / wide
        try await rig.add()
        await rig.settle()
        let huge = try rig.image(wide, tall + 1); defer { huge.release() }
        try await rig.bench.run(ShelfComponent.add, from: .captured, input: .image(huge))
        #expect(rig.shelf.items.count == 1 && rig.bench.failures.isEmpty)
        await #expect(throws: ActionError.failed(.image, "图太大，放不上拖放架")) { try await rig.bench.run(ShelfComponent.add, from: .intake, input: .image(huge)) }
        #expect(rig.shelf.items.count == 1 && rig.entries.count == 2)     // 只有第一张的字节与缩略图
    }

    @Test func 同一份图来两次只有一张_移到最新() async throws {
        let rig = try Rig { $0.style = .tab }, image = try rig.image(); defer { image.release() }
        try await rig.bench.run(ShelfComponent.add, from: .captured, input: .image(image))
        let first = try #require(rig.shelf.items.first), second = try await rig.add()
        #expect(rig.shelf.items.map(\.id) == [second.id, first.id])
        await rig.settle()
        try await rig.bench.run(ShelfComponent.add, from: .captured, input: .image(image))
        #expect(rig.shelf.items.map(\.id) == [first.id, second.id] && !rig.isOpen && rig.view?.log.last == "重来")
        try await rig.bench.run(ShelfComponent.add, from: .pinMenu, input: .image(image))
        #expect(rig.shelf.items.count == 2 && rig.isOpen)
        #expect(rig.entries.count == 4)                                   // 重来的那份没留下
    }
    @Test func 同一份图同时来两次也只有一张() async throws {
        let rig = try Rig(), image = try rig.image(); defer { image.release() }
        let tasks = try (0..<2).map { _ in try rig.bench.router.start(Invocation(action: ShelfComponent.add, source: .captured, input: .image(image))) }
        for task in tasks { _ = try await task.value.get() }
        #expect(rig.shelf.items.count == 1)
        await rig.settle()
        #expect(rig.entries.count == 2)
    }

    @Test func 第二十一张挤掉最旧的() async throws {
        let rig = try Rig()
        let first = try await rig.add(20, 10), second = try await rig.add(20, 10)
        for _ in 0..<18 { try await rig.add(20, 10) }
        #expect(rig.shelf.items.count == 20 && rig.shelf.items.last === first)
        let newest = try await rig.add(20, 10)
        #expect(rig.shelf.items.count == 20 && rig.shelf.items.last === second && rig.shelf.items.first === newest)
        #expect(rig.view?.log.suffix(2) == ["自动", "挤掉 1"])
        await rig.settle()
        #expect(rig.entries.count == 40)
    }
    @Test func 合计超过一百二十八兆时挤掉最旧的() async throws {
        let rig = try Rig()
        let items = [try await rig.add(), try await rig.add(), try await rig.add()]
        await rig.settle()
        // 正好装满不挤，多一个字节才挤。
        let used = items[1...].reduce(0) { $0 + ($1.png?.count ?? 0) }
        items[0].keep(Data(count: ShelfComponent.capacity - used), for: rig.shelf.owner)
        let fourth = try await rig.add()
        #expect(rig.shelf.items.count == 4)                               // 新来的还没编完，不算
        await rig.settle()
        #expect(rig.shelf.items.map(\.id) == [fourth.id, items[2].id, items[1].id] && rig.view?.log.last == "挤掉 1")
        #expect(items[0].png == nil && items[0].thumbnail == nil)
    }

    @Test func 编码后放掉像素_还原的与原图相同() async throws {
        let rig = try Rig(), item = try await rig.add()
        await rig.settle()
        #expect(item.image == nil && rig.entries.sorted() == ["拖放架的图片", "拖放架的缩略图"])
        #expect(rig.bench.ledger.entries(of: Rig.id).first { $0.label == "拖放架的图片" }?.bytes == item.png?.count)
        let image = try await rig.shelf.image(of: item), picture = try image.cgImage()
        #expect(image.width == 200 && image.height == 100 && image.scale == 1)
        #expect(TestImage.pixel(picture, 2, 2) == [0, 255, 0, 255] && TestImage.pixel(picture, 50, 50) == [255, 0, 0, 255] && TestImage.pixel(picture, 150, 50) == [0, 0, 255, 255])
        image.release()
        #expect(rig.entries.count == 2)
    }

    @Test func 缩略图等比放进外框_长图只取顶部一段() throws {
        let rig = try Rig()
        func thumbnail(_ width: Int, _ height: Int) throws -> ShelfThumbnail { let image = try rig.image(width, height); defer { image.release() }; return try ShelfThumbnail(image) }
        let wide = try thumbnail(1680, 840), small = try thumbnail(60, 40), long = try thumbnail(840, 6000)
        #expect(wide.size == CGSize(width: 168, height: 84) && wide.picture.width == 336 && wide.picture.height == 168 && !wide.isLong)
        #expect(small.size == CGSize(width: 60, height: 40) && small.picture.width == 60)
        #expect(long.size == CGSize(width: 168, height: 112) && long.isLong)
        #expect(TestImage.pixel(long.picture, 0, 0)[1] > 200)              // 左上角的绿块还在，说明取的是顶上
    }

    @Test func 出现在截图所在的屏_没有位置就在指针那块() async throws {
        let rig = try Rig()
        try await rig.add(target: Rig.target(Rig.side))
        #expect(rig.scene?.screen == Rig.side)
        try await rig.add()
        #expect(rig.scene?.screen == Rig.main)
        rig.pointer = CGPoint(x: 900, y: 10)
        var gone = Rig.main; gone.id = 9
        try await rig.add(target: Rig.target(gone))                       // 那块屏已经不在
        #expect(rig.scene?.screen == Rig.side)
    }

    @Test func 文件名带日期_同一秒的加序号() async throws {
        let rig = try Rig()
        let names = [try await rig.add().fileName, try await rig.add().fileName]
        rig.date += 1
        let next = try await rig.add().fileName
        #expect(names[0].wholeMatch(of: /截图 \d{4}-\d\d-\d\d \d\d\.\d\d\.\d\d/) != nil && names[1] == names[0] + " 2" && next != names[0] && !next.hasSuffix(" 2"))
    }
}
