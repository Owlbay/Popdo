import AppKit
import ApplicationServices
import Contracts

/// 权限的唯一出入口。只在路由执行动作时被调用，启动时不调用 `request`。
@MainActor final class SystemPermissions: PermissionAccess {
    /// 系统的查询与请求。请求会弹出系统自己的窗。
    struct System {
        var isGranted: @MainActor (Permission) -> Bool = SystemPermissions.preflight
        var request: @MainActor (Permission) -> Bool = SystemPermissions.ask
    }
    private let system: System, defaults: UserDefaults, focus: FocusKeeper, open: (URL) -> Void
    /// 正开着的说明窗，同时只有一个。
    private var current: (permission: Permission, alert: NSAlert)?
    private let closed = ChangeSignal()
    /// 参数只为测试：不碰系统授权、用户的偏好与焦点，也不真的打开系统设置。
    init(system: System = System(), defaults: UserDefaults = .standard, focus: FocusKeeper = .shared,
         open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.system = system; self.defaults = defaults; self.focus = focus; self.open = open
    }

    func isGranted(_ permission: Permission) -> Bool { system.isGranted(permission) }
    func wasAsked(_ permission: Permission) -> Bool { defaults.bool(forKey: Self.askedKey(permission)) }
    private static func askedKey(_ permission: Permission) -> String { "host.askedPermission.\(permission.rawValue)" }
    private static func preflight(_ permission: Permission) -> Bool {
        switch permission {
        case .screenCapture: CGPreflightScreenCaptureAccess()
        case .accessibility: AXIsProcessTrusted()
        // 麦克风、语音识别还没有动作会用到，由需要它们的卡（T11、T31）连同用途说明一起补上。
        case .microphone, .speechRecognition: false
        }
    }
    func request(_ permission: Permission, reason: String) async -> Bool {
        // 不叠第二个说明窗，把开着的带到前面。它说的就是这一项，便算说明过了；是别的权限则等它关掉再说明。
        while let current {
            NSApp.comeForward(); current.alert.window.makeKeyAndOrderFront(nil)
            if current.permission == permission { return false }
            await untilClosed()
            if Task.isCancelled { return false }
            if isGranted(permission) { return true }
        }
        // 系统只在第一次请求时弹自己的窗，窗里就有去系统设置的按钮；之后不再弹，才由我们打开系统设置。
        let opensSettings = switch permission {
        case .screenCapture, .accessibility: wasAsked(permission)
        case .microphone, .speechRecognition: true
        }
        let alert = Self.explanation(permission, reason: reason, opensSettings: opensSettings)
        current = (permission, alert)
        defer { current = nil; closed.send() }
        // 要去系统设置时别把焦点还给原应用。
        var isLeaving = false
        let hold = opensSettings ? focus.hold() : nil
        defer { hold?.end(returning: !isLeaving) }
        guard await Prompt.show(alert, focus: focus) == .alertFirstButtonReturn, !Task.isCancelled else { return false }
        defaults.set(true, forKey: Self.askedKey(permission))
        // 第一次由系统弹窗：先把焦点还给原应用，系统的窗再出现在它上面。动作自己的占用此时还在，不会替我们还。
        if !opensSettings { focus.giveBack() }
        if system.request(permission) { return true }
        if opensSettings { openSettings(permission); isLeaving = true }
        return isGranted(permission)
    }
    private static func ask(_ permission: Permission) -> Bool {
        switch permission {
        case .screenCapture: CGRequestScreenCaptureAccess()
        // 常量 kAXTrustedCheckOptionPrompt 是全局可变量，Swift 6 不允许直接引用。
        case .accessibility: AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .microphone, .speechRecognition: false
        }
    }
    /// 等到开着的说明窗关掉，或自己被取消。
    private func untilClosed() async {
        let (turns, out) = AsyncStream<Void>.makeStream()
        let waiting = closed.observe { out.yield() }
        for await _ in turns { break }
        waiting.cancel()
    }
    /// 拒绝之后不会再有失败提示，所以用途和下一步都写在这一个窗里。
    static func explanation(_ permission: Permission, reason: String, opensSettings: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "需要允许「\(permission.title)」"
        let next = opensSettings ? "请在系统设置里打开 MacToolkit 的开关，然后再执行一次。" : "点「继续」后按系统的提示允许。如果没有自动继续，请再执行一次。"
        alert.informativeText = [reason, next].filter { !$0.isEmpty }.joined(separator: "\n\n")
        alert.addButton(withTitle: opensSettings ? "打开系统设置" : "继续")
        alert.addButton(withTitle: "取消")
        return alert
    }
    func openSettings(_ permission: Permission) {
        let pane = switch permission {
        case .screenCapture: "Privacy_ScreenCapture"
        case .accessibility: "Privacy_Accessibility"
        case .microphone: "Privacy_Microphone"
        case .speechRecognition: "Privacy_SpeechRecognition"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { open(url) }
    }
}
