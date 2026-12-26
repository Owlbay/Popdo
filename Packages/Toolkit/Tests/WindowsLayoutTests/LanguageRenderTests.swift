import AppKit
import Contracts
import Look
import SwiftUI
import Testing
import ToolkitTestSupport
import Words
@testable import WindowsLayout

private let layout = "Packages/Toolkit/Sources/Plugins/Windows/Layout"

/// 写法照 `LookTests/LanguageRenderTests.swift`。菜单（角和边的几项）和结果提示画不在这里。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private let made = ["写作", "画板", "已卸载的", "Rectangle", "⌃⌥⇧←", "⌃⌥←", "⌃⌥⌫", "⌥ Option"]

    /// 窗口缩到最窄时卡片的宽：侧栏随「快捷键」一词变宽，英文与拉长版比中文窄。
    private var narrowest: CGFloat { Words.isLong ? 393 : Words.language == .en ? 378 : 408 }
    private func draw(_ name: String, _ make: () throws -> Offscreen) throws {
        #expect(try Gallery.draw("WindowsLayoutTests-\(name)", from: [layout], made: made, make) == [])
    }
    /// 设置页：588 是默认窗宽下的内容区。先排一遍、走一拍，量到了格子宽再画。
    private func page(_ desk: Desk, _ tab: LayoutSettingsView.Tab, _ width: CGFloat, conflict: KeyConflict? = nil, then act: (Offscreen) -> Void = { _ in }) -> Offscreen {
        desk.bench.capabilities.register(.keyConflicts) { _ in KeyConflicts(find: { _ in conflict }, combo: { _ in KeyCombo(0x7B, [.control, .option, .shift]) }) }   // 与下面画的键帽一致
        let view = LayoutSettingsView(context: desk.bench.settingsContext(for: "windows.layout"), environment: desk.environment, tab: tab)
        let page = Offscreen.host(view.environment(\.shortcutCap) { _ in AnyView(KeyCap("⌃⌥⇧←")) }.frame(maxHeight: .infinity, alignment: .top).padding(.vertical, 8).background(.page), width: width, height: Words.language == .zhHans && !Words.isLong ? 620 : 760)   // 长文字要折行，给高一些
        settle(page); act(page); settle(page)
        return page
    }
    private func settle(_ page: Offscreen) { for _ in 0..<3 { _ = page.elements; page.layOut(width: page.size.width, height: page.size.height); RunLoop.current.run(until: .now + 0.05) } }
    private func save(_ desk: Desk, _ change: (inout LayoutSettings) -> Void) { LayoutSettings.update(in: desk.fakes.vault.preferences("windows.layout", version: 1), change) }

    @Test func 布局页() async throws {
        for (suffix, width) in [("", 588.0), ("-最窄", narrowest)] {
            let desk = try await Desk(isReady: false)
            try draw("布局\(suffix)") { page(desk, .layout, width) }
            desk.fakes.shortcuts.paused = ["windows.layout"]
            try draw("布局-快捷键关\(suffix)") { page(desk, .layout, width) }
            desk.fakes.shortcuts.paused = []
            desk.displays.displays = [screen(CGRect(x: 0, y: 30, width: 480, height: 400))]
            try draw("布局-超限\(suffix)") { page(desk, .layout, width) { $0.find("windows.margin.plus")?.press() } }
        }
        for (suffix, width) in [("", 588.0), ("-最窄", narrowest)] {
            let desk = try await Desk(isReady: false)
            try draw("布局-没生效\(suffix)") { page(desk, .layout, width, conflict: KeyConflict(combo: KeyCombo(0x7B, [.control, .option, .shift]), reason: "⌥ Option")) }
        }
    }
    @Test func 拖动吸附页() async throws {
        for (suffix, width) in [("", 588.0), ("-最窄", narrowest)] {
            let desk = try await Desk(isReady: false)
            try draw("吸附-关\(suffix)") { page(desk, .snap, width) }
            desk.apps.running = ["com.knollsoft.Rectangle"]; desk.apps.tilesByDragging = true
            save(desk) { $0.set(.modifier) }
            try draw("吸附\(suffix)") { page(desk, .snap, width) }
        }
    }
    @Test func 排除的应用页() async throws {
        let desk = try await Desk(isReady: false)
        try draw("排除-空") { page(desk, .excluded, narrowest) }
        desk.apps.icons["test.drawing"] = ("画板", NSImage(size: CGSize(width: 32, height: 32)))
        save(desk) { $0.exclude(.init(bundleID: "test.drawing", name: "画板")); $0.exclude(.init(bundleID: "test.gone", name: "已卸载的")) }
        try draw("排除") { page(desk, .excluded, narrowest) }
    }

    @Test func 布局面板() async throws {
        var excluded = LayoutSettings(); excluded.exclude(AppIdentity(bundleID: "test.writing", name: "写作"))
        let cases: [(name: String, state: PanelModel.State, settings: LayoutSettings?)] = [
            ("", .ready, nil), ("-竖屏", .ready, nil), ("-固定", .sizeFixed, nil), ("-排除", .excluded, excluded), ("-没有窗口", .noWindow, nil), ("-要权限", .needsPermission, nil),
        ]
        for one in cases {
            let desk = try await Desk(settings: one.settings)
            desk.fakes.shortcuts.combos = ["windows.leftHalf": KeyCombo(0x7B, [.control, .option]), "windows.restore": KeyCombo(0x33, [.control, .option])]
            if one.name == "-竖屏" { desk.displays.displays = [Desk.tall] }
            if one.state == .needsPermission { desk.windows.state.withLock { $0.isTrusted = false } }
            if one.state == .sizeFixed { desk.windows[Desk.writing].traits.canResize = false }
            try await desk.bench.run(LayoutComponent.panel, target: one.state == .noWindow ? nil : .window(Desk.writing))
            let model = try #require(desk.component.panel)
            #expect(await eventually { model.state == one.state })
            // 选中名字最长的一格：头部最挤。固定大小的只有「居中」能选。
            if one.state == .ready { model.hover(.lastTwoThirds, true) } else if one.state == .sizeFixed { model.hover(.center, true) }
            try draw("面板\(one.name)") { Offscreen.host(PanelView(model: model).background(.page)) }
            model.close()
        }
    }
}
