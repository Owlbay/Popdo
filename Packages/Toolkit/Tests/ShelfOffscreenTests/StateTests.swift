@testable import CaptureShelf
import Contracts
import CoreGraphics
import Foundation
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 展开与收起 {
    @Test func 到点收起_图不删_来了新图重新计时() async throws {
        let rig = try Rig()
        try await rig.add()
        rig.time.advance(.seconds(9))
        #expect(rig.isOpen)
        try await rig.add()
        rig.time.advance(.seconds(9))
        #expect(rig.isOpen)
        rig.time.advance(.seconds(1))
        #expect(!rig.isOpen && rig.shelf.items.count == 2 && rig.view?.log.last == "收起" && rig.time.pending.isEmpty)
        await rig.settle()
    }
    @Test(arguments: [ShelfComponent.Use.pointer, .drag, .menu, .keyboard]) func 正在用时不计时_离开后重新计(use: ShelfComponent.Use) async throws {
        let rig = try Rig()
        try await rig.add()
        rig.time.advance(.seconds(9))
        rig.shelf.use(use, true)
        rig.time.advance(.seconds(100))
        #expect(rig.isOpen && rig.time.pending.isEmpty)
        rig.shelf.use(use, false)
        #expect(rig.time.pending == [.seconds(10)])
        rig.time.advance(.seconds(10))
        #expect(!rig.isOpen)
        await rig.settle()
    }
    @Test func 设为不收起就一直开着_改了时长立即照新的() async throws {
        let rig = try Rig { $0.timeout = .never }
        try await rig.add()
        #expect(rig.time.pending.isEmpty && rig.isOpen)
        try rig.change { $0.timeout = .five; $0.corner = .topLeft }
        #expect(rig.time.pending == [.seconds(5)] && rig.scene?.settings.corner == .topLeft && rig.shelves.count == 1)
        try rig.change { $0.style = .clothesline }
        #expect(rig.shelves.count == 2 && rig.shelves[0].isClosed && rig.view?.style == .clothesline && rig.isOpen && rig.scene?.items.count == 1)
        await rig.settle()
    }

    @Test func 命令展开挪到指针那块屏_三十秒内保留滚动位置() async throws {
        let rig = try Rig()
        try await rig.add(target: Rig.target(Rig.side))
        try await rig.bench.run(ShelfComponent.toggle)
        #expect(!rig.isOpen)
        rig.time.advance(.seconds(30))
        try await rig.bench.run(ShelfComponent.toggle)
        #expect(rig.isOpen && rig.scene?.screen == Rig.main && rig.view?.log.last == "展开")
        rig.shelf.collapse(); rig.time.advance(.seconds(31))
        rig.shelf.expand()
        #expect(rig.view?.log.last == "展开到最新")
        rig.shelf.collapse()
        try await rig.bench.run(ShelfComponent.focus)
        #expect(rig.isOpen && rig.view?.focuses == 1)
        await rig.settle()
    }

    @Test func 有图才有那几个动作_菜单栏报一行_没有未保存的() async throws {
        let rig = try Rig(), actions = [ShelfComponent.toggle, ShelfComponent.focus, ShelfComponent.clear]
        func usable() -> [ActionID] { actions.filter { rig.bench.router.availability(of: $0, from: .menu) == nil } }
        #expect(usable().isEmpty && rig.bench.router.holdings.isEmpty)
        try await rig.add(); try await rig.add(from: .intake)
        #expect(usable() == actions && rig.shelf.unsaved.isEmpty)
        #expect(rig.bench.router.holdings == [Holding(title: "拖放架", symbol: "tray", count: 2, action: ShelfComponent.toggle, more: [ShelfComponent.clear])])
        var told = 0; let watch = rig.bench.router.changes.observe { told += 1 }; defer { watch.cancel() }
        rig.shelf.remove(rig.shelf.items[0])
        #expect(told == 1 && rig.bench.router.holdings.first?.count == 1)
        try await rig.bench.run(ShelfComponent.clear)
        #expect(usable().isEmpty && rig.bench.router.holdings.isEmpty && rig.shelf.unsaved.isEmpty)
    }

    @Test func 没有图时没有监听_没有任务_没有样子() async throws {
        let rig = try Rig()
        func isIdle() -> Bool { rig.bench.events.observerCount == 0 && rig.time.pending.isEmpty && rig.view == nil }
        #expect(isIdle())
        let item = try await rig.add()
        await rig.settle()
        #expect(rig.bench.events.observerCount == 1 && rig.time.pending.count == 1 && rig.view != nil)
        rig.shelf.remove(item)
        #expect(isIdle() && rig.shelves[0].log.last == "移除" && rig.shelves[0].scene?.items.isEmpty == true && rig.entries.isEmpty)
        // 幕布也不听了：再拉一次，旧的展示者收到会报错。
        rig.bench.curtain.draw()()
        try await rig.add()
        #expect(rig.shelves.count == 2 && rig.bench.events.observerCount == 1)
        await rig.settle()
    }

    // MARK: 截图、锁屏、换屏

    @Test func 幕布拉上就藏起_期间来的收起后再展开并开始计时() async throws {
        let rig = try Rig()
        try await rig.add()
        rig.shelf.collapse()
        let lift = rig.bench.curtain.draw()
        #expect(rig.scene?.isVisible == false)
        try await rig.add()
        #expect(rig.scene?.isVisible == false && rig.time.pending.isEmpty)
        lift()
        #expect(rig.isOpen && rig.time.pending == [.seconds(10)])
        rig.shelf.collapse()
        let again = rig.bench.curtain.draw(); again()
        #expect(rig.scene?.isVisible == true && !rig.isOpen)               // 收起的不会因为截图而展开
        await rig.settle()
    }
    @Test func 锁屏即收起_解锁不展开_锁着时来的也不展开() async throws {
        let rig = try Rig()
        try await rig.add()
        rig.shelf.use(.pointer, true)
        rig.bench.events.send(.locked)
        #expect(!rig.isOpen && rig.time.pending.isEmpty)
        try await rig.add()
        #expect(!rig.isOpen && rig.shelf.items.count == 2)
        rig.bench.events.send(.unlocked)
        #expect(!rig.isOpen && rig.scene?.isVisible == true)
        try await rig.add()
        #expect(rig.isOpen)
        await rig.settle()
    }
    @Test(arguments: [true, false]) func 所在的屏断开就去主屏_展开与否不变(isExpanded: Bool) async throws {
        let rig = try Rig()
        try await rig.add(target: Rig.target(Rig.side))
        if !isExpanded { rig.shelf.collapse() }
        rig.screens = [Rig.main]
        rig.bench.events.send(.displaysChanged)
        #expect(rig.scene?.screen == Rig.main && rig.scene?.isExpanded == isExpanded)
        // 接回来也不跳回去；程序坞换了位置就按新的可见区域。
        var moved = Rig.main; moved.visible.origin.x = 80
        rig.screens = [moved, Rig.side]
        rig.bench.events.send(.displaysChanged)
        #expect(rig.scene?.screen == moved)
        await rig.settle()
    }

    @Test func 设置坏了一项只有那一项用默认() throws {
        let read = try JSONDecoder().decode(ShelfSettings.self, from: Data(#"{"style": "tab", "corner": "middle", "timeout": 30}"#.utf8))
        #expect(read.style == .tab && read.corner == .bottomRight && read.timeout == .thirty && read.showsAtTopEdge)
        let usual = ShelfSettings()
        #expect(usual.style == .cards && usual.corner == .bottomRight && usual.timeout == .ten && usual.showsAtTopEdge)
    }
}
