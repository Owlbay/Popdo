import AppKit
import Contracts
import Look
import SwiftUI
import Testing
import ToolkitTestSupport
@testable import WindowsLayout

@MainActor @Suite(.serialized) struct 窗口换主题 {
    @Test func 布局面板() async throws {
        let desk = try await Desk()
        desk.fakes.shortcuts.combos = ["windows.leftHalf": KeyCombo(0x7B, [.control, .option])]
        try await desk.bench.run(LayoutComponent.panel, target: .window(Desk.writing))
        let model = try #require(desk.component.panel)
        #expect(await eventually { model.state == .ready })
        #expect(await themeFaults("布局面板") { Offscreen.host(PanelView(model: model)).window } == [])
        model.close()
    }
    @Test(arguments: LayoutSettingsView.Tab.allCases) func 设置区(_ tab: LayoutSettingsView.Tab) async throws {
        let desk = try await Desk(isReady: false), context = desk.bench.settingsContext(for: "windows.layout")
        #expect(await themeFaults("\(tab)") {
            let view = LayoutSettingsView(context: context, environment: desk.environment, tab: tab)
            return Offscreen.host(view.environment(\.shortcutCap) { _ in AnyView(KeyCap("⌃⌥⇧←")) }.frame(maxHeight: .infinity, alignment: .top), width: 588, height: 700).window
        } == [])
        context.close()
    }
}
