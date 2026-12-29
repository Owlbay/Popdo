import AppKit
@testable import CaptureEditor
import Contracts
import Testing
import ToolkitTestSupport

/// 剪切、复制、粘贴只记下来，不碰用户的剪贴板。
private final class QuietText: NSTextView {
    static var calls: [String] = []
    override func cut(_ sender: Any?) { Self.calls.append("剪切") }
    override func copy(_ sender: Any?) { Self.calls.append("复制") }
    override func paste(_ sender: Any?) { Self.calls.append("粘贴") }
}

/// 贴图画布上的水印：文字框在工具条那扇窗里，画布在另一扇。
@MainActor @Suite(.serialized) struct 贴图上加水印 {
    typealias Opened = (editor: InlineEditor, result: Task<Result<Content, ActionError>, Never>)
    /// 打开画布，按 W 选中水印。
    private func open(_ spot: PinSpot, _ text: String = "", marks: Int = 0) async throws -> Opened {
        spot.component.styles.watermark.text = text
        let opened = try await spot.open()
        for _ in 0..<marks { opened.editor.draw() }
        opened.editor.canvas.select(nil as Mark.ID?)
        opened.editor.type("w")
        await settle(opened.editor)
        try #require(opened.editor.canvas.tool == .watermark)
        return opened
    }
    private func settle(_ editor: InlineEditor) async {
        for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(10)); editor.tools.layoutSubtreeIfNeeded() }
    }
    private func all<V: NSView>(_ type: V.Type, in view: NSView) -> [V] { [view as? V].compactMap(\.self) + view.subviews.flatMap { all(type, in: $0) } }
    private func press(_ name: String, in editor: InlineEditor) throws {
        let button = try #require(all(ClearButton.Button.self, in: editor.tools).first { $0.cell?.accessibilityLabel() == name })
        button.sendAction(button.action, to: button.target)
    }
    private func write(_ text: String, in editor: InlineEditor) throws { try #require(editor.writing).insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
    private func compose(_ text: String, in editor: InlineEditor) throws {
        try #require(editor.writing).setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    private func made(_ opened: Opened) async throws -> ImageRef {
        guard case .image(let image) = try await opened.result.value.get() else { throw ActionError.notAccepted }
        return image
    }

    // MARK: 完成
    @Test func 只加了水印就完成_返回合成图_下一张不自动带上() async throws {
        let spot = try PinSpot(), opened = try await open(spot, "仅供内部")
        #expect(opened.editor.focus == "画布" && spot.component.unsaved.count == 1 && opened.editor.canvas.document.marks.isEmpty)
        opened.editor.done()
        let image = try await made(opened)
        #expect(image.width == 400 && image.height == 300)
        #expect(try image.cgImage().dataProvider!.data! as Data != PinSpot.picture.dataProvider!.data! as Data)
        image.release()
        let next = try await spot.open()
        #expect(next.editor.canvas.tool == .pen && next.editor.canvas.document.watermark == nil && spot.component.styles.watermark.text == "仅供内部")
        next.editor.done()
        if case .success = await next.result.value { Issue.record("什么都没加也交还了图") }
        try await spot.close()
    }
    @Test func 水印没有文字_或关掉了_完成都算取消() async throws {
        let spot = try PinSpot(), blank = try await open(spot)
        blank.editor.done()
        #expect(await blank.result.value == .failure(.cancelled))
        let hidden = try await open(spot, "仅供内部")
        try press("显示水印", in: hidden.editor); hidden.editor.done()
        #expect(await hidden.result.value == .failure(.cancelled))
        try await spot.close()
    }

    // MARK: 打字
    @Test func 没有文字时键盘停在框里_单字母不换工具_Esc回画布_再按才完成() async throws {
        let spot = try PinSpot(), opened = try await open(spot), editor = opened.editor
        try #require(editor.focus == "水印文字" && editor.bar.canBecomeKey)
        editor.type("p"); editor.type("a"); editor.press(.space)
        #expect(editor.canvas.tool == .watermark && editor.canvas.watermark.text == "pa " && editor.canvas.document.watermark?.text == "pa " && editor.focus == "水印文字")
        editor.press(.escape); #expect(editor.focus == "画布" && !editor.bar.canBecomeKey && !editor.isFinishing)
        editor.type("a"); #expect(editor.canvas.tool == .arrow)
        editor.press(.escape); #expect(editor.isFinishing)
        try await made(opened).release()
        try await spot.close()
    }
    @Test func 回车结束输入_Tab走得进框里也走得出来() async throws {
        let spot = try PinSpot(), opened = try await open(spot, "旧字"), editor = opened.editor
        #expect(editor.focus == "画布")
        repeat { editor.press(.tab) } while editor.focus != "水印文字" && editor.focus != "画布"
        try #require(editor.focus == "水印文字")
        try write("新字", in: editor)
        editor.press(.enter); #expect(editor.focus == "画布" && editor.canvas.document.watermark?.text == "新字")
        repeat { editor.press(.tab) } while editor.focus != "水印文字" && editor.focus != "画布"
        editor.press(.tab); #expect(editor.bar.firstResponder is NSSegmentedControl && editor.bar.canBecomeKey)
        editor.press(.escape); #expect(editor.focus == "画布")
        editor.done(); try await made(opened).release()
        try await spot.close()
    }
    @Test func 组字途中不画也不断_Esc只撤拼音_完成时上屏() async throws {
        let spot = try PinSpot(), opened = try await open(spot), editor = opened.editor, text = try #require(editor.writing)
        try write("内", in: editor); try compose("bu", in: editor)
        await settle(editor)                                                      // 工具条刷新一遍，拼音还在
        #expect(text.hasMarkedText() && editor.writing === text && editor.canvas.document.watermark?.text == "内")
        text.doCommand(by: #selector(NSResponder.cancelOperation))
        #expect(!text.hasMarkedText() && text.string == "内" && editor.focus == "水印文字" && !editor.isFinishing)
        try compose("bu", in: editor)
        editor.done(); try await made(opened).release()
        #expect(editor.canvas.document.watermark?.text == "内bu" && spot.component.styles.watermark.text == "内bu")
        try await spot.close()
    }
    @Test(arguments: ["画布拿回键盘", "点到别处"]) func 键盘离开时已打的字不丢(_ way: String) async throws {
        let spot = try PinSpot(), opened = try await open(spot), editor = opened.editor
        try write("内", in: editor); try compose("bu", in: editor)
        if way == "点到别处" { NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: editor.bar) } else { editor.giveKeys(to: editor.panel) }
        #expect(editor.focus == "画布" && editor.canvas.document.watermark?.text == "内bu")
        await settle(editor); #expect(editor.canvas.watermark.text == "内bu")
        editor.done(); try await made(opened).release()
        try await spot.close()
    }
    /// 按钮收得到点击却不拿键盘；换了工具，框撤走，键盘才回画布。
    @Test func 打着字点样式_接着打_换工具后键盘回画布_字都在() async throws {
        let spot = try PinSpot(), opened = try await open(spot), editor = opened.editor
        try write("内", in: editor)
        try press("描边", in: editor); await settle(editor)
        #expect(editor.focus == "水印文字" && editor.canvas.document.watermark?.isOutlined == true)
        try write("部", in: editor)
        editor.canvas.select(Tool.arrow)
        #expect(await eventually { editor.focus == "画布" && !editor.bar.canBecomeKey })
        #expect(editor.canvas.document.watermark?.text == "内部")
        editor.type("r"); #expect(editor.canvas.tool == .rectangle)
        editor.done(); try await made(opened).release()
        try await spot.close()
    }
    @Test func 编辑文字的组合键归框里_没选中文字时才复制整张图() async throws {
        let spot = try PinSpot(), opened = try await open(spot), editor = opened.editor, text = try #require(editor.writing)
        try write("内部", in: editor)
        #expect(editor.command("c"))
        #expect(await eventually { spot.clipboard.writes == [.image] } && editor.focus == "水印文字")
        #expect(editor.command("a") && text.selectedRange() == NSRange(location: 0, length: 2))
        try #require(type(of: text) == NSTextView.self)                           // 换成只记录的，换不成就停，不能真的动剪贴板
        object_setClass(text, QuietText.self); QuietText.calls = []
        defer { object_setClass(text, NSTextView.self) }
        #expect(editor.command("c") && editor.command("x") && editor.command("v") && QuietText.calls == ["复制", "剪切", "粘贴"])
        #expect(spot.clipboard.writes == [.image] && editor.focus == "水印文字")
        editor.done(); try await made(opened).release()
        try await spot.close()
    }
    @Test func 撤销先撤框里的字_撤完只结束输入_不动别的标注() async throws {
        let spot = try PinSpot(), opened = try await open(spot, marks: 1), editor = opened.editor
        try write("内部", in: editor)
        #expect(editor.command("z") && editor.canvas.document.watermark == nil && editor.focus == "水印文字")
        #expect(editor.command("Z", [.command, .shift]) && editor.canvas.document.watermark?.text == "内部")
        editor.command("z"); editor.command("z")
        #expect(editor.focus == "画布" && editor.canvas.document.marks.count == 1)
        editor.command("z"); #expect(editor.canvas.document.marks.isEmpty)
        editor.done(); #expect(await opened.result.value == .failure(.cancelled))
        try await spot.close()
    }
    @Test func 打着字停用_字记着_账上归零() async throws {
        let spot = try PinSpot(), opened = try await open(spot)
        try write("内部", in: opened.editor)
        try await spot.close()
        #expect(await opened.result.value == .failure(.cancelled) && opened.editor.isClosed && spot.component.styles.watermark.text == "内部")
    }

    // MARK: 工具条
    @Test(arguments: [1440, 1024, 800, 700] as [CGFloat]) func 贴图小_屏幕窄_工具条整条在屏内_放不下就收紧(_ width: CGFloat) async throws {
        let spot = try PinSpot(CGRect(x: 520, y: 300, width: 60, height: 45))
        spot.area.size.width = width
        let opened = try await open(spot, "仅供内部"), editor = opened.editor
        #expect(editor.plates.count == 2)
        for plate in editor.plates { #expect(spot.area.contains(editor.place(plate)), "\(width)：\(editor.place(plate))") }
        #expect(editor.bar.frame == editor.place(editor.plates[0]).union(editor.place(editor.plates[1])))
        let field = try #require(all(WatermarkText.Field.self, in: editor.tools).first)
        #expect(width < 1024 ? field.frame.width < 150 : width == 1440 ? field.frame.width == 150 : true, "\(field.frame.width)")
        editor.canvas.select(Tool.arrow); await settle(editor)
        #expect(editor.plates.allSatisfy { spot.area.contains(editor.place($0)) })
        editor.done(); try await made(opened).release()
        try await spot.close()
    }
}
