import AppKit
import Contracts
import KeyDirectory
@_spi(Appearance) import Look
@testable import ShortcutsMap
import SwiftUI
import Testing
import ToolkitTestSupport

/// 界面与模型之间的接线：分栏的位置、明暗、旁白、按下。放在从不显示的窗口里。
@MainActor @Suite struct 整表界面 {
    private func show(_ model: MapModel) -> Offscreen { .host(MapView(model: model, field: NSTextField())) }
    private func element(_ page: Offscreen, _ label: String) throws -> Offscreen.Element { try #require(page.elements.first { $0.label == label }, "没有「\(label)」") }

    /// 画出来的与分栏的结果对得上：模型里滚动、左右走行都靠它。
    @Test func 每一行画在分栏说的位置_滚过去跟着挪() async throws {
        let model = try await Desk(面板.many(menu: 面板.wide())).open(), page = show(model), tier = model.layout.tier
        #expect(page.size == model.size && model.layout.scrolls)
        /// 看得见的各栏里，画的与说的对不上的行。
        func wrong() -> [String] {
            page.layOut()
            let frames = Dictionary(page.elements.map { ($0.label, $0.frame) }) { first, _ in first }
            return model.layout.columns.enumerated().dropFirst(model.first).prefix(model.layout.visibleColumns).flatMap { index, column in
                column.items.compactMap { item in
                    guard case .row(let id) = item.kind, let row = model.row(id: id), row.isSelectable else { return nil }
                    guard let frame = frames[row.spoken] else { return "没有 \(row.name)" }
                    let x = SheetLayout.padding + CGFloat(index) * tier.columnWidth - model.offset + 8
                    return abs(frame.minX - x) < 1 && abs(frame.minY - SheetLayout.padding - item.y) < 1 && abs(frame.height - item.height) < 1 && abs(frame.width - tier.columnWidth + 16) < 1 ? nil : "\(row.name) \(frame)"
                }
            }
        }
        #expect(wrong() == [])
        model.showMore()
        #expect(model.first > 0)
        #expect(await eventually { wrong() == [] }, "\(wrong().prefix(3))")
    }
    @Test func 每一行念全_按下前往_没有去处的不前往() async throws {
        let directory = FakeDirectory([own("区域截图", area), own("窗口截图", down)], fixed: [fixed("复制", "截图选区", KeyCombo(36))], system: [system("应用程序窗口", down)])
        let desk = try Desk(directory), model = try await desk.open(), page = show(model), rows = model.allRows.filter(\.isSelectable)
        #expect(rows.count == 4)
        for row in rows { #expect(try element(page, row.spoken).role == .button, "\(row.name)") }
        try element(page, #require(model.row("复制 · 截图选区")).spoken).press()
        #expect(model.selectedName == "复制 · 截图选区" && desk.component.panel != nil && desk.hosts.reveal.targets.isEmpty && directory.opened.isEmpty)
        try element(page, #require(model.row("区域截图")).spoken).press()
        #expect(desk.hosts.reveal.targets == [.shortcut("demo.区域截图")] && desk.component.panel == nil)
    }
    @Test func 每组一个标题_末尾那句也念() async throws {
        let model = try await Desk(列表.clash()).open(), page = show(model), labels = page.labels
        for title in model.groups.compactMap(\.title) { #expect(labels.contains(title), "\(title)") }
        #expect(page.elements.contains { $0.value as? String == MapList.blind })
    }
    @Test func 底栏的几样按得动() async throws {
        let model = try await Desk(面板.many(menu: 面板.wide())).open(), page = show(model), more = try #require(model.more)
        try element(page, more).press()
        #expect(model.first > 0)
        try element(page, "1 个快捷键没生效").press()
        #expect(model.selectedName == "窗口截图")
        #expect(await eventually { page.layOut(); return page.labeled("去修改") != nil && page.labeled("1 个快捷键没生效") == nil })
    }

    // MARK: 明暗

    /// 一行键那一段里最深的一点，0 是黑。
    private func darkest(_ name: String, _ model: MapModel, _ page: Offscreen, name part: Bool = false) throws -> CGFloat {
        let image = NSBitmapImageRep(cgImage: page.image(on: .white)), frame = try element(page, #require(model.row(name)).spoken).frame, split = frame.minX + model.layout.tier.modifierWidth + 28
        var least: CGFloat = 1
        for x in Int(part ? split : frame.minX) * 2..<Int(part ? frame.maxX : split) * 2 { for y in Int(frame.minY + 3) * 2..<Int(frame.maxY - 3) * 2 {
            if let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) { least = min(least, color.redComponent) }
        } }
        return least
    }
    @Test func 不能用的键和名称都灰_被盖住的只有键淡() async throws {
        let model = try await Desk(FakeDirectory([own("搜索", jay)], menu: [menu("粘贴", "编辑", on: KeyCombo(9, .command)), menu("拷贝", "编辑", on: KeyCombo(8, .command), isEnabled: false), menu("查找", "编辑", on: jay)])).open(), page = show(model)
        let shades = try ["粘贴", "拷贝", "查找"].map { [try darkest($0, model, page), try darkest($0, model, page, name: true)].map { $0 < 0.25 } }
        #expect(shades == [[true, true], [false, false], [false, true]])
    }
    @Test func 查找时没命中的变淡_命中的有底色_都不挪地方() async throws {
        let model = try await Desk(面板.many()).open(), page = show(model), before = try element(page, #require(model.row("动作 2")).spoken).frame
        model.type("动作 2")
        #expect(await eventually { page.layOut(); return (try? darkest("动作 1", model, page)) ?? 0 > 0.6 })
        #expect(try darkest("动作 2", model, page) < 0.25 && element(page, #require(model.row("动作 2")).spoken).frame == before)
        let image = page.image(on: .white), corner = TestImage.pixel(image, Int(before.maxX - 12) * 2, Int(before.midY) * 2), other = try element(page, #require(model.row("动作 1")).spoken).frame
        #expect(corner != TestImage.pixel(image, Int(other.maxX - 12) * 2, Int(other.midY) * 2))
    }
    /// 「重试」随时能点，与底栏的说明一样灰就像停用了。
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func 没读完时_底栏的重试不发灰(_ look: NSAppearance.Name) async throws {
        let directory = 面板.many()
        directory.outcome = .loaded(name: "画板", partial: true)
        let model = try await Desk(directory).open(), page = Offscreen.host(MapView(model: model, field: NSTextField()), width: nil, look), image = page.image()
        let place = try element(page, "重试").frame, quiet = (look == .aqua ? Theme.all[0].light : Theme.all[0].dark).quiet.nsColor
        let grey = [quiet.redComponent, quiet.greenComponent, quiet.blueComponent].map { UInt8(($0 * 255).rounded()) }
        let colors = TestImage.colors(image, in: place.applying(CGAffineTransform(scaleX: 2, y: 2)))
        #expect(colors.count > 5 && !colors.contains(grey))
    }

    // MARK: 名称与键

    @Test func 名称_悬停给全名与所在菜单() async throws {
        let model = try await Desk(FakeDirectory([own("区域截图", area)], menu: [menu("合并所选图层", "排列", "图层", on: down)])).open()
        for (title, hint) in [("合并所选图层", "合并所选图层\n排列 › 图层"), ("区域截图", "区域截图")] {
            let row = try #require(model.row(title)), page = Offscreen.host(HStack { RowName(row: row) })
            _ = page.elements   // 看过一次才建旁白的树
            #expect(helps(page.view) == [hint], "\(title)")
        }
    }
    private func helps(_ node: NSObject) -> [String] {
        func read(_ name: String) -> Any? { node.responds(to: Selector((name))) ? node.value(forKey: name) : nil }
        return [read("accessibilityHelp") as? String].compactMap(\.self).filter { !$0.isEmpty } + (read("accessibilityChildren") as? [NSObject] ?? []).flatMap(helps)
    }
    /// 四个修饰键最宽，放不下就会伸进左边那一栏。
    @Test func 四个修饰键每一档都放得下() {
        for tier in SheetLayout.Tier.allCases {
            let width = Offscreen.host(Text(verbatim: "⌃⌥⇧⌘").font(.system(size: tier.rowFont)).tracking(1).fixedSize()).size.width
            #expect(width <= tier.modifierWidth, "\(tier) \(width)")
        }
    }
}
