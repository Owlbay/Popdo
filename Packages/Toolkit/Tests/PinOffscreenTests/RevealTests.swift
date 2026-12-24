import AppKit
@testable import CapturePin
import Contracts
import Testing
import ToolkitTestSupport

/// 拉着幕布时贴图不上屏幕，状态与前后次序照常变，所以这里从头到尾拉着。
@MainActor @Suite(.serialized) struct 不上屏的贴图 {
    let bench = Bench(plugin: "capture", PinComponent.self)

    /// 拉着幕布钉几张文字。
    private func pin(_ texts: String..., toFront: @escaping () -> Void = {}) async throws -> PinComponent {
        _ = NSApplication.shared
        _ = try bench.runtime.activate("capture.pin")
        let component = try #require(bench.instance(PinComponent.self)), screen = PinScreen(id: 1, scale: 2, frame: CGRect(x: 0, y: 0, width: 800, height: 600), visible: CGRect(x: 0, y: 0, width: 800, height: 600))
        component.environment = PinEnvironment(screens: { [screen] }, pointer: { .zero }, isPressed: { false }, toFront: toFront)
        for text in texts { try await bench.run("capture.pin.pin", from: .intake, input: .text(text)) }
        return component
    }
    private static let show: ActionID = "capture.pin.restoreAll", closeAll: ActionID = "capture.pin.closeAll"

