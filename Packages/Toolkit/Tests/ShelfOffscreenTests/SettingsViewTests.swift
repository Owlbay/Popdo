import AppKit
@testable import CaptureShelf
import Contracts
import SwiftUI
import Testing
import ToolkitTestSupport

/// 设置区挂在从不显示的窗口里。
@MainActor @Suite(.serialized) struct 设置区 {
    private func host(_ context: SettingsContext) -> Offscreen { Offscreen.host(ShelfSettingsView(context: context), width: 588) }
    /// 从上到下的几个弹出菜单。
    private func menus(_ page: Offscreen) -> [NSPopUpButton] {
        page.view.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> [NSPopUpButton] { (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(find) }
        func top(_ button: NSPopUpButton) -> CGFloat { button.convert(button.bounds, to: nil).maxY }
        return find(page.view).sorted { top($0) > top($1) }
    }
    private func shown(_ page: Offscreen) -> [String] { menus(page).map { "\($0.accessibilityLabel() ?? "") \($0.titleOfSelectedItem ?? "")" } }
    private func choices(_ menu: NSPopUpButton) -> [String] { menu.itemArray.filter { !$0.isHidden }.map(\.title) }
    /// 像用户那样从菜单里选一项。
    private func choose(_ title: String, in menu: NSPopUpButton) throws {
        let item = try #require(menu.itemArray.first { $0.title == title && !$0.isHidden })
        menu.select(item)
        _ = menu.sendAction(menu.action, to: menu.target)
    }

    @Test(arguments: [(ShelfStyle.cards, "卡片"), (.tab, "把手")]) func 卡片与把手都是三行(_ style: ShelfStyle, _ name: String) throws {
        let rig = try Rig { $0.style = style }
        let page = host(rig.bench.settingsContext(for: Rig.id))
        #expect(shown(page) == ["样式 \(name)", "位置 右下", "自动收起 10 秒"])
        #expect(menus(page).map(choices) == [["卡片", "把手", "晾衣绳"], ["左上", "右上", "左下", "右下"], ["5 秒", "10 秒", "30 秒", "不收起"]])
    }
    /// 「指针停在屏幕顶边时显示」那个开关，别的样式没有。
    private func edge(_ page: Offscreen) -> Offscreen.Element? { page.find("shelf.edge") }
    @Test func 晾衣绳没有位置这一行_多一个顶边开关() throws {
        let rig = try Rig { $0.style = .clothesline }, context = rig.bench.settingsContext(for: Rig.id), page = host(context)
        #expect(shown(page) == ["样式 晾衣绳", "自动收起 10 秒"])
        #expect(edge(page)?.label == "指针停在屏幕顶边时显示")
        edge(page)?.press()
        #expect(!ShelfSettings.load(from: context.preferences).showsAtTopEdge && !rig.shelf.settings.showsAtTopEdge)
        for style in [ShelfStyle.cards, .tab] { #expect(edge(host(try Rig { $0.style = style }.bench.settingsContext(for: Rig.id))) == nil) }
    }
    @Test func 换样式时顶边开关与位置跟着换() async throws {
        let rig = try Rig(), page = host(rig.bench.settingsContext(for: Rig.id))
        try choose("晾衣绳", in: menus(page)[0])
        #expect(await eventually { shown(page) == ["样式 晾衣绳", "自动收起 10 秒"] && edge(page) != nil })
        try choose("把手", in: menus(page)[0])
        #expect(await eventually { menus(page).count == 3 && edge(page) == nil })
    }
    @Test func 选了就存下_再打开读回一致_开着的架子当场换样子() async throws {
        let rig = try Rig()
        try await rig.add()
        let first = try #require(rig.view)
        let context = rig.bench.settingsContext(for: Rig.id), page = host(context)
        try choose("把手", in: menus(page)[0])
        try choose("左上", in: menus(page)[1])
        try choose("不收起", in: menus(page)[2])
        var expected = ShelfSettings()
        expected.style = .tab; expected.corner = .topLeft; expected.timeout = .never
        #expect(ShelfSettings.load(from: context.preferences) == expected && rig.shelf.settings == expected)
        #expect(first.isClosed && rig.view?.style == .tab && rig.scene?.settings == expected && rig.time.pending.isEmpty)
        #expect(await eventually { shown(page) == ["样式 把手", "位置 左上", "自动收起 不收起"] }, "\(shown(page))")
        #expect(shown(host(rig.bench.settingsContext(for: Rig.id))) == ["样式 把手", "位置 左上", "自动收起 不收起"])
        await rig.settle()
    }
    @Test func 组件关着也能改_不创建实例() throws {
        let bench = Bench([PluginManifest(id: "capture", title: "截图", components: [ShelfComponent.manifest])], types: [ShelfComponent.self])
        _ = bench.addHostServices()
        let context = bench.settingsContext(for: Rig.id), page = host(context)
        #expect(!context.isEnabled)
        try choose("30 秒", in: menus(page)[2])
        #expect(ShelfSettings.load(from: context.preferences).timeout == .thirty && bench.runtime.liveInstance(of: Rig.id) == nil && bench.ledger.entries().isEmpty)
    }
}
