import AppKit
@testable import Popdo
import SwiftUI
import Testing

/// 设置与首次设置按 Esc 关掉。窗口建好但从不显示，按键直接交给它。
@MainActor @Suite(.serialized) final class 按Esc关窗 {
    private let folder = temporaryFolder(), desk = FakeDesk()
    private var presented: [Bool] = [], outcomes: [FirstRunOutcome] = []
    private lazy var settings = PopdoSettingsWindow(focus: desk.focus, autosaveName: "", onPresented: { [unowned self] in presented.append($0) }) {
        [SidebarEntry("甲", "甲", symbol: "star", section: .general) { TextField("页内输入", text: .constant("")) },
         SidebarEntry("乙", "乙", symbol: "star", section: .feature) { Text("乙页") }]
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func escape(_ window: NSWindow) {
        window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                          characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!)
    }
    private func views<V: NSView>(_ type: V.Type, in view: NSView?) -> [V] { ((view as? V).map { [$0] } ?? []) + (view?.subviews ?? []).flatMap { views(type, in: $0) } }
    private func field(_ window: NSWindow, _ name: String) -> NSTextField? {
        views(NSTextField.self, in: window.contentView).first { $0.isEditable && ($0.accessibilityLabel() == name || $0.placeholderString == name) }
    }

    @Test(arguments: ["列表", "查找", "页内输入"]) func 设置_焦点在哪都关得掉(_ place: String) async throws {
        let window = settings.prepare()
        var target: NSView? { place == "列表" ? views(NSTableView.self, in: window.contentView).first : field(window, place) }
        try #require(await eventually { target != nil })
        try #require(window.makeFirstResponder(target))
        escape(window)
        #expect(presented == [true, false])
    }
    @Test func 设置_有查找词和筛选时_一次退一层_退完才关() async throws {
        let window = settings.prepare(), model = settings.model
        try #require(await eventually { self.field(window, "查找") != nil })
        model.query = "乙"; model.filter = .enabled
        try #require(window.makeFirstResponder(field(window, "查找")))
        escape(window); #expect(model.query.isEmpty && model.filter == .enabled && presented == [true])
        escape(window); #expect(model.filter == .all && presented == [true])
        escape(window); #expect(presented == [true, false])
    }
    @Test func 设置_组词时不关() async throws {
        let window = settings.prepare()
        try #require(await eventually { self.field(window, "查找") != nil })
        window.makeFirstResponder(field(window, "查找"))
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.setMarkedText("ding", selectedRange: NSRange(location: 4, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        window.cancelOperation(nil); #expect(presented == [true])            // 输入法没用掉的 Esc 会传到这里
        window.close()
    }
    @Test func 首次设置_按Esc等于跳过() throws {
        let app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus)
        let first = FirstRunWindow(center: app.center, hotkeys: app.hotkeys, focus: desk.focus) { [unowned self] in outcomes.append($0) }
        escape(first.make())
        #expect(outcomes == [.closed] && first.window == nil)
    }
}
