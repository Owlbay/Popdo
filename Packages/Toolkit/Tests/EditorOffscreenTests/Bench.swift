import AppKit
@testable import CaptureEditor
import Contracts
import Look
import Testing
import ToolkitTestSupport

/// 一扇从不显示的编辑窗口：界面、焦点与按键分发是真的，剪贴板与文件是替身。
@MainActor final class Desk {
    let ledger = Ledger(), files = FakeImageFiles(), clipboard: SlowClipboard, handoff: Offers, editor: EditorController
    var canvas: Canvas { editor.canvas }
    var window: EditorWindow { editor.window }

    init(_ tool: Tool = .pen, width: CGFloat = 900, image size: (width: Int, height: Int) = (400, 300), offers: [ActionDescriptor] = [Offers.pin]) throws {
        handoff = Offers(offers)
        _ = NSApplication.shared
        let owner = Owner(component: "capture.editor", ledger: ledger)
        clipboard = SlowClipboard(owner)
        files.owner = owner
        let image = try ImageRef(copying: TestImage.make(width: size.width, height: size.height), scale: 1, owner: owner)
        let canvas = try Canvas(title: "图片 1", fileName: "截图", backdrop: Backdrop(image, owner: owner), tool: tool, target: nil, styles: StyleBook(), owner: owner)
        editor = EditorController(canvas, services: .init(owner: owner, clipboard: clipboard, files: files, handoff: handoff))
        window.setContentSize(CGSize(width: width, height: 500))
        layOut()
        window.makeFirstResponder(editor.view)
    }
    func layOut() { window.contentView?.layoutSubtreeIfNeeded() }
    func resize(_ width: CGFloat) { window.setContentSize(CGSize(width: width, height: 500)); layOut() }
    /// 收掉，并核对账上归零。
    func close() async {
        editor.close()
        await editor.finishWork()
        #expect(ledger.entries().isEmpty)
    }

    // MARK: 键盘
    func press(_ key: Key, _ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) {
        window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                          context: nil, characters: key.text, charactersIgnoringModifiers: key.text, isARepeat: isRepeat, keyCode: key.rawValue)!)
    }
    /// 主菜单里没有的组合键。返回窗口认不认得。
    func combo(_ text: String, _ modifiers: NSEvent.ModifierFlags) -> Bool {
        window.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber,
                                                           context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: 0)!)
    }
    /// 键盘停在哪里：控件的名称，不在控件上就是「画布」「文字」或「窗口」。
    var focus: String {
        switch window.firstResponder {
        case editor.view: "画布"
        case is NSTextView: "文字"
        case let control as NSControl: control is NSSegmentedControl ? "方式" : control.cell?.accessibilityLabel() ?? "没有名称"
        default: "窗口"
        }
    }
    /// 一直按 Tab，直到停在 `name` 上，返回路过的每一站。走完一圈还没有就算没有。
    @discardableResult func tab(to name: String, _ modifiers: NSEvent.ModifierFlags = []) -> [String] {
        var passed: [String] = []
        repeat { press(.tab, modifiers); passed.append(focus) } while passed.last != name && passed.count < 40 && passed.last != "画布"
        return passed
    }
    var bar: TopBar { window.contentView!.subviews.lazy.compactMap { $0 as? TopBar }.first! }
    /// 焦点框现在贴在哪个控件上。
    var ringed: NSView? {
        func find(_ view: NSView) -> NSView? { view is FocusRing ? view.superview : view.subviews.lazy.compactMap(find).first }
        return window.contentView.flatMap(find)
    }
    /// 直接交给画布，不经窗口：没有显示的窗口不分发鼠标。
    func drag(from: CGPoint, to: CGPoint) {
        for (type, point) in [(.leftMouseDown, from), (.leftMouseDragged, to), (.leftMouseUp, to)] as [(NSEvent.EventType, CGPoint)] {
            let event = NSEvent.mouseEvent(with: type, location: editor.view.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            switch type { case .leftMouseDown: editor.view.mouseDown(with: event); case .leftMouseDragged: editor.view.mouseDragged(with: event); default: editor.view.mouseUp(with: event) }
        }
    }
}
enum Key: UInt16 {
    case tab = 48, space = 49, enter = 36, escape = 53
    var text: String { switch self { case .tab: "\t"; case .space: " "; case .enter: "\r"; case .escape: "\u{1b}" } }
}

/// 不特别说明就只有「钉住」一个去处。
@MainActor final class Offers: ActionHandoff {
    /// 故意声明成 `.more`：顶栏不看分层，照样摆在外面。
    static let pin = ActionDescriptor(id: "test.pin", title: "钉住", symbol: "pin", accepts: [.image], entries: [.editorToolbar], placement: .init(.more, 70))
    /// 接手后来源收起，与真实的「钉住」同一声明。
    static let replacing = ActionDescriptor(id: "test.replacing", title: "钉住", symbol: "pin", accepts: [.image], entries: [.editorToolbar], placement: .init(.more, 70), replacesSource: true)
    /// 三个去处都在，与真实的清单同一次序。
    static let all = [("OCR", "text.viewfinder", 50), ("翻译", "translate", 60)].map { title, symbol, order in
        ActionDescriptor(id: ActionID("test.\(symbol)"), title: title, symbol: symbol, accepts: [.image], followsSource: true, entries: [.editorToolbar], placement: .init(.primary, order))
    } + [pin]
    let changes = ChangeSignal(), images: [ActionDescriptor]
    init(_ images: [ActionDescriptor]) { self.images = images }
    private(set) var performed: [ActionID] = []
    var error: ActionError?
    /// 设了就停在这里，直到测试放行。
    var gate: Gate?
    func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor] {
        kind == .image ? images : []
    }
    func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?, target: ScreenTarget?) async throws(ActionError) -> Content {
        performed.append(action)
        await gate?.wait()
        if let error { throw error }
        return .empty
    }
}

/// 设了 `gate` 就停在写入之前，直到测试放行。
@MainActor final class SlowClipboard: Clipboard {
    private let real = FakeClipboard()
    var gate: Gate?
    var error: ActionError?
    var writes: [Content.Kind] { real.writes }
    var image: CGImage? { real.image }
    init(_ owner: Owner) { real.owner = owner }
    func write(_ content: Content) async throws(ActionError) {
        await gate?.wait()
        if let error { throw error }
        try await real.write(content)
    }
    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content { try await real.read(kinds) }
}
