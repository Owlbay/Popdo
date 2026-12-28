import AppKit
@testable import CaptureEditor
import Contracts
import Testing
import ToolkitTestSupport

/// 水印工具与样式条：选中就画、记住文字与样式、按键归谁。
@MainActor @Suite(.serialized) struct 水印工具 {
    /// 选中水印工具、样式条已经换好的一扇窗。
    private func desk(_ text: String = "仅供内部", from tool: Tool = .watermark) async throws -> Desk {
        let desk = try Desk(.pen)
        desk.canvas.styles.watermark.text = text
        desk.canvas.select(tool)
        await settle(desk)
        return desk
    }
    private func settle(_ desk: Desk) async {
        for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(10)); desk.layOut() }
    }
    private func all<V: NSView>(_ type: V.Type, in desk: Desk) -> [V] {
        func inside(_ view: NSView) -> [V] { [view as? V].compactMap(\.self) + view.subviews.flatMap(inside) }
        return inside(desk.window.contentView!)
    }
    private func field(_ desk: Desk) throws -> WatermarkText.Field { try #require(all(WatermarkText.Field.self, in: desk).first) }
    private func press(_ name: String, in desk: Desk) throws {
        let button = try #require(all(ClearButton.Button.self, in: desk).first { $0.cell?.accessibilityLabel() == name })
        button.sendAction(button.action, to: button.target)
    }
    private func type(_ text: String, in desk: Desk) throws { try #require(desk.window.firstResponder as? NSTextView).insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
    /// 按字母键，经窗口分发。
    private func key(_ character: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], in desk: Desk) {
        desk.window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: desk.window.windowNumber, context: nil,
                                               characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!)
    }

    // MARK: 选中工具
    @Test func 按W选中_有文字时立即画上算一步_换工具后还留着() async throws {
        let desk = try await desk(from: .arrow), canvas = desk.canvas
        #expect(canvas.document.watermark == nil && !canvas.isDirty)
        key("w", 13, in: desk)
        #expect(canvas.tool == .watermark && canvas.document.watermark == Watermark(text: "仅供内部", size: 24 * canvas.unit) && canvas.isWatermarkOn && canvas.isDirty)
        await settle(desk)
        #expect(desk.focus == "画布")                                                // 有文字就不抢键盘
        canvas.select(Tool.pen); #expect(canvas.document.watermark != nil)
        canvas.undo(); #expect(canvas.document.watermark == nil && !canvas.canUndo && !canvas.isWatermarkOn)
        await desk.close()
    }
    @Test func 选中水印时在图上按下拖动不画东西_点已有的标注照样选中它() async throws {
        let desk = try await desk(from: .pen), canvas = desk.canvas
        desk.drag(from: CGPoint(x: 40, y: 40), to: CGPoint(x: 160, y: 40))
        canvas.select(Tool.watermark)
        let before = canvas.document
        desk.drag(from: CGPoint(x: 200, y: 150), to: CGPoint(x: 300, y: 250)); desk.drag(from: CGPoint(x: 300, y: 200), to: CGPoint(x: 300, y: 200)); desk.drag(from: CGPoint(x: 40, y: 40), to: CGPoint(x: 100, y: 90))
        #expect(canvas.document == before && canvas.tool == .watermark && canvas.draft == nil)
        desk.drag(from: CGPoint(x: 100, y: 40), to: CGPoint(x: 100, y: 40))
        #expect(canvas.selection == before.marks[0].id && canvas.document == before)
        await desk.close()
    }

    // MARK: 样式条
    @Test func 显示开关各算一步_只管这张图_关掉后改样式也不画() async throws {
        let desk = try await desk(), canvas = desk.canvas, mark = try #require(canvas.document.watermark)
        try press("显示水印", in: desk); #expect(canvas.document.watermark == nil && canvas.styles.watermark.text == "仅供内部")
        try press("显示水印", in: desk); #expect(canvas.document.watermark == mark)
        try press("显示水印", in: desk)
        canvas.watermark.ink = .blue
        #expect(canvas.document.watermark == nil && canvas.styles.watermark.ink == .blue)
        canvas.select(Tool.pen); canvas.select(Tool.watermark); #expect(canvas.document.watermark == nil)   // 关掉的不会因为换工具又冒出来
        for expected in [mark, nil, mark, nil] { canvas.undo(); #expect(canvas.document.watermark == expected) }
        #expect(!canvas.canUndo)
        await desk.close()
    }
    @Test func 排法_颜色_描边_大小_疏密_点一下改一样_各算一步() async throws {
        let desk = try await desk(), canvas = desk.canvas
        var expected = try #require(canvas.document.watermark), steps = [expected]
        func step(_ change: (inout Watermark) -> Void, _ body: () throws -> Void) rethrows {
            try body(); change(&expected); steps.append(expected)
            #expect(canvas.document.watermark == expected)
        }
        try step({ $0.isOutlined = true }) { try press("描边", in: desk) }
        try step({ $0.size = 36 * canvas.unit }) { try press("大字", in: desk) }
        try step({ $0.spacing = .dense }) { try press("密", in: desk) }
        try step({ $0.ink = .green }) {
            let menu = try #require(all(InkPicker.Button.self, in: desk).first).menu()
            #expect(menu.items.map(\.title) == Ink.allCases.map(\.title) && menu.items.map(\.state) == [.on] + Array(repeating: .off, count: 7) && menu.items.allSatisfy { $0.image != nil })
            _ = try #require(menu.items[3].target).perform(menu.items[3].action, with: menu.items[3])
        }
        #expect(desk.tab(to: "方式").last == "方式")
        step({ $0.arrangement = .single }) { desk.press(.space) }
        // 疏密只对平铺有效：单条时按不动，键盘也不停。
        await settle(desk)
        let spacings = all(ClearButton.Button.self, in: desk).filter { ["疏", "中", "密"].contains($0.cell?.accessibilityLabel()) }
        #expect(spacings.count == 3 && spacings.allSatisfy { !$0.isEnabled })
        for step in steps.dropLast().reversed() { canvas.undo(); #expect(canvas.document.watermark == step) }
        await desk.close()
    }
    @Test func 拖不透明度只算一步_改到哪里都是整数百分比() async throws {
        let desk = try await desk(), canvas = desk.canvas, slider = try #require(all(NSSlider.self, in: desk).first)
        #expect(slider.doubleValue == 30 && slider.minValue == 10 && slider.maxValue == 100 && slider.toolTip == "不透明度")
        canvas.beginGroup()                                                          // 按下，见 `StyleSlider.Slider.mouseDown`
        for value in [41.3, 60, 72.6] { slider.doubleValue = value; slider.sendAction(slider.action, to: slider.target) }
        canvas.endGroup()
        #expect(canvas.document.watermark?.opacity == 0.73)
        canvas.undo(); #expect(canvas.document.watermark?.opacity == 0.3)
        await settle(desk)
        desk.tab(to: "不透明度"); #expect(desk.focus == "不透明度")
        slider.moveRight(nil); #expect(canvas.watermark.opacity > 0.3)               // 按一次方向键真的动得了
        await desk.close()
    }
    @Test func 大图上大小按比例放大_仍认得出是哪一档() async throws {
        let desk = try Desk(.watermark, image: (5120, 2880)), canvas = desk.canvas
        canvas.watermark.text = "内部"
        #expect(canvas.unit > 1 && canvas.document.watermark?.size == 24 * canvas.unit && canvas.watermark.size == 24)
        canvas.watermark.ink = .blue; #expect(canvas.document.watermark?.size == 24 * canvas.unit)
        await desk.close()
    }

    // MARK: 文字框
    @Test func 没有文字时键盘停在文字框_边打边画_一段算一步() async throws {
        let desk = try await desk(""), canvas = desk.canvas, field = try field(desk)
        #expect(desk.focus == "文字" && field.currentEditor() != nil && canvas.isWatermarkOn && !canvas.isDirty && field.placeholderAttributedString?.string == "输入水印文字")
        key("p", 35, in: desk); key("w", 13, in: desk)                               // 单字母是打字，不换工具
        #expect(canvas.tool == .watermark && canvas.watermark.text == "pw" && canvas.document.watermark?.text == "pw")
        try type("内部", in: desk); #expect(canvas.document.watermark?.text == "pw内部")
        desk.press(.escape); #expect(desk.focus == "画布")                            // Esc 只结束输入
        canvas.undo(); #expect(canvas.document.watermark == nil && !canvas.canUndo && !canvas.isDirty)
        canvas.redo(); #expect(canvas.document.watermark?.text == "pw内部")
        await desk.close()
    }
    @Test func 从截图选区直接打开也停在文字框() async throws {
        let desk = try Desk(.watermark)
        desk.editor.bringForward = {}
        desk.editor.show(cascade: 0)
        await settle(desk)
        #expect(desk.focus == "文字")
        await desk.close()
    }
    @Test func 正在打字时撤销_框里的字跟着变_清空再打仍显示() async throws {
        let desk = try await desk("旧字"), canvas = desk.canvas, field = try field(desk)
        desk.window.makeFirstResponder(field)
        try type("新字", in: desk)                                                    // 走进来时全选着，直接换掉
        #expect(canvas.document.watermark?.text == "新字")
        await settle(desk); desk.editor.undo(); await settle(desk)
        #expect(canvas.document.watermark?.text == "旧字" && field.currentEditor()?.string == "旧字")
        field.currentEditor()?.selectAll(nil); try type("", in: desk)
        #expect(canvas.document.watermark == nil && canvas.isWatermarkOn)
        try type("再来", in: desk); #expect(canvas.document.watermark?.text == "再来")
        // 点别的样式是另一步。
        try press("描边", in: desk)
        canvas.undo(); #expect(canvas.document.watermark?.text == "再来" && canvas.document.watermark?.isOutlined == false)
        canvas.undo(); #expect(canvas.document.watermark?.text == "旧字")
        await desk.close()
    }
    @Test func 只有一行_最多60字() async throws {
        let desk = try await desk(""), canvas = desk.canvas
        try type("甲\n乙" + String(repeating: "字", count: 80), in: desk)
        let expected = "甲 乙" + String(repeating: "字", count: 57)
        #expect(canvas.watermark.text == expected && (desk.window.firstResponder as? NSTextView)?.string == expected)
        await desk.close()
    }
    /// 拼音没上屏时不算内容；这时复制、换工具，按原样上屏，不丢。
    @Test func 组字途中不画_Esc只撤拼音_换工具时上屏() async throws {
        let desk = try await desk(""), canvas = desk.canvas, editor = try #require(desk.window.firstResponder as? NSTextView)
        func compose(_ text: String) { editor.setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)) }
        try type("内", in: desk); compose("bu")
        #expect(canvas.document.watermark?.text == "内")
        editor.doCommand(by: #selector(NSResponder.cancelOperation))
        #expect(!editor.hasMarkedText() && editor.string == "内" && desk.focus == "文字")
        compose("bu"); canvas.select(Tool.pen)
        #expect(canvas.document.watermark?.text == "内bu" && canvas.styles.watermark.text == "内bu")
        await settle(desk)
        #expect(desk.focus == "画布" && canvas.styles.watermark.text == "内bu")
        canvas.undo(); #expect(canvas.document.watermark == nil && !canvas.canUndo)
        await desk.close()
    }
    @Test func Tab走得进文字框也走得出来_回车回画布() async throws {
        let desk = try await desk()
        #expect(desk.tab(to: "不透明度").suffix(14) == ["更多", "复制", "显示水印", "文字", "方式", "颜色", "描边", "小字", "中字", "大字", "疏", "中", "密", "不透明度"])
        desk.tab(to: "文字", .shift)
        key("\u{19}", 48, .shift, in: desk); try #require(desk.focus == "显示水印")      // 真的 ⇧Tab 是这个字符
        desk.press(.tab); try #require(desk.focus == "文字")
        desk.press(.enter); #expect(desk.focus == "画布" && desk.canvas.watermark.text == "仅供内部")
        await desk.close()
    }
    /// 键盘还停在文字框里就关窗，记着的文字也还在。
    @Test func 打着字关掉_文字没丢_窗口与画布都放得掉() async throws {
        weak var editor: EditorController?, canvas: Canvas?, field: NSView?
        var styles: StyleBook?
        try await {
            let desk = try await desk("")
            try type("内部", in: desk); styles = desk.canvas.styles
            editor = desk.editor; canvas = desk.canvas; field = try self.field(desk)
            await desk.close()
        }()
        #expect(await eventually { editor == nil && canvas == nil && field == nil } && styles?.watermark.text == "内部")
    }

    // MARK: 记住
    @Test func 新开的编辑器读回上次的文字与样式_图上没有水印() async throws {
        let bench = Bench(plugin: "capture", EditorComponent.self)
        bench.addHostServices()
        func component() throws -> EditorComponent {
            _ = try bench.runtime.activate("capture.editor")
            return try #require(bench.instance(EditorComponent.self))
        }
        let first = try component(), kept = Watermark(text: "草稿", size: 36, arrangement: .single, ink: .blue, isOutlined: true, spacing: .dense, opacity: 0.55)
        first.styles.watermark = kept
        try await bench.runtime.disable(["capture.editor"]); try bench.runtime.enable(["capture.editor"])
        let second = try component()
        #expect(second !== first && second.styles.watermark == kept)
        let image = try ImageRef(copying: TestImage.make(), scale: 1, owner: bench.ledger.host)
        let canvas = try Canvas(title: "图片 1", fileName: "截图", backdrop: Backdrop(image, owner: bench.ledger.host), tool: .pen, target: nil, styles: second.styles, owner: bench.ledger.host)
        #expect(canvas.document.watermark == nil && !canvas.isDirty && canvas.watermark == kept)
        canvas.close()
    }
    @Test func 存坏的换成认得的() {
        let odd = Watermark(text: "一\n二" + String(repeating: "长", count: 99), size: 300, opacity: 7).checked
        #expect(odd.text.count == 60 && odd.text.hasPrefix("一 二长") && odd.size == 36 && odd.opacity == 1)
        #expect(Watermark.initial.checked == Watermark.initial && Watermark.initial.size == 24 && Watermark.initial.opacity == 0.3 && Watermark.initial.arrangement == .tiled && !Watermark.initial.isOutlined)
    }
}
