import AppKit
@testable import CaptureEditor
import Look
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 编辑窗口顶栏 {
    private static let tools = Tool.bar.map(\.title), all = tools + ["撤销", "重做", "OCR", "翻译", "钉住", "保存", "更多", "复制"], own = ["复制并继续编辑", "-", "选图片…", "打开剪贴板图片"]
    /// 按打开时的样子摆好，只是不放上屏幕。
    private func opened(_ tool: Tool = .pen, image: (Int, Int) = (300, 200)) throws -> Desk {
        let desk = try Desk(tool, image: image, offers: Offers.all)
        desk.editor.bringForward = {}
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        desk.editor.screens = { [(screen, screen)] }
        desk.editor.show(cascade: 0)
        desk.layOut()
        return desk
    }
    private func buttons(_ desk: Desk) -> [FloatingBarButton] { desk.bar.subviews.compactMap { $0 as? FloatingBarButton }.filter { !$0.isHidden }.sorted { $0.frame.minX < $1.frame.minX } }
    private func names(_ desk: Desk) -> [String] { buttons(desk).compactMap { $0.cell?.accessibilityLabel() } }
    private func menu(_ desk: Desk) -> [String] { desk.bar.menu().items.map { $0.isSeparatorItem ? "-" : $0.title } }

    @Test(arguments: [(300, 200), (680, 5264)]) func 刚打开时全部摆在外面_互不相碰(_ image: (Int, Int)) async throws {
        #expect(Tool.bar == [.select, .pen, .highlight, .mosaic, .redact, .arrow, .line, .rectangle, .ellipse, .text, .number, .watermark, .crop, .measure, .spotlight, .blur, .erase, .cutout, .removeWatermark])
        let desk = try opened(image: image), frames = buttons(desk).map(\.frame)
        #expect(names(desk) == Self.all && menu(desk) == Self.own)
        #expect(desk.bar.bounds.width >= desk.bar.fullWidth && zip(frames, frames.dropFirst()).allSatisfy { $0.maxX < $1.minX } && desk.bar.bounds.contains(frames.last!))
        #expect(buttons(desk).filter { ["保存", "直线"].contains($0.cell?.accessibilityLabel()) }.map(\.toolTip) == ["直线（L）", "保存（⌘S）"])
        await desk.close()
    }
    @Test func 默认宽由按钮算出来_屏幕放不下时以屏幕为限() async throws {
        let desk = try opened(), full = desk.bar.fullWidth
        #expect(desk.window.contentView!.frame.width == full)
        let few = try Desk(); #expect(full - few.bar.fullWidth == 76)   // 少两个去处就窄两个按钮
        func frame(_ room: CGFloat, _ target: CGRect? = nil) -> CGRect {
            let screen = CGRect(x: 0, y: 0, width: room, height: 900)
            return Placement.frame(image: CGSize(width: 300, height: 200), bar: full, target: target, cascade: 0, screens: [(screen, screen)]) { $0 }
        }
        #expect(frame(1440).width == full && frame(800) == CGRect(x: 0, y: 900 / 2 - frame(800).height / 2, width: 800, height: frame(800).height))
        let target = CGRect(x: 600, y: 400, width: 300, height: 200)
        #expect(frame(1440, target).midX == target.midX && frame(1440, target).minY + CanvasScrollView.margins.bottom == target.minY)
        await desk.close(); await few.close()
    }
    @Test func 变窄依次收起附加工具_保存_翻译_识字_钉住_撤销重做_工具_拉宽再原样回来() async throws {
        let desk = try opened(.select)
        let order = Tool.extra.reversed().map { [$0.title] } + [["保存"], ["翻译"], ["OCR"], ["钉住"], ["撤销", "重做"]]
            + Self.tools.dropLast(Tool.extra.count).dropFirst().reversed().map { [$0] }
        desk.window.contentMinSize = .zero
        var folded: [String] = [], narrowing: [CGFloat: [String]] = [:]
        let widths = Array(stride(from: desk.bar.fullWidth, through: 400, by: -4))
        for width in widths {
            desk.resize(width)
            let outside = names(desk), gone = Self.all.filter { !outside.contains($0) }
            narrowing[width] = outside
            #expect(outside == Self.all.filter { !gone.contains($0) } && folded.allSatisfy(gone.contains))   // 次序不变，收起的不会先回来
            folded += gone.filter { !folded.contains($0) }
            // 菜单里一项不少，次序与外面一致。
            let groups = [Self.tools, ["撤销", "重做"], ["OCR", "翻译", "钉住", "保存"]].map { $0.filter(gone.contains).map { $0 == "保存" ? "保存…" : $0 } }
            let sections = groups.prefix(2).filter { !$0.isEmpty } + [groups[2] + ["复制并继续编辑"], ["选图片…", "打开剪贴板图片"]]
            #expect(menu(desk) == Array(sections.joined(separator: ["-"])))
        }
        #expect(folded == Array(order.joined().prefix(folded.count)) && folded.count > 10)
        for width in widths.reversed() { desk.resize(width); #expect(names(desk) == narrowing[width]) }
        #expect(names(desk) == Self.all)
        await desk.close()
    }
    @Test func 收起的工具选中时摆在外面_换掉再收回去() async throws {
        let desk = try opened()
        desk.window.contentMinSize = .zero
        desk.resize(480)
        #expect(!names(desk).contains("椭圆"))
        desk.canvas.select(Tool.ellipse)
        #expect(await eventually { desk.layOut(); return names(desk).suffix(3) == ["椭圆", "更多", "复制"] })
        #expect(!menu(desk).contains("椭圆"))
        desk.canvas.select(Tool.pen)
        #expect(await eventually { desk.layOut(); return !names(desk).contains("椭圆") })
        await desk.close()
    }
    @Test(arguments: [600, 1000] as [CGFloat]) func 保存在外面还是收起_CmdS都有效_裁剪中停用(_ width: CGFloat) async throws {
        let desk = try opened()
        desk.resize(width)
        #expect(names(desk).contains("保存") == (width == 1000) && menu(desk).contains("保存…") == (width == 600))
        func save() -> Bool {
            desk.window.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: desk.window.windowNumber, context: nil,
                                                                    characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1)!)
        }
        #expect(save())
        #expect(await eventually { desk.files.saved.count == 1 && desk.canvas.notice?.text == "已保存" })
        if width == 1000 {
            let button = try #require(buttons(desk).first { $0.cell?.accessibilityLabel() == "保存" })
            button.sendAction(button.action, to: button.target)
            #expect(await eventually { desk.files.saved.count == 2 })
            desk.canvas.select(.crop)
            #expect(await eventually { !button.isEnabled })
        } else {
            desk.canvas.select(.crop)
            #expect(desk.bar.menu().items.first { $0.title == "保存…" }?.isEnabled == false)
        }
        await desk.close()
    }
}
