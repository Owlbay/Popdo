import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Contracts

/// 辅助功能对「选中了什么」的回答。
enum ProbedSelection: Sendable, Equatable {
    case text(String)
    /// 原生文本框明确答没有选中。
    case nothing
    /// 读不到、不支持，或那里的回答不可信。
    case unknown
}

/// 取词要问系统、要让系统做的几样。规则在 `SystemSelectedText`，这里只转述。
@MainActor protocol SelectionProbe: AnyObject {
    /// 安全输入开着：有密码框正在输入。
    var isSecureInputOn: Bool { get }
    var front: (pid: pid_t, isSelf: Bool)? { get }
    func selection(in pid: pid_t) async -> ProbedSelection
    /// 向这个应用发一次 ⌘C。
    func copy(in pid: pid_t)
}

@MainActor final class SystemSelectionProbe: SelectionProbe {
    /// 每次问对方最多等这么久，默认要等 6 秒。一共等多久由 `SystemSelectedText` 管。
    private nonisolated static let patience: Float = 0.25
    private nonisolated static let nativeFields: Set = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField"]

    var isSecureInputOn: Bool { IsSecureEventInputEnabled() }
    var front: (pid: pid_t, isSelf: Bool)? {
        NSWorkspace.shared.frontmostApplication.map { ($0.processIdentifier, $0.processIdentifier == getpid()) }
    }
    func selection(in pid: pid_t) async -> ProbedSelection { await Self.read(pid) }
    func copy(in pid: pid_t) { for event in Self.copyKeys() { event.postToPid(pid) } }

    /// 按下与抬起各一次，只带 ⌘：用户手上还按着快捷键的修饰键，不能混进去。
    static func copyKeys() -> [CGEvent] {
        let source = CGEventSource(stateID: .privateState)
        // 键码随布局变，找此刻打得出 C 的那个键。
        let key = (0...UInt16(kVK_ANSI_Grave)).first { KeyCombo($0, []).keyText == "C" } ?? UInt16(kVK_ANSI_C)
        return [true, false].compactMap { isDown in
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = .maskCommand
            return event
        }
    }
    /// - Parameter selected: 没读到是 nil，明确答空是空串。
    nonisolated static func judge(role: String?, selected: String?) -> ProbedSelection {
        guard let selected else { return .unknown }
        if !selected.isEmpty { return .text(selected) }
        return role.map(nativeFields.contains) == true ? .nothing : .unknown
    }

    /// 在后台读：对方卡死时不拖住自己的界面。
    @concurrent private nonisolated static func read(_ pid: pid_t) async -> ProbedSelection {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, patience)
        guard let value = copy(app, kAXFocusedUIElementAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return .unknown }
        let control = value as! AXUIElement
        AXUIElementSetMessagingTimeout(control, patience)   // 只管这一个引用，每个都要设
        return judge(role: copy(control, kAXRoleAttribute) as? String, selected: copy(control, kAXSelectedTextAttribute) as? String)
    }
    private nonisolated static func copy(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}
