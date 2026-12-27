import AppKit
import Contracts
import KeyDirectory
@_spi(Appearance) import Look
@testable import ShortcutsMap
import SwiftUI
import Testing
import ToolkitTestSupport

/// 界面与模型之间的接线：滚动、旁白、按下、键帽变淡。放在从不显示的窗口里。
@MainActor @Suite struct 列表界面 {
    private func show(_ model: MapModel) -> Offscreen { .host(MapView(model: model, field: NSTextField())) }
    private func scroller(_ view: NSView) -> NSScrollView? { (view as? NSScrollView) ?? view.subviews.lazy.compactMap(scroller).first }
    /// 屏幕上真的滚到了哪里。
    private func place(_ page: Offscreen) -> CGFloat? {
        page.layOut()
        return scroller(page.view).map { $0.contentView.bounds.minY + $0.contentInsets.top }
    }
    private func element(_ page: Offscreen, _ label: String) throws -> Offscreen.Element { try #require(page.elements.first { $0.label == label }, "没有「\(label)」") }

    /// 「重试」随时能点，与底栏的说明一样灰就像停用了。
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func 没读完时_底栏的重试不发灰(_ look: NSAppearance.Name) async throws {
        let directory = 面板.many()
        directory.outcome = .loaded(name: "画板", partial: true)
        let model = try await Desk(directory).open()
        model.toggle(.app)
        #expect(await eventually { model.unfinished == "画板" })
        let page = Offscreen.host(MapView(model: model, field: NSTextField()), width: nil, look), image = page.image()
        let place = try element(page, "重试").frame, quiet = (look == .aqua ? Theme.all[0].light : Theme.all[0].dark).quiet.nsColor
        let grey = [quiet.redComponent, quiet.greenComponent, quiet.blueComponent].map { UInt8(($0 * 255).rounded()) }
        let colors = TestImage.colors(image, in: place.applying(CGAffineTransform(scaleX: 2, y: 2)))
        #expect(colors.count > 5 && !colors.contains(grey))
    }
    @Test func 系统后到_真的滚到了模型说的位置() async throws {
        for count in [6, 30] {
            let directory = 面板.many(count)
            directory.systemGate = Gate()
            let model = try await Desk(directory).open(waiting: false), page = show(model)
            #expect(await eventually { place(page) == 0 && page.size.height == model.height })
            #expect(!model.isTouched)
            try model.pick("动作 3")
            directory.systemGate!.open()
            #expect(await eventually { model.snapshot?.hasSystem == true })
            #expect(model.offset > 0)
            #expect(await eventually { place(page) == model.offset && page.size.height == model.height }, "\(count) 行")
        }
    }
    @Test func 用户滚动_模型跟着知道() async throws {
        let model = try await Desk(面板.many(30)).open(), page = show(model)
        #expect(await eventually { place(page) == 0 })
        let view = try #require(scroller(page.view))
        view.contentView.scroll(to: CGPoint(x: 0, y: 200 - view.contentInsets.top))
        view.reflectScrolledClipView(view.contentView)
        #expect(await eventually { place(page) == 200 && model.offset == 200 && model.isTouched })
    }
    @Test func 每一行念全_按下前往_没有去处的不前往() async throws {
        let directory = FakeDirectory([own("区域截图", area), own("窗口截图", down)], fixed: [fixed("复制", "截图选区", KeyCombo(36))], system: [system("应用程序窗口", down)])
        let desk = try Desk(directory), model = try await desk.open(), page = show(model)
        model.toggle(.fixed)
        #expect(await eventually { page.layOut(); return page.elements.contains { $0.label == model.row("复制")?.spoken } })
        #expect(model.rows.count == 4)
        for row in model.rows {
            let found = try element(page, row.spoken)
            #expect(found.role == .button && found.value as? String ?? "" == row.detail, "\(row.title)")
        }
        try element(page, #require(model.row("复制")).spoken).press()
        #expect(model.selectedTitle == "复制" && desk.component.panel != nil && desk.hosts.reveal.targets.isEmpty && directory.opened.isEmpty)
        try element(page, #require(model.row("区域截图")).spoken).press()
        #expect(desk.hosts.reveal.targets == [.shortcut("demo.区域截图")] && desk.component.panel == nil)
    }
    @Test func 组标题念展开与收起_按下收展() async throws {
        let model = try await Desk(面板.many()).open(), page = show(model)
        func state(_ label: String) -> String? { page.layOut(); return page.elements.first { $0.label == label }?.value as? String }
        #expect(await eventually { state("Popdo，5") == "已展开" && state("系统，1") == "已收起" })
        try element(page, "系统，1").press()
        #expect(await eventually { state("系统，1") == "已展开" })
        #expect(model.row("调度中心") != nil)
    }
    @Test func 没在生效的键帽变淡() async throws {
        // 两行的键一样长，只比键帽里最深的一点。第一行选中，不拿来比。
        let model = try await Desk(FakeDirectory([own("搜索", jay), own("甲", area), own("乙", save, .idle)])).open(), page = show(model)
        #expect(await eventually { page.layOut(); return page.elements.contains { $0.label == model.row("乙")?.spoken } })
        let image = NSBitmapImageRep(cgImage: page.image(on: .white))
        func darkest(_ title: String) throws -> CGFloat {
            let frame = try element(page, #require(model.row(title)).spoken).frame
            var least: CGFloat = 1
            for x in Int(frame.maxX - 50) * 2..<Int(frame.maxX - 12) * 2 { for y in Int(frame.minY + 10) * 2..<Int(frame.maxY - 10) * 2 {
                if let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) { least = min(least, color.redComponent) }
            } }
            return least
        }
        let normal = try darkest("甲"), dimmed = try darkest("乙")
        #expect(normal < 0.35 && dimmed > normal + 0.2, "正常 \(normal)，变淡 \(dimmed)")
    }
    @Test func 名称与第二段字_悬停都给两段的全文() async throws {
        let model = try await Desk(FakeDirectory([own("区域截图", area)], menu: [menu("合并所选图层", "排列 › 图层", down)]), expanded: [.app, .own]).open()
        for (title, hint, parts) in [("合并所选图层", "合并所选图层\n排列 › 图层", 2), ("区域截图", "区域截图", 1)] {
            let row = try #require(model.row(title)), page = Offscreen.host(HStack { RowText(row: row, isSelected: false) })
            _ = page.elements   // 看过一次才建旁白的树
            #expect(helps(page.view) == Array(repeating: hint, count: parts), "\(title)")
        }
    }
    /// 名称占满了，第二段只剩一丝时整段不画；还写得出几个字就照常截断。
    @Test func 第二段放不下几个字就不画() async throws {
        let model = try await Desk(FakeDirectory([], menu: [menu("合并所选图层", "排列 › 对齐与分布 › 所选对象", down)]), expanded: [.app]).open()
        let row = try #require(model.row("合并所选图层")), title = Offscreen.host(Text(row.title).font(.system(size: 13)).fixedSize()).size.width
        func shows(_ rest: CGFloat) -> Bool { Offscreen.host(HStack(spacing: 8) { RowText(row: row, isSelected: false) }, width: title + 8 + rest).elements.contains { $0.value as? String == row.detail } }
        #expect([12, 30, 60, 400].map(shows) == [false, false, true, true])
    }
    private func helps(_ node: NSObject) -> [String] {
        func read(_ name: String) -> Any? { node.responds(to: Selector((name))) ? node.value(forKey: name) : nil }
        return [read("accessibilityHelp") as? String].compactMap(\.self).filter { !$0.isEmpty } + (read("accessibilityChildren") as? [NSObject] ?? []).flatMap(helps)
    }
}
