import Contracts
import SwiftUI
import Testing
import ToolkitTestSupport
@testable import TranslateModel

@MainActor @Suite(.timeLimit(.minutes(1))) struct 添加服务按钮 {
    @Test("开着就有，配过也在，关掉才没；点了去添加，只带模型接口，不创建实例") func button() async throws {
        let desk = try await ModelDesk(empty: true), context = desk.bench.settingsContext(for: "translate.model"), screen = Offscreen.host(HStack { AddServiceAccessory(context) }, width: 200, height: 44)
        func button() -> Offscreen.Element? { screen.elements.first { $0.label == "添加服务…" } }
        #expect(await eventually { button() != nil })
        button()?.press()
        #expect(desk.bench.fakes.reveal.targets == [.addService(purpose: "translate", kinds: ["model"])])
        _ = try await desk.add("本机模型", "http://127.0.0.1:11434", isTested: false)
        for _ in 0..<50 { await Task.yield() }
        #expect(button() != nil)
        try await desk.bench.runtime.disable(["translate.model"])
        #expect(await eventually { button() == nil })
        try desk.bench.runtime.enable(["translate.model"])
        #expect(await eventually { button() != nil })
        #expect(desk.bench.instance(TranslateModelComponent.self) == nil && desk.transport.requests.isEmpty)
        context.close()
    }
}
