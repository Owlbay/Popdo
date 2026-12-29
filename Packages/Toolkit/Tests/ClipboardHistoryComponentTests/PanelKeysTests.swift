import AppKit
@testable import ClipboardHistory
import Contracts
import Foundation
@_spi(Appearance) import Look
import SwiftUI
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

    private func views(_ view: NSView) -> [RowMenuView] { (view as? RowMenuView).map { [$0] } ?? view.subviews.flatMap(views) }
    /// 各行盖着的那层，从上到下。只排版，不上屏。
    private func rowViews() async -> [RowMenuView] {
        let root = panel.contentView!
        func sorted() -> [RowMenuView] { root.layoutSubtreeIfNeeded(); return views(root).sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY } }
        #expect(await eventually { sorted().count == model.rows.count })
        return sorted()
    }
    private func mouse(_ type: NSEvent.EventType, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    /// 只要菜单，不弹出来。
    private func menu(on view: RowMenuView) throws -> NSMenu? { view.menu(for: try mouse(.rightMouseDown)) }
    private func items(_ menu: NSMenu) -> [NSMenuItem] { menu.items.filter { !$0.isSeparatorItem } }

    @Test func 右键与Control点按落在行上的那层_别的点按穿过去() async throws {
        _ = try await open()
        let view = await rowViews()[1], root = panel.contentView!
        let point = root.superview?.convert(view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil), from: nil) ?? view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let events: [(NSEvent?, Bool)] = [(try mouse(.rightMouseDown), true), (try mouse(.leftMouseDown, .control), true), (try mouse(.leftMouseDown), false), (nil, false)]
        for (event, hits) in events {
            view.event = { event }
            #expect((root.hitTest(point) === view) == hits)
        }
    }
    @Test func 右键菜单与动作逐项相同_先选中那一行() async throws {
        rig.handoff.offered = [ActionDescriptor(id: "capture.editor.open", title: "编辑", symbol: "pencil"), ActionDescriptor(id: "capture.pin.pin", title: "钉住", symbol: "pin")]
        _ = try await open()
        let rows = await rowViews()
        // 文字、图片各一行；图片的动作是展开时现取的。
        for (index, view) in rows.enumerated() {
            let menu = try #require(try menu(on: view)), actions = model.actions
            #expect(model.selection == model.rows[index].id)
            #expect(items(menu).map(\.title) == actions.map(\.title))
            #expect(menu.items.firstIndex { $0.isSeparatorItem } == actions.firstIndex { $0.isApart } && menu.items.count(where: \.isSeparatorItem) == 1)
            #expect(items(menu).map { $0.keyEquivalent.isEmpty ? nil : "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }
                    == actions.map { $0.key.map { key in "\(flags(key).rawValue) \([36: "\r", 14: "e", 2: "d", 51: "\u{8}"][key.keyCode]!)" } })
            #expect(items(menu).map { $0.attributedTitle?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .failure } == actions.map(\.isDestructive))
        }
        rig.handoff.offered = []
        #expect(try items(#require(try menu(on: rows[1]))).map(\.title) == ["复制", "收藏", "删除"])
        await rig.settle()
    }
    private func flags(_ key: KeyCombo) -> NSEvent.ModifierFlags {
        var flags = NSEvent.ModifierFlags()
        if key.modifiers.contains(.command) { flags.insert(.command) }
        if key.modifiers.contains(.shift) { flags.insert(.shift) }
        return flags
    }
    @Test func 右键另一行后动作对着那一行_浮层收起() async throws {
        let (history, _) = try await open()
        #expect(try press(40, "k", .command) && model.actionIndex == 0)
        let menu = try #require(try menu(on: await rowViews()[2]))
        #expect(model.actionIndex == nil && model.selected?.title == "第一条")
        menu.performActionForItem(at: menu.items.count - 1); await rig.settle()
        #expect(try await rig.titles(history) == ["第二条", "40 × 20"])
    }
    /// 菜单开着时那一行没了，选中挪到别处：这时点「删除」不能删掉别的。
    @Test func 菜单开着时换了选中_点了不算() async throws {
        let (history, _) = try await open()
        let menu = try #require(try menu(on: await rowViews()[2]))
        model.select(model.rows[0].id)
        menu.performActionForItem(at: menu.items.count - 1); await rig.settle()
        #expect(try await rig.titles(history).count == 3)
    }
    /// 照真键盘造事件（只造不发）：删除键给的字符与菜单项里写的不是同一个，手填字符对不出来。
    private func typed(_ code: UInt16, _ flags: CGEventFlags) throws -> NSEvent {
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true))
        event.flags = flags
        return try #require(NSEvent(cgEvent: event))
    }
    @Test func 菜单开着时按写出来的键_等于点那一项() async throws {
        let (history, _) = try await open()
        let rows = await rowViews()
        #expect(try #require(try menu(on: rows[2])).performKeyEquivalent(with: try typed(51, .maskCommand))); await rig.settle()
        #expect(try await rig.titles(history) == ["第二条", "40 × 20"])
    }
    @Test func 菜单里ShiftReturn是纯文本那一项() async throws {
        _ = try await open()
        let menu = try #require(try menu(on: await rowViews()[2]))
        #expect(menu.performKeyEquivalent(with: try typed(36, .maskShift))); await rig.settle()
        #expect(written == [[PasteboardWrite(["public.utf8-plain-text": Data("第一条".utf8)])]])
    }
    @Test func 菜单关着时按一次CmdDelete只删一条() async throws {
        let (history, _) = try await open()
        let rows = await rowViews()
        for view in rows { _ = try #require(try menu(on: view)) }   // 菜单生成过了，它的键也不能就此生效
        model.select(model.rows[1].id); await rig.settle()
        #expect(rows.allSatisfy { $0.menu == nil })
        #expect(try press(51, "\u{7F}", .command)); await rig.settle()
        #expect(try await rig.titles(history) == ["第二条", "第一条"])
    }
    @Test func 正在查找时没有菜单() async throws {
        _ = try await open()
        let rows = await rowViews(), selection = model.selection
        model.type("第一")
        #expect(try menu(on: rows[2]) == nil && model.selection == selection)
        await rig.settle()
    }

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
