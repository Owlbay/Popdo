import AppKit
@testable import CapturePin
import Contracts
import Testing
import ToolkitTestSupport

/// 拉着幕布时贴图不上屏幕，状态与前后次序照常变，所以这里从头到尾拉着。
@MainActor @Suite(.serialized) struct 没保存的贴图 {
    let bench = Bench(plugin: "capture", PinComponent.self)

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
