import Contracts
import CoreFoundation
@testable import SpeechInsert
import ToolkitTestSupport

extension ElementRef { init(_ name: String) { self.init(raw: name as CFString) } }
extension FrontApp { static let editor = FrontApp(pid: 501, bundleID: "com.apple.TextEdit", name: "文本编辑") }
extension Focus {
    /// 一个普通的文本区，光标在第 3 个字后面。
    static func area(_ location: Int = 3, _ length: Int = 0, window: String? = "窗口", control: String? = "正文", role: String = "AXTextArea", subrole: String? = nil,
                     count: Int? = 10, direct: Bool = true, editable: Bool = true) -> Focus {
        Focus(window: window.map { ElementRef($0) }, control: control.map { ElementRef($0) }, role: role, subrole: subrole,
              caret: Caret(location: location, length: length, count: count), takesSelectedText: direct, takesValue: editable)
    }
}

/// 别的应用的替身：写进来的字真的让光标前移，也能装作没收到。
@MainActor final class FakeProbe: TextTargetProbe {
    var isTrusted = true, canPostKeys = true, isSecureInputOn = false
    var front: FrontApp? = .editor
    var reading = Reading.focus(.area())
    /// 写了之后对方认不认。
    var takesText = true
    /// 设了就停在读的途中。
    var reads = 0, reader: Gate?
    var written: [String] = [], typed: [[String]] = [], target: pid_t?
    private(set) var watchers = 0
    private var changed: (pid_t) -> Void = { _ in }
    var writes: Int { written.count + typed.count }

    func frontChanges(_ body: @escaping @MainActor (pid_t) -> Void) -> Subscription {
        watchers += 1; changed = body
        return Subscription { [weak self] in self?.watchers -= 1 }
    }
    func bringFront(_ app: FrontApp) { front = app; if watchers > 0 { changed(app.pid) } }
    func read(_ app: FrontApp) async -> Reading { reads += 1; let seen = reading; await reader?.wait(); return seen }
    func caret(of control: ElementRef) async -> Caret? { if case .focus(let focus) = reading, focus.control == control { focus.caret } else { nil } }
    func setSelectedText(_ text: String, on control: ElementRef) async { written.append(text); take(text) }
    func type(_ pieces: [String], to pid: pid_t) { typed.append(pieces); target = pid; take(pieces.joined()) }
    /// 光标前移。装作没收到时，测试可以晚一点再调它。
    func take(_ text: String) {
        guard takesText, case .focus(var focus) = reading else { return }
        focus.caret!.location += text.utf16.count
        focus.caret!.count? += text.utf16.count
        reading = .focus(focus)
    }
}
