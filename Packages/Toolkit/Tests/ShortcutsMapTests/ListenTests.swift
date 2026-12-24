import AppKit
import Contracts
import KeyDirectory
@testable import ShortcutsMap
import SwiftUI
import Testing
import ToolkitTestSupport

/// 按键查找：撤下与恢复全局键、收键、键块。按键是造出来直接交给面板的，不发给系统。
@MainActor @Suite final class 按键查找 {
    let directory = FakeDirectory([own("窗口截图", down), own("区域截图", area), own("搜索", jay)],
                                  fixed: [fixed("复制", "截图选区", KeyCombo(36)), fixed("关闭", "贴图", KeyCombo(13, .command)), fixed("下一页", "贴图", KeyCombo(121)), fixed("刷新", "贴图", KeyCombo(96))],
                                  system: [system("应用程序窗口", down), system("全屏幕", KeyCombo(3, .control), "窗口", globe: true), system("向前移动", KeyCombo(3, .control), "光标"), system("平铺下半部", down, "窗口", globe: true)])
    let desk: Desk, panel: PretendPanel, model: MapModel
    init() async throws {
        desk = try Desk(directory)
        model = try await desk.open()
        panel = try #require(desk.component.panel as? PretendPanel)
    }
    isolated deinit {}   // 存着窗口，要在主线程拆，见 AppTests 的 `isReleasedOnMain`
    private var pauses: Int { desk.hosts.shortcuts.pauseCount }
    private func event(_ type: NSEvent.EventType, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], repeats: Bool = false) throws -> NSEvent {
        let text = type == .flagsChanged ? "" : code == 13 ? "w" : "x"
        return try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: repeats, keyCode: code))
    }
    /// 与系统同一条路：带 ⌘ 的先问快捷键，没人要才走 `sendEvent`。
    private func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], repeats: Bool = false) throws {
        let event = try event(.keyDown, code, flags, repeats: repeats)
        if flags.contains(.command), panel.performKeyEquivalent(with: event) { return }
        panel.sendEvent(event)
    }
    private func lift(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws { panel.sendEvent(try event(.keyUp, code, flags)) }
    private func modifiers(_ code: UInt16, _ flags: NSEvent.ModifierFlags) throws { panel.sendEvent(try event(.flagsChanged, code, flags)) }
    private func command(_ selector: Selector) -> Bool { panel.control(panel.field, textView: NSTextView(), doCommandBy: selector) }
    private func type(_ text: String) { panel.field.stringValue = text; panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: panel.field)) }
    /// 查到一个键，手已经松开。
    private func look(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws { model.listen(); try press(code, flags); try lift(code, flags) }

    // MARK: 撤下与恢复

    @Test func 收到键当场反查_松手才恢复全局键() throws {
        #expect(!model.isListening && model.canListen && pauses == 0)
        model.listen()
        #expect(model.isListening && pauses == 1)
        try modifiers(59, .control)
        #expect(model.isListening && model.key == nil)                                       // 只有修饰键，继续等
        try press(125, [.control, .function, .numericPad])
        #expect(!model.isListening && model.key == Keystroke(down) && model.query.isEmpty && panel.field.stringValue.isEmpty)
        #expect(model.rows.map(\.title) == ["应用程序窗口", "窗口截图"] && model.selectedTitle == "应用程序窗口" && model.lines.last == MapList.blind)
        #expect(pauses == 1)                                                                 // 手还没离开，这时放回会触发那个动作
        try press(125, [.control, .function, .numericPad], repeats: true)
        #expect(pauses == 1)
        try lift(125, [.control, .function, .numericPad])
        #expect(pauses == 0 && model.key == Keystroke(down))
    }
    @Test func 带Command的收不到松开_修饰键松开也算() throws {
        model.listen()
        try press(38, [.control, .command])
        #expect(model.key == Keystroke(jay) && model.rows.map(\.title) == ["搜索"] && pauses == 1)
        try modifiers(59, .command)
        #expect(pauses == 0)
        // 先松修饰键，主键还按着：它的重复不能收面板。
        model.listen(); try press(53, .option); try modifiers(58, []); try press(53, repeats: true)
        #expect(pauses == 0 && model.key == Keystroke(KeyCombo(53, .option)) && desk.component.panel === panel)
    }
    @Test func 松手没收到_下一次按键时恢复() throws {
        model.listen()
        try press(38, [.control, .command])
        #expect(try !panel.performKeyEquivalent(with: event(.keyDown, 40, .command)))         // 这一下不归按键查找，照常往下传
        #expect(pauses == 0 && model.key == Keystroke(jay))
    }
    @Test func Esc取消_原来查的还在_按着不放也不收面板() throws {
        type("截图")
        let lines = model.lines
        model.listen()
        #expect(model.query == "截图" && model.lines == lines)
        try press(53)
        #expect(!model.isListening && pauses == 0 && model.key == nil && model.query == "截图" && panel.field.stringValue == "截图" && model.lines == lines)
        try press(53, repeats: true)
        #expect(desk.component.panel === panel && model.query == "截图")
        try lift(53)
        #expect(pauses == 0)
        // 已经有键块时取消，键块还在。
        try look(38, [.control, .command])
        model.listen(); try press(53); try lift(53)
        #expect(model.key == Keystroke(jay) && pauses == 0)
    }
    @Test func 收起_失去键盘_都恢复() async throws {
        for isHeard in [false, true] {   // 正在等，或收到了还没松手
            for leave in [{ [desk] in try desk.panel.close() }, { [desk] in try desk.panel.resignKey() }, { [desk] in _ = try await desk.bench.run("shortcuts.map.show") }] as [() async throws -> Void] {
                if desk.component.panel == nil { try await desk.open() }
                let panel = try desk.panel, model = panel.model
                model.listen()
                if isHeard { panel.sendEvent(try event(.keyDown, 125, .control)) }
                #expect(pauses == 1 && model.isListening != isHeard)
                try await leave()
                #expect(pauses == 0 && !model.isListening && model.key == nil && !panel.isVisible)
            }
        }
    }
    @Test(arguments: [false, true]) func 停用也恢复(isHeard: Bool) async throws {
        model.listen()
        if isHeard { try press(125, .control) }
        #expect(pauses == 1 && model.isListening != isHeard)
        try await desk.bench.runtime.disable(["shortcuts.map"])
        #expect(pauses == 0 && desk.bench.ledger.entries().isEmpty)
    }
    @Test func 模型没了就恢复() throws {
        var model: MapModel? = MapModel(directory: directory, front: nil, gate: nil, shortcuts: desk.hosts.shortcuts.service(for: desk.bench.ledger.hostLease().owner), canReveal: false, expanded: [])
        model?.listen()
        #expect(pauses == 1)
        model = nil
        #expect(pauses == 0)
    }
    @Test func 没拿着键盘时不开始() throws {
        panel.hasKeyboard = false
        model.listen()
        #expect(!model.isListening && pauses == 0)
    }
    @Test func 还按着就再点按钮_旧的松手不结束新的一次() throws {
        model.listen(); try press(38, [.control, .command])
        model.listen()
        #expect(model.isListening && pauses == 1)
        try modifiers(59, [])
        #expect(model.isListening && pauses == 1)
        try press(0, [.control, .command]); try modifiers(59, [])
        #expect(model.key == Keystroke(area) && pauses == 0)
    }

    // MARK: 收什么键

    @Test func 面板自己的键也收() throws {
        try look(13, .command)
        #expect(model.key == Keystroke(KeyCombo(13, .command)) && model.rows.map(\.title) == ["关闭"] && desk.component.panel === panel)
        try look(36)
        #expect(model.key == Keystroke(KeyCombo(36)) && model.rows.map(\.title) == ["复制"] && desk.component.panel === panel)
        #expect(model.destination == nil)
        try look(53, .option)                                                                // 带了修饰键的 Esc 是组合键
        #expect(model.key == Keystroke(KeyCombo(53, .option)) && model.message?.title == "没查到")
    }
    @Test func 地球仪键看它自己按没按着() throws {
        try modifiers(63, .function); try modifiers(59, [.function, .control])
        try look(3, [.function, .control])
        #expect(model.key?.displayText == "🌐⌃F" && model.rows.map(\.title) == ["全屏幕"])
        try look(125, [.function, .numericPad, .control])
        #expect(model.key == Keystroke(down, globe: true) && model.rows.map(\.title) == ["平铺下半部"])
        // 翻页键、功能键本来就要按着它才打得出来。
        try look(121, .function); #expect(model.key == Keystroke(KeyCombo(121)) && model.rows.map(\.title) == ["下一页"])
        try look(96, .function); #expect(model.key == Keystroke(KeyCombo(96)) && model.rows.map(\.title) == ["刷新"])
        try modifiers(63, .control)
        try look(3, .control)
        #expect(model.key?.displayText == "⌃F" && model.rows.map(\.title) == ["向前移动"])
        // 按着方向键时别的修饰键变化也带这一位，不算按了地球仪键。
        try modifiers(56, [.shift, .function])
        try look(125, [.function, .numericPad, .control])
        #expect(model.key == Keystroke(down))
    }
    @Test func 专用键与重复的不收_继续等() throws {
        model.listen()
        try press(179); try lift(179)                                                        // 单按一下地球仪键
        try press(49, repeats: true)                                                         // 用空格按下按钮，手还没离开
        #expect(model.isListening && model.key == nil && pauses == 1)
    }

    // MARK: 键块

    @Test func 删除键把键块整块清掉_按着不放不多清() throws {
        for selector in [#selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteWordBackward(_:)), #selector(NSResponder.deleteToBeginningOfLine(_:))] {
            try look(38, [.control, .command])
            #expect(command(selector) && model.key == nil && model.query.isEmpty && model.rows.contains { $0.title == "区域截图" })
            #expect(!command(selector))                                                      // 没有键块时归查找框自己
        }
        // 查的就是 ⌫：还按着时的重复不能把它清掉。
        model.listen(); try press(51); try press(51, repeats: true)
        #expect(model.key == Keystroke(KeyCombo(51)))
    }
    @Test func Esc先清键块_再收起() throws {
        try look(38, [.control, .command])
        #expect(command(#selector(NSResponder.cancelOperation(_:))) && model.key == nil && desk.component.panel === panel)
        _ = command(#selector(NSResponder.cancelOperation(_:)))
        #expect(desk.component.panel == nil)
    }
    @Test func 键块在时打字_先清掉它_打的组合键不变成键块() throws {
        try look(38, [.control, .command])
        type("截")
        #expect(model.key == nil && model.query == "截" && panel.field.stringValue == "截" && model.row("区域截图") != nil && model.row("搜索") == nil)
        type("ctrl down")
        #expect(model.key == nil && model.rows.map(\.title) == ["应用程序窗口", "窗口截图"])
    }
    @Test func 键块在时用输入法打字_一开始组词就清掉它_组词不断() async throws {
        let editor = ComposingEditor()
        editor.isFieldEditor = true
        panel.makeFirstResponder(nil)
        panel.editor = editor
        #expect(panel.makeFirstResponder(panel.field) && panel.firstResponder === editor)
        try look(38, [.control, .command])
        func placeholder() -> String? { panel.contentView?.layoutSubtreeIfNeeded(); return panel.field.placeholderAttributedString?.string }
        #expect(await eventually { placeholder() == "" })                                    // 键块画出来了
        try press(38)
        #expect(model.key == nil && model.query.isEmpty && model.row("区域截图") != nil)
        #expect(await eventually { placeholder() == "动作或按键" })                            // 键块撤走、查找框左移之后，没打完的字还在
        #expect(editor.hasMarkedText() && editor.string == "jie" && panel.firstResponder === editor)
        editor.insertText("截", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!editor.hasMarkedText() && model.key == nil && model.query == "截" && model.row("搜索") == nil)
    }
    @Test func 正在组词时点按钮_先收住没打完的字() throws {
        let editor = try #require(panel.field.currentEditor() as? NSTextView)
        editor.setMarkedText("jie", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        model.listen()
        #expect(model.isListening && !editor.hasMarkedText())
        try press(38, [.control, .command])
        #expect(model.key == Keystroke(jay) && editor.string.isEmpty && panel.firstResponder === editor)
    }
    @Test func 系统后到_键块的结果跟着补全() async throws {
        try panel.close()
        directory.systemGate = Gate()
        let model = try await desk.open(waiting: false), panel = try desk.panel
        model.listen(); panel.sendEvent(try event(.keyDown, 125, .control)); panel.sendEvent(try event(.keyUp, 125, .control))
        #expect(model.rows.map(\.title) == ["窗口截图"])
        directory.systemGate!.open()
        #expect(await eventually { model.rows.map(\.title) == ["应用程序窗口", "窗口截图"] })
        #expect(model.key == Keystroke(down) && pauses == 0)
    }

    // MARK: 界面

    @Test func 输入行的样子_按钮_叉() async throws {
        let page = Offscreen.host(MapView(model: model, field: panel.field))
        func find(_ label: String) -> Offscreen.Element? { page.layOut(); return page.elements.first { $0.label == label || $0.value as? String == label } }
        #expect(find("按下组合键") == nil && find("Esc 取消") == nil && panel.field.placeholderAttributedString?.string == "动作或按键")
        #expect(panel.field.placeholderAttributedString?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .quiet)
        try #require(find("按键查找")).press()
        #expect(model.isListening)
        #expect(await eventually { find("按下组合键") != nil && find("Esc 取消") != nil })
        try #require(find("按键查找")).press()                                               // 再点一次也是取消
        #expect(!model.isListening && pauses == 0)
        try look(38, [.control, .command])
        #expect(await eventually { find("Control Command J") != nil && find("按下组合键") == nil && panel.field.placeholderAttributedString?.string == "" })
        try #require(find("清除这个键")).press()
        #expect(model.key == nil && model.query.isEmpty)
        #expect(await eventually { find("清除这个键") == nil && panel.field.placeholderAttributedString?.string == "动作或按键" })
    }
    @Test func 没有这个能力就没有按钮_其余照常() async throws {
        let desk = try Desk(directory, without: [Capability.shortcuts.id]), model = try await desk.open(), page = Offscreen.host(MapView(model: model, field: NSTextField()))
        #expect(!model.canListen && !page.elements.contains { $0.label == "按键查找" } && model.rows.count > 2)
        model.listen()
        #expect(!model.isListening)
        model.type("ctrl down")
        #expect(model.rows.map(\.title) == ["应用程序窗口", "窗口截图"])
    }
}
