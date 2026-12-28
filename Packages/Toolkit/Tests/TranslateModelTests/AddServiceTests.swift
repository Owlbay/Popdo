import Contracts
import SwiftUI
import Testing
import ToolkitTestSupport
@testable import TranslateModel

@MainActor @Suite(.timeLimit(.minutes(1))) struct 添加服务按钮 {
    @Test("开着又没有配置时才有，点了去「服务」页；添上就没了，不创建实例") func button() async throws {
        let desk = try await ModelDesk(empty: true), context = desk.bench.settingsContext(for: "translate.model"), screen = Offscreen.host(HStack { AddServiceAccessory(context) }, width: 200, height: 44)
        func button() -> Offscreen.Element? { screen.elements.first { $0.label == "添加服务…" } }
        #expect(await eventually { button() != nil })
        button()?.press()
        #expect(desk.bench.fakes.reveal.targets == [.services(purpose: "translate")])
        try await desk.bench.runtime.disable(["translate.model"])
        #expect(await eventually { button() == nil })
        try desk.bench.runtime.enable(["translate.model"])
        #expect(await eventually { button() != nil })
        _ = try await desk.add("视觉模型", "https://vision.example.invalid", purpose: .ocr, isTested: false)
        #expect(button() != nil)   // 用于 OCR 的不算
        _ = try await desk.add("本机模型", "http://127.0.0.1:11434", isTested: false)
        #expect(await eventually { button() == nil })
        #expect(desk.bench.instance(TranslateModelComponent.self) == nil && desk.transport.requests.isEmpty)
        context.close()
    }
}
