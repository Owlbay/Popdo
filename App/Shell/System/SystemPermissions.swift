import AppKit
import ApplicationServices
import Contracts

/// 权限的唯一出入口。只在路由执行动作时被调用，启动时不调用 `request`。
@MainActor final class SystemPermissions: PermissionAccess {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func isGranted(_ permission: Permission) -> Bool {
        switch permission {
        case .screenCapture: CGPreflightScreenCaptureAccess()
        case .accessibility: AXIsProcessTrusted()
        // 麦克风、语音识别还没有动作会用到，由需要它们的卡（T11、T31）连同用途说明一起补上。
        case .microphone, .speechRecognition: false
        }
    }
    func request(_ permission: Permission, reason: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = "需要系统授权"
        alert.informativeText = reason
        alert.addButton(withTitle: "继续")
        alert.addButton(withTitle: "取消")
        // 系统只在第一次请求时弹自己的窗，窗里就有去系统设置的按钮；之后不再弹，才由我们打开系统设置。
        let key = "host.askedPermission.\(permission.rawValue)", asked = defaults.bool(forKey: key)
        // 要去系统设置时别把焦点还给原应用；第一次则先还，系统的窗弹在原应用上面。
        var isLeaving = false
        let hold = asked ? FocusKeeper.shared.hold() : nil
        defer { hold?.end(returning: !isLeaving) }
        guard await Prompt.show(alert) == .alertFirstButtonReturn, !Task.isCancelled else { return false }
        defaults.set(true, forKey: key)
        switch permission {
        case .screenCapture: if CGRequestScreenCaptureAccess() { return true }
        case .accessibility:
            // 常量 kAXTrustedCheckOptionPrompt 是全局可变量，Swift 6 不允许直接引用。
            if AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) { return true }
        case .microphone, .speechRecognition: openSettings(permission); isLeaving = true; return false
        }
        if asked { openSettings(permission); isLeaving = true }
        return isGranted(permission)
    }
    func openSettings(_ permission: Permission) {
        let pane = switch permission {
        case .screenCapture: "Privacy_ScreenCapture"
        case .accessibility: "Privacy_Accessibility"
        case .microphone: "Privacy_Microphone"
        case .speechRecognition: "Privacy_SpeechRecognition"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }
}
