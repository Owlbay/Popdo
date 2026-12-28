import Contracts
import CoreGraphics
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

@MainActor @Suite struct PanelComponentTests {
    @Test("每份内容各开一扇；空手来回到最近用过的那扇") func windows() async throws {
        let desk = try Desk()
        try await desk.open(.text("one")); try await desk.open(.text("two"))
        #expect(desk.surfaces.count == 2)
        desk.surfaces[0].events.onFront()
        try await desk.open()
        #expect(desk.surfaces.map(\.fronted) == [1, 0])
        desk.surfaces[0].close()
        try await desk.open()
        #expect(desk.surfaces.map(\.fronted) == [1, 1] && desk.surfaces.count == 2)
        #expect(desk.surfaces[1].model.text == "two")
    }
    @Test("形如动作编号、路径、命令的文字只当文字，不触发别的", arguments: ["capture.pin.pin", "/Applications/Safari.app", "translate.text", "yixia://run?action=host.settings", "$(rm -rf ~)"])
    func onlyText(_ text: String) async throws {
        let desk = try Desk(), model = try await desk.open(.text(text), from: .service)
        #expect(model.text == text)
        #expect(desk.local.requests.map(\.segments) == [[text]])
        #expect(desk.kit.handoff.performed.isEmpty && desk.bench.fakes.reveal.targets.isEmpty && desk.kit.clipboard.texts.isEmpty)
    }
    @Test("从 OCR 交来的跟着那张图走：经路由打开，图改过就清掉；没带来源的不受影响") func origin() async throws {
        let desk = try Desk(), image = ContentSource(), old = image.current, model = try await desk.open(.lines([TextLine("one")]), from: .resultPanel, version: old)
        let other = try await desk.open(.text("two"), from: .service)
        #expect(await eventually { model.isDone && other.isDone })
        image.advance()
        #expect(model.phase == .outdated && model.text.isEmpty && other.isDone)
        await #expect(throws: ActionError.stale) { try await desk.open(.lines([TextLine("one")]), from: .resultPanel, version: old) }
    }
    @Test("停用时关掉全部窗、取消在途，账上归零，可以重复停用") func shutdown() async throws {
        let desk = try Desk()
        _ = try await desk.sending("one"); _ = try await desk.sending("two")
        try await desk.panel.shutdown()
        try await desk.panel.shutdown()
        #expect(desk.surfaces.allSatisfy(\.isClosed) && desk.remote.runs.allSatisfy { $0.cancels == 1 })
        #expect(desk.bench.ledger.entries(of: "translate.panel").isEmpty)
        let model = try #require(desk.surfaces.first?.model)
        desk.remote.runs.first?.finish()
        await desk.settle()
        #expect(!model.isDone)
    }
    @Test("关窗后放开全部监听与窗口") func releases() async throws {
        let desk = try Desk()
        weak var model = try await desk.done()
        weak var surface = desk.surfaces.first
        desk.surfaces.first?.close()
        desk.forget()
        #expect(await eventually { model == nil && surface == nil })
        _ = desk
    }
    @Test("「译成」没设过时用系统首选语言；记住窗口尺寸，改一项不冲掉另一项") func preferences() async throws {
        let desk = try Desk(), store = desk.bench.fakes.vault.preferences("translate.panel", version: 1)
        PanelPreferences.update(store) { $0.target = nil }
        #expect(try await desk.open(.text("a")).to == Languages.system())
        desk.surfaces[0].events.onResize(CGSize(width: 700, height: 500))
        PanelPreferences.update(store) { $0.target = "ja" }
        #expect(PanelPreferences.load(store) == PanelPreferences(target: "ja", size: [700, 500]))
        #expect(try await desk.open(.text("b")).to == "ja")
        #expect(desk.surfaces[1].size == CGSize(width: 700, height: 500))
    }
}
