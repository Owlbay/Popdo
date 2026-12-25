import AppKit
import Contracts
import SwiftUI
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

@MainActor @Suite(.serialized) final class 翻译换主题 {
    private var open: [PanelController] = []
    private func faults(_ name: String, _ model: PanelModel, _ size: CGSize = PanelLayout.standard) async -> [String] {
        await themeFaults(name) {
            let controller = PanelController(model, size: size, events: PanelEvents(onFront: {}, onResize: { _ in }, onClose: {}))
            open.append(controller)
            return controller.panel
        }
    }
    @Test func 翻译窗() async throws {
        let desk = Desk(), done = await desk.done(.text("Login failed: incorrect password"))
        #expect(await faults("译好了", done) == [])
        #expect(await faults("窄窗", done, CGSize(width: 400, height: 420)) == [])
        #expect(await faults("还没有原文", desk.open()) == [])
        desk.kit.prefer(TranslateBench.deepL)
        let waiting = desk.open(.text("a"))
        #expect(await eventually { waiting.phase == .waiting(.confirm) })
        #expect(await faults("等着发送", waiting) == [])
        waiting.press(.send)
        #expect(await eventually { waiting.phase == .running(.sending, partial: nil) })
        desk.remote.last?.send(.failed(.badKey))
        #expect(await eventually { if case .failed = waiting.phase { true } else { false } })
        #expect(await faults("出错", waiting) == [])
    }
    @Test func 选区里的译文卡() async throws {
        let desk = Desk()
        RegionCardTests.translate(desk)
        let model = await desk.done(.lines(RegionCardTests.lines()))
        #expect(await themeFaults("译文卡") { RegionCard(model) { _ in } } == [])
    }
    @Test func 译文的出处() async throws {
        let desk = Desk()
        RegionCardTests.translate(desk)
        desk.local.routes = [Credits.route(Credits.niu)]
        let model = await desk.done(.lines(RegionCardTests.lines()))
        #expect(await faults("短译文", model) == [])
        #expect(await themeFaults("译文卡") { RegionCard(model) { _ in } } == [])
        RegionCardTests.translate(desk, (0..<40).map { ("line \($0)", "第\($0)行") })
        #expect(await faults("长译文", await desk.done(.text("a"))) == [])
    }
    @Test func 设置区() async {
        let kit = TranslateBench([TranslatePanelComponent.self]), context = kit.bench.settingsContext(for: "translate.panel")
        #expect(await themeFaults("设置区") { Offscreen.host(TranslateDefaultsCard(context), width: 520).window } == [])
        context.close()
    }
}
