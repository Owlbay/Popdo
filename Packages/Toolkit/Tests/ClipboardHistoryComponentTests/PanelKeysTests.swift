import AppKit
@testable import ClipboardHistory
import Contracts
import Foundation
import Testing
import ToolkitTestSupport

/// 窗口壳怎么分发按键。窗口从不显示，真的拿到键盘与失去焦点在 AppTests 的「剪贴板历史接入」里。
@MainActor @Suite final class 面板按键 {
    private let rig: Rig
    private var panel: HistoryPanel!, model: HistoryPanelModel!
    private var closed = 0
    init() throws { _ = NSApplication.shared; rig = try Rig() }
    isolated deinit {}   // 存着窗口，要在主线程拆，见 AppTests 的 `isReleasedOnMain`

    /// 从新到旧：第二条、图、第一条（带格式）。
    private func open() async throws -> (HistoryComponent, NSTextView) {
        let history = try await rig.start()
        rig.feed.copy(PasteboardSnapshot(text: "第一条", rich: ["public.rtf": Data("{\\rtf1}".utf8)]), types: ["public.rtf"]); await rig.tick()
        rig.clock.advance(1); rig.feed.copy(Rig.image()); await rig.tick()
        rig.clock.advance(1); await rig.copy("第二条")
        model = HistoryPanelModel(history); panel = HistoryPanel(model)
        model.onFinish = { [weak self] in self?.panel.close() }
        panel.onClose = { [weak self] in self?.closed += 1; self?.model.close() }
        model.open()
        await rig.settle()
        #expect(model.rows.map(\.title) == ["第二条", "40 × 20", "第一条"] && panel.makeFirstResponder(panel.field) && !panel.isVisible)
        return (history, try #require(panel.field.currentEditor() as? NSTextView))
    }
    /// 照应用的分法：带 ⌘ 的走快捷键，其余交给窗口。
    @discardableResult private func press(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) throws -> Bool {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                         context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        if modifiers.contains(.command) { return panel.performKeyEquivalent(with: event) }
        panel.sendEvent(event)
        return true
    }
    private var written: [[PasteboardWrite]] { rig.feed.board.withLock { $0.written } }

    @Test func 回车复制并收起_带格式() async throws {
        _ = try await open()
        try press(125, "\u{F701}"); try press(125, "\u{F701}")
        #expect(model.selected?.title == "第一条")
        try press(126, "\u{F700}"); #expect(model.selected?.title == "40 × 20")
        try press(125, "\u{F701}")
        try press(36, "\r"); await rig.settle()
        #expect(closed == 1 && written.map { $0.map { Set($0.data.keys) } } == [[["public.utf8-plain-text", "public.rtf"]]])
    }
    @Test func Shift回车只写文字() async throws {
        _ = try await open()
        try press(125, "\u{F701}"); try press(125, "\u{F701}")
        try press(36, "\r", .shift); await rig.settle()
        #expect(closed == 1 && written == [[PasteboardWrite(["public.utf8-plain-text": Data("第一条".utf8)])]])
    }
    @Test func 收藏_删除_编辑各认各的键() async throws {
        _ = try await open()
        #expect(try !press(14, "e", .command))      // 文字没有「编辑」，不吞掉
        #expect(try press(2, "d", .command)); await rig.settle()
        #expect(model.rows[0].isFavorite && model.selected?.title == "40 × 20")
        rig.handoff.offered = [ActionDescriptor(id: "capture.editor.open", title: "编辑", symbol: "pencil")]
        #expect(try !press(2, "d", [.command, .shift]) && !press(14, "e", [.command, .option]))      // 多带一个修饰键就不是它
        model.select(1); await rig.settle()
        #expect(try press(51, "\u{7F}", .command)); await rig.settle()
        #expect(model.rows.map(\.title) == ["第二条", "40 × 20"] && closed == 0)
        #expect(try press(14, "e", .command)); await rig.settle()
        #expect(rig.handoff.performed.map(\.action) == ["capture.editor.open"])
    }
    /// 结果没回来时按键都不算，但也不能漏进输入框：⌘⌫ 在那里会删掉搜索词。回车等结果。
    @Test func 换词后马上按键_不落在旧行上_搜索词还在() async throws {
        let (history, _) = try await open()
        model.type("第一")
        for (code, characters) in [(UInt16(51), "\u{7F}"), (2, "d"), (14, "e"), (40, "k")] { #expect(try press(code, characters, .command)) }
        try press(36, "\r", .shift)
        #expect(model.query == "第一" && model.actionIndex == nil)
        await rig.settle()
        #expect(try await history.rows([], nil, onlyFavorites: false).map(\.isFavorite) == [false, false, false])
        #expect(closed == 0 && written.isEmpty && model.rows.map(\.title) == ["第一条"])
        model.type("第"); try press(36, "\r"); await rig.settle()
        #expect(closed == 1 && written.map { $0.map { $0.data["public.utf8-plain-text"] } } == [[Data("第二条".utf8)]])
    }
    @Test func 换词后按回车再按Esc_不复制() async throws {
        _ = try await open()
        model.type("第一"); try press(36, "\r"); try press(53, "\u{1B}")
        await rig.settle()
        #expect(closed == 1 && written.isEmpty)
    }
    @Test func CmdK展开后上下键走动作_Esc先收动作再收面板() async throws {
        _ = try await open()
        #expect(try press(40, "k", .command) && model.actionIndex == 0)
        try press(125, "\u{F701}")
        #expect(model.actionIndex == 1 && model.selected?.title == "第二条")
        try press(53, "\u{1B}")
        #expect(model.actionIndex == nil && closed == 0)
        try press(53, "\u{1B}")
        #expect(closed == 1 && written.isEmpty)
        await rig.settle()
    }
    @Test func 输入法组词时按键都交给输入法() async throws {
        let (_, editor) = try await open()
        editor.setMarkedText("bao", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.hasMarkedText())
        for selector in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.moveDown(_:))] {
            #expect(!panel.control(panel.field, textView: editor, doCommandBy: selector))
        }
        for (code, characters) in [(UInt16(40), "k"), (2, "d"), (51, "\u{7F}")] { try press(code, characters, .command) }
        panel.cancelOperation(nil)
        await rig.settle()
        #expect(closed == 0 && model.actionIndex == nil && model.rows.count == 3 && !model.rows[0].isFavorite && written.isEmpty)
        editor.insertText("第一", replacementRange: editor.markedRange()); await rig.settle()
        #expect(model.query == "第一" && model.rows.map(\.title) == ["第一条"])
        #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))) && closed == 1)
        await rig.settle()
    }
    @Test func 失去键盘即收起() async throws {
        _ = try await open()
        panel.resignKey()
        #expect(closed == 1 && written.isEmpty)
        await rig.settle()
    }
}
