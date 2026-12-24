import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Contracts

/// 别的应用里的输入位置：读它、写它。规则在 `InsertionRules`，这里只转述系统。
@MainActor protocol TextTargetProbe: AnyObject {
    /// 有没有辅助功能权限、能不能发按键。都只查，不请求。
    var isTrusted: Bool { get }
    var canPostKeys: Bool { get }
    /// 安全输入开着：有密码框正在输入。
    var isSecureInputOn: Bool { get }
    var front: FrontApp? { get }
    /// 有应用来到前台，给出它的进程号。
    func frontChanges(_ body: @escaping @MainActor (pid_t) -> Void) -> Subscription
    func read(_ app: FrontApp) async -> Reading
    func caret(of control: ElementRef) async -> Caret?
    /// 两条写入的路，各只写一次。成不成要靠读回来看。
    func setSelectedText(_ text: String, on control: ElementRef) async
    func type(_ pieces: [String], to pid: pid_t)
}

/// 正式实现。读写辅助功能在后台：对方卡死时不拖住自己的界面。
@MainActor final class SystemTextTargetProbe: TextTargetProbe {
    /// 每次问对方最多等这么久，默认要等 6 秒。
    private nonisolated static let patience: Float = 0.25

    var isTrusted: Bool { AXIsProcessTrusted() }
    var canPostKeys: Bool { CGPreflightPostEventAccess() }
    var isSecureInputOn: Bool { IsSecureEventInputEnabled() }
    var front: FrontApp? {
        NSWorkspace.shared.frontmostApplication.map {
            FrontApp(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier, name: $0.localizedName, isSelf: $0.processIdentifier == getpid())
        }
    }
    func frontChanges(_ body: @escaping @MainActor (pid_t) -> Void) -> Subscription {
        let center = NSWorkspace.shared.notificationCenter
        // 凭据只在主线程取用一次，用来撤销。
        nonisolated(unsafe) let token = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { body(pid) }
        }
        return Subscription { center.removeObserver(token) }
    }

    func read(_ app: FrontApp) async -> Reading { await Self.read(app.pid) }
    func caret(of control: ElementRef) async -> Caret? { await Self.readCaret(control) }
    func setSelectedText(_ text: String, on control: ElementRef) async { await Self.write(text, control) }
    func type(_ pieces: [String], to pid: pid_t) {
        for event in pieces.flatMap(Self.keys) { event.postToPid(pid) }
    }

    /// 按下与抬起各一次。`flags` 清空：用户手上还按着的修饰键不该把字变成快捷键。
    nonisolated static func keys(_ piece: String) -> [CGEvent] {
        let source = CGEventSource(stateID: .privateState), units = Array(piece.utf16)
        return [true, false].compactMap { isDown in
            let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown)
            event?.flags = []
            event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            return event
        }
    }

    // MARK: 辅助功能

    /// 对方没有应答，或拒绝辅助功能。
    private struct Unreachable: Error {}

    @concurrent private nonisolated static func read(_ pid: pid_t) async -> Reading {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, patience)
        do throws(Unreachable) {
            var focus = Focus(window: try element(app, kAXFocusedWindowAttribute), control: try element(app, kAXFocusedUIElementAttribute))
            guard let control = focus.control.map({ $0.raw as! AXUIElement }) else { return .focus(focus) }
            focus.role = try copy(control, kAXRoleAttribute) as? String
            focus.subrole = try copy(control, kAXSubroleAttribute) as? String
            focus.caret = try caret(control)
            focus.takesSelectedText = isSettable(control, kAXSelectedTextAttribute)
            focus.takesValue = isSettable(control, kAXValueAttribute)
            return .focus(focus)
        } catch { return .unreadable }
    }
    @concurrent private nonisolated static func readCaret(_ control: ElementRef) async -> Caret? {
        try? caret(control.raw as! AXUIElement)
    }
    @concurrent private nonisolated static func write(_ text: String, _ control: ElementRef) async {
        // 报错也可能已经写进去（超时），所以不看结果，由调用方读回来核对。
        _ = AXUIElementSetAttributeValue(control.raw as! AXUIElement, kAXSelectedTextAttribute as CFString, text as CFString)
    }

    private nonisolated static func copy(_ element: AXUIElement, _ name: String) throws(Unreachable) -> CFTypeRef? {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(element, name as CFString, &value) {
        case .success: return value
        case .cannotComplete, .apiDisabled, .invalidUIElement: throw Unreachable()
        default: return nil
        }
    }
    private nonisolated static func element(_ parent: AXUIElement, _ name: String) throws(Unreachable) -> ElementRef? {
        guard let value = try copy(parent, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        AXUIElementSetMessagingTimeout(value as! AXUIElement, patience)   // 只管这一个引用，每个都要设
        return ElementRef(raw: value)
    }
    /// 选区读不到就没有光标。只问全文多长，不读内容。
    private nonisolated static func caret(_ control: AXUIElement) throws(Unreachable) -> Caret? {
        guard let value = try copy(control, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
        return Caret(location: range.location, length: range.length, count: try copy(control, kAXNumberOfCharactersAttribute) as? Int)
    }
    private nonisolated static func isSettable(_ element: AXUIElement, _ name: String) -> Bool {
        var answer: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, name as CFString, &answer) == .success && answer.boolValue
    }
}