    @Test func 几张贴图只报一条_没有藏着的不给显示_张数变了就通知() async throws {
        let lift = bench.curtain.draw(); defer { lift() }
        let component = try await pin("一", "二", "三")
        var told = 0; let watch = bench.router.changes.observe { told += 1 }; defer { watch.cancel() }
        #expect(bench.router.holdings == [Holding(title: "3 张贴图", symbol: "pin", count: 0, action: Self.closeAll, menu: [])])
        // 从某一张的右键菜单藏起全部，不经过动作。
        let hide = try #require(component.pins[0].panel.fill().first { $0.title == "隐藏全部贴图" })
        _ = try #require(hide.target).perform(hide.action, with: hide)
        #expect(told > 0)
        component.unsaved[0].reveal()
        #expect(bench.router.holdings == [Holding(title: "3 张贴图", symbol: "pin", count: 0, action: Self.show, detail: "2 张隐藏", more: [Self.closeAll],
                                                  menu: [Holding(title: "显示隐藏的贴图", symbol: "eye.slash", count: 2, action: Self.show)])])
        told = 0; bench.events.send(.locked)
        #expect(told > 0 && bench.router.holdings.first?.detail == "3 张隐藏")
        told = 0; component.close(component.pins[0])
        #expect(told > 0 && bench.router.holdings.first?.title == "2 张贴图")
        component.pins.forEach(component.close)
        #expect(bench.router.holdings.isEmpty)
    }

    @Test func 全部关闭_没保存的先问_取消或存不进去一张不少() async throws {
        let lift = bench.curtain.draw(); defer { lift() }
        let component = try await pin("一", "二")
        var asked: [[String]] = []
        bench.runtime.askUnsaved = { asked.append($0.map(\.item.title)); return nil }
        await #expect(throws: ActionError.cancelled) { try await bench.run(Self.closeAll) }
        #expect(asked == [["贴图 1（一）", "贴图 2（二）"]] && component.pins.count == 2 && bench.failures.isEmpty)
        bench.answer(.save); bench.files.error = .failed(.diskFull, "磁盘已满")
        await #expect(throws: ActionError.failed(.diskFull, "磁盘已满")) { try await bench.run(Self.closeAll) }
        #expect(component.pins.count == 2 && component.unsaved.count == 2)
        bench.files.error = nil
        try await bench.run(Self.closeAll)
        #expect(component.pins.isEmpty && bench.files.saved.count == 2 && bench.ledger.entries().isEmpty && bench.events.observerCount == 0)
        #expect(bench.runtime.state(of: "capture.pin") == .live && bench.runtime.isOn("capture.pin"))     // 只关贴图，不关组件
    }

    @Test func 全部关闭_都存过就直接关_放弃的不存_正在问时再按不问第二遍_把窗带回来() async throws {
        let lift = bench.curtain.draw(); defer { lift() }
        var fronted = 0
        let component = try await pin("一", toFront: { fronted += 1 })
        try await component.unsaved[0].save()
        var asked = 0; let gate = Gate()
        bench.runtime.askUnsaved = { items in asked += 1; await gate.wait(); return Dictionary(uniqueKeysWithValues: items.map { ($0.item.id, .discard) }) }
        try await bench.run(Self.closeAll)
        #expect(asked == 0 && component.pins.isEmpty)
        for text in ["二", "三"] { try await bench.run("capture.pin.pin", from: .intake, input: .text(text)) }
        try await bench.run("capture.pin.hideAll")
        let closing = try bench.router.start(Invocation(action: Self.closeAll, source: .menu))
        #expect(await eventually { gate.arrivals == 1 } && fronted == 0)
        try await bench.run(Self.closeAll, from: .search)
        #expect(asked == 1 && fronted == 1 && component.pins.count == 2)
        gate.open(); _ = try await closing.value.get()
        #expect(asked == 1 && component.pins.isEmpty && bench.files.saved.count == 1)
    }

    @Test func 全部关闭在菜单与搜索里都有_没有贴图时不列() async throws {
        let lift = bench.curtain.draw(); defer { lift() }
        func listed(_ entry: EntryID) -> [String] { bench.router.actions(for: .empty, from: entry).filter { $0.id == Self.closeAll }.map(\.title) }
        let component = try await pin()
        for entry in [EntryID.menu, .search, .hotkey] { #expect(listed(entry).isEmpty) }
        try await bench.run("capture.pin.pin", from: .intake, input: .text("一"))
        for entry in [EntryID.menu, .search, .hotkey] { #expect(listed(entry) == ["关闭全部贴图…"]) }
        #expect(CommandSearch.rank(PinComponent.manifest.actions, query: "全部关闭").map(\.id) == [Self.closeAll])
        component.pins.forEach(component.close)
    }

    @Test func 打开的是那一张_藏着的也露出来并到最前_关掉的不理会() async throws {
        _ = NSApplication.shared
        let lift = bench.curtain.draw(); defer { lift() }
        _ = try bench.runtime.activate("capture.pin")
        let component = try #require(bench.instance(PinComponent.self)), screen = PinScreen(id: 1, scale: 2, frame: CGRect(x: 0, y: 0, width: 800, height: 600), visible: CGRect(x: 0, y: 0, width: 800, height: 600))
        component.environment = PinEnvironment(screens: { [screen] }, pointer: { .zero }, isPressed: { false })
        for text in ["一", "二", "三"] { try await bench.run("capture.pin.pin", from: .intake, input: .text(text)) }
        let first = component.pins[0], second = component.pins[1], items = component.unsaved
        try await bench.run("capture.pin.hideAll"); bench.events.send(.locked)
        #expect(items.count == 3 && component.pins.allSatisfy { $0.hidden && $0.hiddenByLock })

        items[0].reveal()
        #expect(!first.hidden && !first.hiddenByLock && component.pins.last === first)
        #expect(component.pins.dropLast().allSatisfy { $0.hidden && $0.hiddenByLock })     // 只动这一张
        #expect(component.unsaved.map(\.detail) == ["钉在最前", "隐藏中", "隐藏中"])
        #expect(component.pins.allSatisfy { !$0.panel.isVisible })                         // 正在截图，先不出来

        component.close(second); items[1].reveal()
        #expect(component.pins.count == 2 && component.pins.last === first && !second.panel.isVisible && second.hidden)
        try await component.shutdown()
        #expect(bench.ledger.entries().isEmpty)
    }
}
