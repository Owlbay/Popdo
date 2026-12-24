import AppKit
import Contracts
import Foundation
import Look
import SwiftUI
import Testing
import ToolkitTestSupport
@testable import WindowsLayout

@MainActor @Suite struct 布局设置 {
    @Test func 默认值照画板_没有任何东西开着() {
        let settings = LayoutSettings()
        #expect(settings.snap == .off && !settings.cycleSizes && !settings.seamSnap && settings.screenMargin == 0 && settings.windowGap == 0 && settings.excluded.isEmpty && settings.zones.isEmpty)
    }
    @Test func 存得下读得回_缺项与不认识的取值用默认() throws {
        var settings = LayoutSettings()
        settings.screenMargin = 12; settings.snap = .modifier; settings.exclude(.init(bundleID: "a.b", name: "甲")); settings.exclude(.init(bundleID: "a.b", name: "甲")); settings.exclude(.init(bundleID: nil, name: "乙"))
        #expect(settings.excluded.count == 1)
        #expect(try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode(settings)) == settings)
        let old = try JSONDecoder().decode(LayoutSettings.self, from: Data(#"{"windowGap": 6, "snap": "以后的取值", "screenMargin": -4}"#.utf8))
        #expect(old.windowGap == 6 && old.snap == .off && old.screenMargin == 0)
    }
    private func model(_ desk: Desk) -> LayoutSettingsModel { LayoutSettingsModel(context: desk.bench.settingsContext(for: "windows.layout"), environment: desk.environment) }

    @Test func 超过上限不保存_保留原值() async throws {
        let desk = try await Desk(isReady: false), model = model(desk)
        #expect(model.limit(of: .margin) == 315)
        #expect(model.set(.margin, to: 100) == nil && desk.saved.screenMargin == 100)
        #expect(model.set(.margin, to: 316) == 315 && desk.saved.screenMargin == 100 && model.settings.screenMargin == 100)
        // 换了小屏，原来的值已经放不下：往小里调仍然可以，调大不行。
        desk.displays.displays = [screen(CGRect(x: 0, y: 30, width: 600, height: 400))]
        #expect(model.limit(of: .margin) == 60 && model.set(.margin, to: 101) == 60 && model.set(.margin, to: 99) == nil && desk.saved.screenMargin == 99)
        #expect(!desk.isLive)
    }
    @Test func 提示里排除的应用_开着的设置页跟着变() async throws {
        let desk = try await Desk(), model = model(desk)
        desk.windows[Desk.writing].traits.canMove = false
        _ = await desk.failure(.leftHalf)
        desk.fakes.notices.press("排除")
        #expect(await eventually { model.settings.excluded.map(\.bundleID) == ["test.writing"] })
    }
    @Test func 打开吸附时要权限_只问一次() async throws {
        let desk = try await Desk(isReady: false), model = model(desk)
        desk.bench.permissions.granted = []
        model.setSnap(.modifier)
        #expect(await eventually { desk.bench.permissions.asked == [.accessibility] } && desk.saved.snap == .modifier && desk.saved.lastSnap == .modifier)
        model.setSnap(.off); model.setSnap(.direct)
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.bench.permissions.asked == [.accessibility] && desk.saved.snap == .direct)
    }
    @Test func 角和边的菜单() {
        #expect(ZoneMenu.others(at: .bottomCenter, current: .centerThird) == [.leftHalf, .rightHalf, .topHalf, .center, .maximize, .maxHeight, .topLeft, .topRight, .bottomLeft, .bottomRight,
                                                                              .firstThird, .lastThird, .firstTwoThirds, .lastTwoThirds])
        // 不吸附时第一项是默认的，不再重复列。
        #expect(!ZoneMenu.others(at: .left, current: nil).contains(.leftHalf) && ZoneMenu.others(at: .left, current: nil).contains(.bottomHalf))
        for action in LayoutAction.allCases.filter(\.canSnap).map(Optional.some) + [nil] { #expect(ZoneMenu.image(action).size.width > 8 && ZoneMenu.image(action).isTemplate, "\(ZoneMenu.title(action))") }
    }
    @Test func 快捷键总开关归宿主() async throws {
        let desk = try await Desk(isReady: false), model = model(desk)
        #expect(model.isKeysOn)
        model.setKeysOn(false)
        #expect(!model.isKeysOn && desk.fakes.shortcuts.paused == ["windows.layout"])
        desk.fakes.shortcuts.paused = []
        #expect(model.isKeysOn)
    }
}

