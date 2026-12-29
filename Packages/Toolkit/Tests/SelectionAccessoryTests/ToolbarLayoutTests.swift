import AppKit
@testable import CaptureShot
import Contracts
import Look
@testable import Selection
import Testing
import ToolkitTestSupport

/// 扮演编辑、OCR、翻译、贴图、长截图与录制全开着。标注的两层次序号重叠，与编辑的清单一样。
final class Kit: ScriptedComponent {
    static var script = Script()
    nonisolated static let markup = [("pen", "画笔", "scribble"), ("highlight", "荧光笔", "highlighter"), ("mosaic", "马赛克", "checkerboard.rectangle"), ("redact", "遮挡", "rectangle.fill"),
                                     ("arrow", "箭头", "arrow.up.right"), ("line", "直线", "line.diagonal"), ("rectangle", "矩形", "rectangle"), ("ellipse", "椭圆", "oval"),
                                     ("text", "文字", "t.square"), ("number", "编号", "1.circle"), ("watermark", "水印", "drop"), ("crop", "裁剪", "crop")]
    nonisolated static let others = [("ocr", "OCR", "text.viewfinder"), ("translate", "翻译", "translate"), ("pin", "钉住", "pin")]
    nonisolated static let lives = [("scroll", "长截图", "arrow.up.and.down.text.horizontal"), ("video", "录屏", "video"), ("gif", "录动图", "photo.stack")]
    nonisolated static let manifest = ComponentManifest(id: "test.kit", title: "全部工具", enabledByDefault: true, actions: markup.enumerated().map { index, tool in
        ActionDescriptor(id: ActionID("kit.\(tool.0)"), title: tool.1, symbol: tool.2, accepts: [.image], entries: [.selectionToolbar],
                         placement: index < 4 ? .init(.primary, (index + 1) * 10, .markup) : .init(.more, (index - 3) * 10, .markup))
    } + others.enumerated().map { index, tool in
        ActionDescriptor(id: ActionID("kit.\(tool.0)"), title: tool.1, symbol: tool.2, accepts: [.image], entries: [.selectionToolbar], placement: .init(.primary, 50 + index * 10))
    } + lives.enumerated().map { index, tool in
        ActionDescriptor(id: ActionID("kit.\(tool.0)"), title: tool.1, symbol: tool.2, usesTarget: true, entries: [.selectionToolbar], controls: [.finish], effects: [.startsLiveCapture],
                         placement: .init(.more, 50 + index * 5))
    })
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }

    nonisolated static let names = (markup + others + lives).map(\.1) + ["保存…", "3 秒后重拍", "5 秒后重拍"]
    nonisolated static let ids = (markup + others + lives).map { "kit.\($0.0)" } + ["save", "retake3", "retake5"]
}

/// 工具默认全摆在外面，放不下才收（规格第 10 节）。窗口不上屏。
extension 附属卡 { @MainActor @Suite struct 工具条摆放 {
    /// 条上从左到右，竖线记作「|」。
    private func row(_ table: Table) -> [String] {
        guard let stack = table.button("cancel")?.superview as? NSStackView else { return [] }
        return stack.views.map { $0 is FloatingBarSeparator ? "|" : $0.identifier?.rawValue ?? "?" }
    }
    private func names(_ menu: NSMenu?) -> [String] { menu?.items.flatMap { $0.submenu?.items ?? [$0] }.filter { !$0.isSeparatorItem }.map(\.title) ?? [] }
    private func focused(_ table: Table) -> String? { (table.session?.stages[0].panel.firstResponder as? ToolButton)?.identifier?.rawValue }
    /// 键盘停着的按钮旁写出来的名称。
    private func plate(_ table: Table) -> String? {
        table.bar?.subviews.first { $0 is FloatingPlate && !($0 is FloatingBar) && !$0.isHidden }?.subviews.lazy.compactMap { ($0 as? NSTextField)?.stringValue }.first
    }
    /// 整条连同每个按钮都在屏内，离边至少 10 点。
    private func isInside(_ table: Table) throws -> Bool {
        let overlay = try #require(table.overlay), container = try #require(table.container)
        return overlay.bounds.insetBy(dx: 10, dy: 10).contains(container.frame) && table.buttons.allSatisfy { container.bounds.contains(container.convert($0.bounds, from: $0)) }
    }

    @Test(arguments: [1024.0, 1280, 1512]) func 全部开着时都摆在外面_没有更多(_ width: Double) async throws {
        let table = Table(width: width, with: Kit.self), task = try await table.open()
        let groups = [Kit.ids[..<12], Kit.ids[12..<15], Kit.ids[15..<18], Kit.ids[18...], ["cancel", "copy"]]
        #expect(row(table) == Array(groups.joined(separator: ["|"])))
        #expect(try isInside(table) && table.button("more") == nil && table.container!.frame.width <= 1004)
        #expect(table.buttons.map(\.toolTip) == Kit.names + ["取消（Esc）", "复制（⏎）"])
        #expect(table.buttons.compactMap { (NSAccessibility.unignoredDescendant(of: $0) as? any NSAccessibilityProtocol)?.accessibilityLabel() } == Kit.names + ["取消", "复制"])
        #expect(table.buttons.filter { $0.imagePosition != .imageOnly }.map(\.title) == ["3 秒", "5 秒", "复制 ⏎"])
        // 键盘走得到每一个，停上去写出名称；「复制」自己写着。
        var seen: [String?] = []
        for _ in table.buttons { table.press(48, "\t"); table.layOut(); seen.append(plate(table)) }
        #expect(seen == Kit.names + ["取消（Esc）", nil] && focused(table) == "copy")
        table.press(48, "\t")
        table.escape()
        await table.finish(task)
    }

