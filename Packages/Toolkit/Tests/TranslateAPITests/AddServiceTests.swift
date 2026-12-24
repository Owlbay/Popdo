import Contracts
import Providers
import SwiftUI
import Testing
import ToolkitTestSupport
@testable import TranslateAPI

@MainActor @Suite(.timeLimit(.minutes(1))) struct 翻译接口添加服务按钮 {
    @Test("开着又没有配置时才有，点了去「服务」页；添上就没了，不创建实例") func button() async throws {
        let desk = try await APIDesk(empty: true), context = desk.bench.settingsContext(for: "translate.api"), screen = Offscreen.host(HStack { AddServiceAccessory(context) }, width: 200, height: 44)
        func button() -> Offscreen.Element? { screen.elements.first { $0.label == "添加服务…" } }
        #expect(await eventually { button() != nil })
        button()?.press()
        #expect(desk.bench.fakes.reveal.targets == [.services(purpose: "translate")])
        try await desk.bench.runtime.disable(["translate.api"])
        #expect(await eventually { button() == nil })
        try desk.bench.runtime.enable(["translate.api"])
        #expect(await eventually { button() != nil })
        _ = try await desk.add(.model, isTested: false)
        #expect(button() != nil)   // 模型接口归「模型翻译」，不算
        _ = try await desk.add(isTested: false)
        #expect(await eventually { button() == nil })
        #expect(desk.bench.instance(TranslateAPIComponent.self) == nil && desk.transport.requests.isEmpty)
        context.close()
    }
}
