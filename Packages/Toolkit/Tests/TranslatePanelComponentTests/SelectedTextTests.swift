import Contracts
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

/// 从快捷键、菜单打开时带上别的应用里选中的文字。取词是替身，不碰用户的应用与剪贴板。
@MainActor @Suite struct SelectedTextTests {
    @Test("取到就另开一扇窗并开始译，不动已经开着的", arguments: [EntryID.hotkey, .menu]) func fills(_ entry: EntryID) async throws {
        let desk = try Desk(), old = try await desk.done(.text("one"))
        desk.selected.text = "rate limit"
        let model = try await desk.open(from: entry)
        #expect(await eventually { model.shown == "译rate limit" })
        #expect(model.text == "rate limit" && !model.lacksAccess && old.text == "one")
        #expect(desk.surfaces.count == 2 && desk.surfaces[0].fronted == 0 && desk.selected.reads == 1 && desk.local.requests.count == 2)
    }
    @Test("没取到：没有窗就开空的，有就回到刚才那扇") func nothing() async throws {
        let desk = try Desk(), model = try await desk.open(from: .hotkey)
        #expect(model.text.isEmpty && model.phase == .idle && !model.lacksAccess && desk.surfaces.count == 1)
        try await desk.open(from: .hotkey)
        #expect(desk.surfaces.map(\.fronted) == [1] && desk.selected.reads == 2 && desk.local.requests.isEmpty)
    }
    @Test("从搜索来的、带着内容来的、关了「打开时带上选中的文字」的，都不去取") func stays() async throws {
        let desk = try Desk()
        desk.selected.text = "别处选中的"
        try await desk.open(from: .search)
        for entry in [.hotkey, .menu, .service, .intake, .resultPanel] as [EntryID] { #expect(try await desk.open(.text("one"), from: entry).text == "one") }
        PanelPreferences.update(desk.store) { $0.fillsSelection = false }
        try await desk.open(from: .hotkey)
        #expect(desk.selected.reads == 0 && desk.surfaces.map(\.model.text) == ["", "one", "one", "one", "one", "one"])
        PanelPreferences.update(desk.store) { $0.fillsSelection = nil }   // 没设过就是开着，不用重开应用
        #expect(try await desk.open(from: .hotkey).text == "别处选中的")
    }
    @Test("外接已记住确认：自己选中的直接发，服务菜单与拖入带来的停在待发送") func remembered() async throws {
        let desk = try Desk()
        var route = TranslateBench.deepL
        route.skipsConfirm = true
        desk.remote.routes = [route]
        desk.kit.prefer(route)
        desk.selected.text = "rate limit"
        let mine = try await desk.open(from: .hotkey)
        #expect(await eventually { mine.phase == .running(.sending, partial: nil) })
        for entry in [.service, .intake] as [EntryID] {
            let other = try await desk.open(.text("two"), from: entry)
            #expect(await eventually { other.phase == .waiting(.confirm) })
        }
        #expect(desk.remote.runs.map(\.asks) == [[false], [], []])
    }
    @Test("取词还没完又空手按一次：这一下不算，不多开窗也不再去取；带着内容来的照常另开") func pressedAgain() async throws {
        let desk = try Desk(), gate = Gate(), bench = desk.bench
        desk.selected.text = "rate limit"
        desk.selected.gate = gate
        let first = try bench.router.start(Invocation(action: "translate.text", source: .hotkey))
        #expect(await eventually { gate.arrivals == 1 })
        for entry in [.hotkey, .menu, .search] as [EntryID] { try await bench.run("translate.text", from: entry) }
        #expect(desk.surfaces.isEmpty && desk.selected.reads == 1)
        #expect(try await desk.open(.text("one"), from: .service).text == "one")
        gate.open()
        #expect(await first.value.failure == nil)
        #expect(desk.surfaces.map(\.model.text) == ["one", "rate limit"] && desk.surfaces[0].fronted == 0)
        // 取完之后恢复原样：空手来的回到刚才那扇。
        desk.selected.text = nil
        try await bench.run("translate.text", from: .hotkey)
        #expect(desk.surfaces.map(\.fronted) == [0, 1] && desk.selected.reads == 2)
    }
    @Test("取词期间停用了，不再开窗，也不报错") func disabledMeanwhile() async throws {
        let desk = try Desk(), gate = Gate(), bench = desk.bench
        desk.selected.text = "rate limit"
        desk.selected.gate = gate
        let task = try bench.router.start(Invocation(action: "translate.text", source: .hotkey))
        #expect(await eventually { gate.arrivals == 1 })
        async let off: Void = bench.runtime.disable(["translate.system", "translate.remote"])   // 引擎全关，公共部分跟着停
        #expect(await eventually { bench.ledger.entries(of: "translate.panel").isEmpty && bench.runtime.admission(of: "translate.panel") != nil })
        gate.open()
        try await off
        #expect(await task.value.failure == .cancelled)
        #expect(desk.surfaces.isEmpty && bench.failures.isEmpty)
    }

    // MARK: 没有权限

    private func locked() throws -> Desk {
        let desk = try Desk()
        desk.bench.permissions.granted = []
        desk.selected.text = "rate limit"
        return desk
    }
    @Test("没有权限：不取也不请求，照开窗，写一行；给了权限那一行就没了，下次取得到") func lacksAccess() async throws {
        let desk = try locked(), model = try await desk.open(from: .hotkey)
        #expect(model.text.isEmpty && model.lacksAccess && desk.selected.reads == 0 && desk.bench.permissions.asked.isEmpty)
        desk.bench.fakes.permissions.changes.send()   // 回到前台，仍没给
        #expect(model.lacksAccess)
        desk.bench.permissions.onRequest = { _ in true }
        model.requestAccess()
        #expect(await eventually { !model.lacksAccess })
        #expect(desk.bench.permissions.asked == [.accessibility] && desk.bench.fakes.permissions.reasons == ["按快捷键翻译时读取选中的文字"])
        #expect(try await desk.open(from: .hotkey).text == "rate limit")
    }
    @Test("那一行只在这次本来会取时写：回到旧窗也写，搜索来的、带着内容来的、关了的不写") func onlyWhenMissed() async throws {
        let desk = try locked(), model = try await desk.open(.text("one"), from: .hotkey)
        #expect(!model.lacksAccess)
        try await desk.open(from: .hotkey)
        #expect(model.lacksAccess && desk.surfaces.count == 1)
        try await desk.open(from: .search)
        #expect(!model.lacksAccess)
        PanelPreferences.update(desk.store) { $0.fillsSelection = false }
        try await desk.open(from: .hotkey)
        #expect(!model.lacksAccess && desk.surfaces.count == 1)
    }
    @Test("「不再提示」：每扇窗都收起，记住，以后不再写，也不冲掉别的偏好") func dismissed() async throws {
        let desk = try locked(), first = try await desk.open(from: .hotkey)
        try await desk.open(.text("one"), from: .resultPanel)
        let second = try await desk.open(from: .hotkey)
        #expect(first.lacksAccess && second.lacksAccess && first !== second)
        second.hideAccessHint()
        #expect(!first.lacksAccess && !second.lacksAccess)
        #expect(PanelPreferences.load(desk.store) == PanelPreferences(target: "zh-Hans", hidesAccessHint: true))
        try await desk.open(from: .hotkey)
        #expect(!second.lacksAccess && desk.bench.permissions.asked.isEmpty)
    }
}
extension Result {
    fileprivate var failure: Failure? { if case .failure(let error) = self { error } else { nil } }
}
