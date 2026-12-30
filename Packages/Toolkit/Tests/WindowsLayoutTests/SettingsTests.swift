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
    /// 宿主那边默认不暂停；没定过、功能也没开时要照默认显示关，用户拨过就听他的。
    @Test func 从没开过时快捷键显示关_拨过就算定了() async throws {
        for (isOn, isRival) in [(true, false), (true, true), (false, false)] {
            let desk = try await Desk(isReady: false), id: ComponentID = "windows.layout"
            try await desk.bench.runtime.disable([id])
            let model = model(desk)
            #expect(!model.isKeysOn && desk.fakes.shortcuts.paused.isEmpty)
            model.setKeysOn(true)
            #expect(model.isKeysOn && desk.saved.didSetUpKeys)
            if !isOn { model.setKeysOn(false) }
            if isRival { desk.apps.running = ["com.knollsoft.Rectangle"]; desk.fakes.prompts.answer = { Answer(button: "open", choice: $0.choice?.selected) } }
            #expect(await LayoutConsent.ask(desk.bench.settingsContext(for: id)))
            try desk.bench.runtime.enable([id])
            #expect(await eventually { model.isKeysOn == isOn } && desk.fakes.shortcuts.paused.isEmpty == isOn && desk.saved.snap == .off)
        }
    }
    /// 「重置设置」清掉的是本组件的偏好，全局键照旧在用，不能显示成关。
    @Test func 重置设置后_开着的照实显示() async throws {
        let desk = try await Desk(isReady: false), model = model(desk)
        model.setKeysOn(true)
        LayoutSettings.update(in: desk.fakes.vault.preferences("windows.layout", version: 1)) { $0 = LayoutSettings() }
        #expect(!desk.saved.didSetUpKeys && self.model(desk).isKeysOn && desk.fakes.shortcuts.paused.isEmpty)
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
        #expect(await eventually { page.find("cap.windows.leftHalf") != nil && page.find("windows.cycle")?.frame.minY == closed + 3 * 28 + 45 })   // 三排键帽，加「布局面板」一行
        #expect(desk.fakes.shortcuts.paused.isEmpty)
        try #require(page.find("windows.preset")).press()
        #expect(desk.fakes.reveal.targets == [.keyPreset("windows.layout")])
    }
    /// 宿主的键帽把原因写在左边，会伸到前一格的键帽上：裁掉的那截不能还挡着点击。
    @Test func 键没生效时_前一格的键帽仍点得到() async throws {
        let desk = try await Desk(isReady: false), arrow = KeyCombo(0x7B, [.control, .option])
        desk.bench.capabilities.register(.keyConflicts) { _ in KeyConflicts(find: { _ in KeyConflict(combo: arrow, reason: "已被占用") }, combo: { _ in arrow }) }
        let view = LayoutSettingsView(context: desk.bench.settingsContext(for: "windows.layout"), environment: desk.environment).environment(\.shortcutCap) { id in
            AnyView(HStack(spacing: 10) { Text("一段很长的没有生效的原因").fixedSize(); Key(id: id).frame(width: 54, height: 22) })
        }
        let page = Offscreen.host(view.frame(maxHeight: .infinity, alignment: .top), width: 588, height: 700)
        func keys(_ view: NSView) -> [NSView] { (view.identifier?.rawValue.hasPrefix("windows.") == true ? [view] : []) + view.subviews.flatMap(keys) }
        let found = keys(page.view)
        #expect(found.count == LayoutAction.allCases.count + 1)
        for key in found {
            let frame = key.convert(key.bounds, to: page.view.superview)
            for x in [frame.minX + 4, frame.midX, frame.maxX - 4] { #expect(page.view.hitTest(CGPoint(x: x, y: frame.midY)) === key, "\(key.identifier!.rawValue) \(x - frame.minX)") }
        }
    }
    private struct Key: NSViewRepresentable {
        let id: String
        func makeNSView(context: Context) -> NSView { let view = NSView(); view.identifier = .init(id); return view }
        func updateNSView(_ view: NSView, context: Context) {}
    }
    @Test(arguments: [false, true]) func 平滑移动服从系统设置_偏好只在用户切换时改变(_ reduceMotion: Bool) async throws {
        let desk = try await Desk(isReady: false)
        let model = LayoutSettingsModel(context: desk.bench.settingsContext(for: "windows.layout"), environment: desk.environment)
        let tab = LayoutTab(model: model, reduceMotion: reduceMotion)
        let page = Offscreen.host(tab.frame(maxHeight: .infinity, alignment: .top), width: 588, height: 700)
        let toggle = try #require(page.find("windows.smooth"))
        #expect(toggle.isEnabled == !reduceMotion)
        #expect((toggle.value as? NSNumber)?.boolValue == !reduceMotion)
        #expect(desk.saved.smoothMovement)
        if !reduceMotion {
            toggle.press()
            #expect(await eventually { !desk.saved.smoothMovement })
        }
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
    /// 英文的侧栏宽一些，窗口缩到最窄时卡片只有 378。名称折成两行、减列，格与格不压在一起。
    @Test func 英文下最窄的设置窗_每一格名称不重叠() async throws {
        let desk = try await Desk(isReady: false), model = LayoutSettingsModel(context: desk.bench.settingsContext(for: "windows.layout"), environment: desk.environment)
        let english = LayoutAction.allCases.map { $0.label().others[0] }
        let tab = LayoutTab(model: model) { english[LayoutAction.allCases.firstIndex(of: $0)!] }
        let page = Offscreen.host(tab.frame(maxHeight: .infinity, alignment: .top), width: 378, height: 900)
        func names() -> [CGRect] { page.elements.compactMap { element in (element.value as? String).flatMap { english.contains($0) ? element.frame : nil } } }
        #expect(await eventually { let frames = names(); return frames.count == 21 && Set(frames.map { $0.midX.rounded() }).count < 7 })
        let frames = names()
        for (index, frame) in frames.enumerated() {
            #expect(frame.minX >= 0 && frame.maxX <= 378 && !frames[(index + 1)...].contains { $0.intersects(frame) }, "\(english[index]) \(frame)")
        }
        func fit(_ titles: [String], _ width: CGFloat) -> (columns: Int, lines: Int) { LayoutTab.fitting(titles.map { ($0, 0) }, in: width) }
        #expect(fit(english, 362) == (6, 2) && fit(english, 542) == (7, 2))
        // 键帽比格子宽时再减列，键帽整个放得下。
        let wide = ["⌃⌥⇧←", "⌃⌥⇧→"], cap = Offscreen.host(KeyCap("⌃⌥⇧→")).size.width
        let fitted = LayoutTab.fitting(english.map { ($0, 0) }, caps: wide, in: 362).columns
        #expect(fitted < 6 && cap <= (362 - 2 * CGFloat(fitted - 1)) / CGFloat(fitted) && cap > (362 - 2 * CGFloat(fitted)) / CGFloat(fitted + 1), "\(fitted) 列，键帽 \(cap)")
        #expect(LayoutTab.fitting(english.map { ($0, 0) }, caps: ["⌃⌥←"], in: 542) == (7, 2))
    }
    /// 中文名称不折行，放不下就减列；键帽、名称旁的三角一样算。392 是最窄时网格的宽，572 是默认窗宽下的。
    @Test func 中文放不下就减列_默认宽度下仍是七列() {
        func fit(_ width: CGFloat, _ caps: [String] = [], mark: CGFloat = 0) -> (columns: Int, lines: Int) { LayoutTab.fitting(LayoutAction.allCases.map { ($0.title(), mark) }, caps: caps, in: width) }
        #expect(fit(572) == (7, 1) && fit(572, ["⌃⌥⇧←"], mark: 17) == (7, 1) && fit(0) == (7, 1))
        #expect(fit(392) == (6, 1) && fit(392, ["⌃⌥←"]) == (6, 1) && fit(392, ["⌃⌥⇧←"]) == (5, 1) && fit(392, mark: 17) == (4, 1))
        #expect(fit(572, ["⌃⌥←", "⌃⌥⇧⌘F12"]).columns < 7)
        // 全是短名称时只看键帽，一样要减。
        #expect(LayoutTab.fitting([("居中", 0)], caps: ["⌃⌥⇧←"], in: 392) == (5, 1))
    }
    /// 真的排出来量：名称（连三角）、键帽都不压在一起，不出卡片，从左到右、从上到下仍是原来的次序。
    @Test func 中文最窄的设置窗_名称与键帽不重叠_次序不变() async throws {
        let titles = LayoutAction.allCases.map { $0.title() }
        for (width, combo, isFailing, columns) in [(408.0, KeyCombo(0x7B, [.control, .option]), false, 6), (408, KeyCombo(0x7B, [.control, .option, .shift]), false, 5), (408, KeyCombo(0x7B, [.control, .option, .shift]), true, 4),
                                                   (588, KeyCombo(0x7B, [.control, .option, .shift]), true, 7), (588, KeyCombo(0x6F, [.control, .option, .shift, .command]), false, 6)] {
            let desk = try await Desk(isReady: false), text = combo.displayText, mark: CGFloat = isFailing ? 17 : 0
            desk.bench.capabilities.register(.keyConflicts) { _ in KeyConflicts(find: { _ in isFailing ? KeyConflict(combo: combo, reason: "已被占用") : nil }, combo: { _ in combo }) }
            let tab = LayoutTab(model: LayoutSettingsModel(context: desk.bench.settingsContext(for: "windows.layout"), environment: desk.environment))
                .environment(\.shortcutCap) { id in AnyView(KeyCap(text).accessibilityElement().accessibilityIdentifier("cap." + id)) }
            let page = Offscreen.host(tab.frame(maxHeight: .infinity, alignment: .top), width: width, height: 900)
            func names() -> [(title: String, frame: CGRect)] { page.elements.compactMap { element in (element.value as? String).flatMap { titles.contains($0) ? ($0, element.frame) : nil } } }
            func caps() -> [CGRect] { LayoutAction.allCases.compactMap { page.find("cap." + $0.id.rawValue)?.frame } }
            #expect(await eventually { caps().count == 21 && Set(caps().map { $0.midX.rounded() }).count == columns }, "\(width) \(text) \(caps())")
            #expect(names().map(\.title) == titles, "旁白的次序")
            let marked = names().map { CGRect(x: $0.frame.minX - mark, y: $0.frame.minY, width: $0.frame.width + mark, height: $0.frame.height) }
            for frames in [marked, caps()] {
                for (index, frame) in frames.enumerated() {
                    #expect(frame.minX >= 0 && frame.maxX <= width && !frames[(index + 1)...].contains { $0.intersects(frame) }, "\(width) \(text) \(titles[index]) \(frame)")
                    if index > 0 { let last = frames[index - 1]; #expect(index % columns == 0 ? frame.minY > last.maxY : frame.minX > last.minX && abs(frame.midY - last.midY) < 1, "\(width) \(text) \(titles[index])") }
                }
            }
        }
    }
    /// 录入、没录成时登记处暂不报冲突，三角收起，列数不能跟着变；键真的变了才重算。
    @Test func 键没生效时重新录入_列数不变_改好了才重算() async throws {
        let desk = try await Desk(isReady: false), keys = Keys(), id = LayoutAction.firstThird.id
        desk.bench.capabilities.register(.keyConflicts) { _ in
            KeyConflicts(find: { $0 == id && keys.isReported ? KeyConflict(combo: keys.combo, reason: "已被占用") : nil }, combo: { $0 == id ? keys.combo : nil })
        }
        let tab = LayoutTab(model: LayoutSettingsModel(context: desk.bench.settingsContext(for: "windows.layout"), environment: desk.environment))
            .environment(\.shortcutCap) { id in AnyView(KeyCap("⌃⌥←").accessibilityElement().accessibilityIdentifier("cap." + id)) }
        let page = Offscreen.host(tab.frame(maxHeight: .infinity, alignment: .top), width: 408, height: 900)
        func columns() -> Int { Set(LayoutAction.allCases.compactMap { page.find("cap." + $0.id.rawValue)?.frame.midX.rounded() }).count }
        func settle() async { for _ in 0..<5 { page.layOut(width: 408, height: 900); try? await Task.sleep(for: .milliseconds(20)) } }
        #expect(await eventually { columns() == 4 }, "\(columns())")
        for isReported in [false, true, false] {   // 录入、取消、再录入
            keys.isReported = isReported
            await settle()
            #expect(columns() == 4, "\(isReported) \(columns())")
        }
        keys.combo = KeyCombo(0x7C, [.control, .option])   // 录成了别的键
        #expect(await eventually { columns() == 6 }, "\(columns())")
        keys.isReported = true
        #expect(await eventually { columns() == 4 }, "\(columns())")
        desk.fakes.shortcuts.combos[id] = keys.combo; keys.isReported = false   // 还是这个键，重试成功
        #expect(await eventually { columns() == 6 }, "\(columns())")
    }
    @MainActor @Observable final class Keys {
        var isReported = true
        var combo = KeyCombo(0x7B, [.control, .option])
    }
    /// 功能关着、只有一块屏时没有一个「现在有用的键」，淡下去的键帽却照样画着：列数要按画着的算。
    @Test func 英文下最窄的设置窗_键都没有用时键帽也不重叠() async throws {
        let desk = try await Desk(isReady: false)
        desk.bench.capabilities.register(.keyConflicts) { _ in KeyConflicts(find: { _ in nil }, combo: { _ in KeyCombo(0x7C, [.control, .option, .shift]) }) }
        let model = LayoutSettingsModel(context: desk.bench.settingsContext(for: "windows.layout"), environment: desk.environment)
        #expect(model.isKeysOn && LayoutAction.allCases.allSatisfy { model.context.shortcuts.combo(for: $0.id) == nil })
        let tab = LayoutTab(model: model) { $0.label().others[0] }.environment(\.shortcutCap) { id in AnyView(KeyCap("⌃⌥⇧→").accessibilityElement().accessibilityIdentifier("cap." + id)) }
        let page = Offscreen.host(tab.frame(maxHeight: .infinity, alignment: .top), width: 378, height: 900)
        func caps() -> [CGRect] { LayoutAction.allCases.compactMap { page.find("cap." + $0.id.rawValue)?.frame } }
        #expect(await eventually { let caps = caps(); return caps.count == 21 && Set(caps.map { $0.midX.rounded() }).count < 6 }, "\(caps())")
        let frames = caps()
        for (index, frame) in frames.enumerated() { #expect(frame.width > 60 && frame.minX >= 0 && frame.maxX <= 378 && !frames[(index + 1)...].contains { $0.intersects(frame) }, "\(LayoutAction.allCases[index]) \(frame)") }
    }
    /// 窗口缩到最窄，十个按钮仍都在图里、互不重叠。侧栏随语言变宽：中文卡片剩 408，英文只剩 378。
    @Test func 设置窗缩窄时示意图放得下() async throws {
        let desk = try await Desk(isReady: false), page = page(desk, .snap)
        for width: CGFloat in [408, 378] {
            page.layOut(width: width, height: 700)
            let frames = HotZone.allCases.compactMap { page.find("windows.zone.\($0.rawValue)")?.frame }
            #expect(frames.count == 10 && frames.allSatisfy { CGRect(x: 14, y: 0, width: width - 28, height: 700).contains($0) }, "\(width)")
            for (index, frame) in frames.enumerated() { #expect(!frames[(index + 1)...].contains { $0.intersects(frame) }, "\(width) \(HotZone.allCases[index]) \(frame)") }
        }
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