    @Test(arguments: [280.0, 420, 560, 700, 820, 940]) func 窄屏从末尾收起_一项不少_次序一致(_ width: Double) async throws {
        let table = Table(width: width, with: Kit.self), task = try await table.open()
        let menu = try #require(table.button("more")?.menu), outside = table.buttons.dropLast(3).map { $0.toolTip! }
        #expect(outside + names(menu) == Kit.names && !outside.isEmpty)
        #expect(try isInside(table))
        #expect(table.buttons.suffix(3).map { $0.identifier!.rawValue } == ["more", "cancel", "copy"] && row(table).suffix(4) == ["more", "|", "cancel", "copy"])
        // 收起了标注的话，它们仍是一排图标，排在最前。
        let marks = max(12 - outside.count, 0)
        #expect(menu.items.filter { $0.submenu != nil }.map { $0.submenu!.items.count } == (marks > 0 ? [marks] : []))
        #expect((menu.items[0].submenu?.presentationStyle == .palette) == (marks > 0))
        #expect(menu.items.first?.isSeparatorItem == false && menu.items.last?.isSeparatorItem == false)
        // 收起了也照样按得动。
        table.bench.files.error = .cancelled
        var asked = 0
        table.bench.files.onSave = { asked += 1 }
        if let save = menu.items.firstIndex(where: { $0.keyEquivalent == "s" }) { menu.performActionForItem(at: save) } else { #expect(width > 900); table.click("save") }
        #expect(await eventually { asked == 1 && table.isReady })
        table.escape()
        await table.finish(task)
    }

    @Test func 别的都关掉时只剩一条竖线() async throws {
        let table = Table(width: 1024, with: Kit.self), task = try await table.open()
        try await table.bench.runtime.disable(["test.kit"])
        #expect(row(table) == ["save", "retake3", "retake5", "|", "cancel", "copy"])
        table.escape()
        await table.finish(task)
    }

    @Test func 靠右的选区_小选区_全屏模式_整条都在屏内() async throws {
        let table = Table(width: 1024, height: 640, with: Kit.self), task = try await table.open()
        table.select(CGRect(x: 960, y: 300, width: 60, height: 100))
        #expect(try isInside(table) && table.container?.frame.maxX == 1014)
        table.select(CGRect(x: 40, y: 580, width: 20, height: 20))
        #expect(try isInside(table) && table.container?.frame.maxY == 580 - 14)
        table.escape()
        await table.finish(task)

        let whole = try await table.open("capture.shot.display")
        table.layOut()
        #expect(try isInside(table) && table.container?.frame.maxY == 640 - 18 && abs(table.container!.frame.midX - 512) <= 1)
        table.escape()
        await table.finish(whole)
    }

    /// 焦点停着的那个收进「更多」，或「更多」没了，都不能丢。
    @Test func 收起与放出时焦点停在同一处() async throws {
        let table = Table(width: 600, with: Kit.self), task = try await table.open(), runtime = table.bench.runtime
        for _ in 0..<40 where focused(table) != "more" { table.press(48, "\t") }
        try #require(focused(table) == "more" && names(table.button("more")?.menu).contains("保存…"))
        try await runtime.disable(["test.kit"])
        #expect(table.button("more") == nil && focused(table) == "save")
        try runtime.enable(["test.kit"])
        #expect(focused(table) == "more")
        table.press(48, "\t"); table.press(48, "\t")
        #expect(focused(table) == "copy")
        table.press(48, "\t")
        table.escape()
        await table.finish(task)
    }

    /// 挂上卡时「复制」换成更宽的一个，也不能因此又收起一个工具、条变窄。
    @Test func 多宽的屏挂上卡都不少一个按钮_条不缩() {
        for width in stride(from: 260.0, through: 1024, by: 6) {
            let bar = ShotToolbar(retakes: []) { _ in }
            bar.tools = Kit.manifest.actions.map { Tool($0, .handoff($0.id, mayAsk: false)) }
            let screen = NSView(), stage = Offscreen.host(screen, width: width, height: 200)
            bar.translatesAutoresizingMaskIntoConstraints = false
            screen.addSubview(bar)
            bar.leadingAnchor.constraint(equalTo: screen.leadingAnchor, constant: 10).isActive = true
            bar.topAnchor.constraint(equalTo: screen.topAnchor).isActive = true
            func ids() -> [String] {
                func find(_ view: NSView) -> [String] { view.isHidden ? [] : (view as? ToolButton).map { [$0.identifier!.rawValue] } ?? view.subviews.flatMap(find) }
                return find(bar)
            }
            stage.view.layoutSubtreeIfNeeded()
            let before = ids(), natural = bar.frame.width
            bar.lit = "kit.ocr"
            stage.view.layoutSubtreeIfNeeded()
            #expect(ids() == before && bar.frame.width >= natural && bar.frame.maxX <= width - 10, "宽 \(width)")
        }
    }
} }