@MainActor @Suite struct 设置页界面 {
    private func page(_ desk: Desk, _ tab: LayoutSettingsView.Tab = .layout) -> Offscreen {
        let view = LayoutSettingsView(context: desk.bench.settingsContext(for: "windows.layout"), environment: desk.environment, tab: tab)
        return .host(view.environment(\.shortcutCap) { id in AnyView(KeyCap("⌃⌥⇧←").accessibilityIdentifier("cap." + id)) }.frame(maxHeight: .infinity, alignment: .top), width: 588, height: 700)
    }
    private func texts(_ page: Offscreen) -> [String] { page.elements.compactMap { ($0.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? $0.label } }

    @Test func 布局页_开着才有键帽() async throws {
        let desk = try await Desk(isReady: false)
        desk.fakes.shortcuts.paused = ["windows.layout"]
        let page = page(desk), closed = try #require(page.find("windows.cycle")).frame.minY
        #expect(texts(page).contains("左三分之二") && texts(page).contains("上一屏") && texts(page).contains("下一屏") && page.find("cap.windows.leftHalf") == nil)
        try #require(page.find("windows.keys")).press()
        #expect(await eventually { page.find("cap.windows.leftHalf") != nil && page.find("windows.cycle")?.frame.minY == closed + 3 * 28 })
        #expect(desk.fakes.shortcuts.paused.isEmpty)
        try #require(page.find("windows.preset")).press()
        #expect(desk.fakes.reveal.targets == [.keyPreset("windows.layout")])
    }
    @Test func 加减间距与循环开关() async throws {
        let desk = try await Desk(isReady: false), page = page(desk)
        try #require(page.find("windows.cycle")).press()
        try #require(page.find("windows.gap.plus")).press()
        #expect(await eventually { desk.saved.cycleSizes && desk.saved.windowGap == 1 })
        try #require(page.find("windows.gap.minus")).press(); try #require(page.find("windows.margin.minus")).press()
        #expect(await eventually { desk.saved.windowGap == 0 } && desk.saved.screenMargin == 0)
        desk.displays.displays = [screen(CGRect(x: 0, y: 30, width: 480, height: 400))]
        try #require(page.find("windows.margin.plus")).press()
        #expect(await eventually { page.find("windows.margin.limit") != nil } && desk.saved.screenMargin == 0)
        #expect(texts(page).contains("最多 0 点"))
    }
    /// 按 Tab 或点到别处离开，与按回车一样说明为什么没存；重新填对就好了。
    @Test func 填超了离开输入框_留着原因() async throws {
        let desk = try await Desk(isReady: false), page = page(desk)
        func fields(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
        let field = try #require(fields(page.view).first { $0.isEditable })
        func fill(_ text: String) throws {
            #expect(page.window.makeFirstResponder(field))
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.selectAll(nil); editor.insertText(text, replacementRange: editor.selectedRange())
        }
        try fill("316")
        for _ in 0..<20 { await Task.yield() }
        page.window.makeFirstResponder(nil)
        #expect(await eventually { page.find("windows.margin.limit") != nil } && texts(page).contains("最多 315 点") && field.stringValue == "316" && desk.saved.screenMargin == 0)
        try fill("12")
        for _ in 0..<20 { await Task.yield() }
        page.window.makeFirstResponder(nil)
        #expect(await eventually { desk.saved.screenMargin == 12 && page.find("windows.margin.limit") == nil } && field.stringValue == "12")
    }
    @Test func 排除的应用_空的与有内容的() async throws {
        let desk = try await Desk(isReady: false)
        #expect(texts(page(desk, .excluded)).contains("排除的应用") && page(desk, .excluded).find("windows.exclude.add")?.label == "添加应用")
        desk.apps.icons["test.drawing"] = ("画板", NSImage(size: CGSize(width: 32, height: 32)))
        LayoutSettings.update(in: desk.fakes.vault.preferences("windows.layout", version: 1)) {
            $0.exclude(.init(bundleID: "test.drawing", name: "旧名")); $0.exclude(.init(bundleID: "test.gone", name: "已卸载的"))
        }
        let page = page(desk, .excluded)
        #expect(texts(page).contains("画板") && texts(page).contains("已卸载的") && !texts(page).contains("旧名"))
        let remove = try #require(page.find("windows.exclude.remove.test.drawing"))
        #expect(remove.label == "移除「画板」")
        remove.press()
        #expect(await eventually { desk.saved.excluded.map(\.bundleID) == ["test.gone"] })
    }
    @Test func 拖动吸附页_关着时整块不可点() async throws {
        let desk = try await Desk(isReady: false), page = page(desk, .snap)
        #expect(HotZone.allCases.allSatisfy { page.find("windows.zone.\($0.rawValue)")?.isEnabled == false } && page.find("windows.snap.key") == nil)
        #expect(texts(page).contains("两屏接缝也吸附"))
        LayoutSettings.update(in: desk.fakes.vault.preferences("windows.layout", version: 1)) { $0.set(.modifier); $0.set(nil, at: .bottomRight) }
        let opened = self.page(desk, .snap)
        #expect(HotZone.allCases.allSatisfy { opened.find("windows.zone.\($0.rawValue)")?.isEnabled == true } && opened.find("windows.snap.key") != nil)
        #expect(ZoneMenu.name(of: .bottomRight, nil) == "右下角：不吸附" && ZoneMenu.name(of: .bottomCenter, .centerThird) == "下边中段：中三分之一")
        try #require(opened.find("windows.seam")).press()
        #expect(await eventually { desk.saved.seamSnap })
    }
    /// 窗口缩到最窄，十个按钮仍都在图里、互不重叠。
    @Test func 设置窗缩窄时示意图放得下() async throws {
        let desk = try await Desk(isReady: false), page = page(desk, .snap)
        page.layOut(width: 408, height: 700)
        let frames = HotZone.allCases.compactMap { page.find("windows.zone.\($0.rawValue)")?.frame }
        #expect(frames.count == 10 && frames.allSatisfy { CGRect(x: 14, y: 0, width: 380, height: 700).contains($0) })
        for (index, frame) in frames.enumerated() { #expect(!frames[(index + 1)...].contains { $0.intersects(frame) }) }
    }
    @Test func 同类工具与系统平铺的提示_只在吸附开着时() async throws {
        let desk = try await Desk(isReady: false)
        desk.apps.running = ["com.knollsoft.Rectangle"]; desk.apps.tilesByDragging = true
        let closed = page(desk, .snap)
        #expect(!texts(closed).contains("「Rectangle」也在吸附") && closed.find("windows.snap.tiling") == nil)
        LayoutSettings.update(in: desk.fakes.vault.preferences("windows.layout", version: 1)) { $0.set(.direct) }
        let page = page(desk, .snap)
        #expect(await eventually { page.find("windows.snap.stop") != nil && page.find("windows.snap.tiling") != nil } && texts(page).contains("「Rectangle」也在吸附"))
        try #require(page.find("windows.snap.stop")).press()
        #expect(await eventually { desk.saved.snap == .off && page.find("windows.snap.stop") == nil })
    }
    /// 组件关着时设置页照常能用，不为了画自己去造实例。
    @Test func 组件关着也能看能改() async throws {
        let desk = try await Desk(isReady: false)
        try await desk.bench.runtime.disable(["windows.layout"])
        let page = page(desk)
        try #require(page.find("windows.cycle")).press()
        #expect(await eventually { desk.saved.cycleSizes } && !desk.isLive && desk.bench.failures.isEmpty)
    }
}
