import AppKit
@testable import CapturePin
import Contracts
import Look
import SwiftUI
import Testing
import ToolkitTestSupport

private let pinned = "Packages/Toolkit/Sources/Plugins/Capture/Pin"

/// 贴图的悬停工具条、提示，以及画不进图里的菜单与清单。拉着幕布钉，贴图不上屏幕。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    let bench = Bench(plugin: "capture", PinComponent.self)

    private func pin() async throws -> PinComponent {
        _ = NSApplication.shared
        _ = try bench.runtime.activate("capture.pin")
        let component = try #require(bench.instance(PinComponent.self)), screen = PinScreen(id: 1, scale: 2, frame: CGRect(x: 0, y: 0, width: 800, height: 600), visible: CGRect(x: 0, y: 0, width: 800, height: 600))
        component.environment = PinEnvironment(screens: { [screen] }, pointer: { .zero }, isPressed: { false })
        for text in ["甲甲", "乙乙"] { try await bench.run("capture.pin.pin", from: .intake, input: .text(text)) }
        return component
    }
    private func list(_ lines: [String]) -> Offscreen {
        Offscreen.host(VStack(alignment: .leading, spacing: 4) { ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element) } }.padding(16).frame(width: 640, alignment: .leading))
    }

    @Test func 工具条与提示() async throws {
        let lift = bench.curtain.draw(); defer { lift() }
        let component = try await pin()
        #expect(try Gallery.draw("PinOffscreenTests-贴图工具条", from: [pinned], made: ["⌘K", "⌘C", "⌘W"]) {
            let groups = component.tools(for: component.pins[0])
            return Offscreen.host(FloatingBar(FloatingBar.row(groups.enumerated().flatMap { $0.offset == 0 ? $0.element : [FloatingBarSeparator()] + $0.element })))
        } == [])
        for isError in [false, true] {
            #expect(try Gallery.draw("PinOffscreenTests-贴图提示\(isError ? "失败" : "")", from: [pinned], made: ["样子"]) { Offscreen.host(PinToast.plate("样子", isError: isError)) } == [])
        }
        #expect(try Gallery.draw("PinOffscreenTests-贴图提示没有权限", from: [pinned], made: ["warning"]) { Offscreen.host(PinToast.plate(PinComponent.text(for: .needsPermission(.screenCapture)), isError: true)) } == [])
        component.pins.forEach(component.close)
    }

    @Test func 菜单与清单() async throws {
        let lift = bench.curtain.draw(); defer { lift() }
        let component = try await pin()
        var lines = component.pins[0].panel.fill().filter { !$0.isSeparatorItem }.map(\.title)
        lines.append(component.pins[0].panel.contentView?.accessibilityHelp() ?? "")
        for item in component.unsaved { lines.append(item.title); lines.append(item.detail ?? "") }
        component.pins[0].panel.setThrough(true)
        try await bench.run("capture.pin.hideAll")
        for one in bench.router.holdings { lines += [one.title, one.detail ?? ""] + (one.menu ?? []).map(\.title) }
        let manifest = PinComponent.manifest
        lines += [manifest.title, manifest.summary, manifest.background ?? ""] + manifest.actions.flatMap { [$0.title] + $0.entryTitles.values }
        #expect(try Gallery.draw("PinOffscreenTests-贴图清单", from: [pinned], made: ["甲甲", "乙乙"]) { list(lines.filter { !$0.isEmpty }) } == [])
        component.pins.forEach(component.close)
    }
}
