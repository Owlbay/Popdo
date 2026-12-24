import AppKit
import ApplicationServices
import AVFoundation
import Contracts

/// 权限的唯一出入口。只在路由执行动作时被调用，启动时不调用 `request`。
@MainActor final class SystemPermissions: PermissionAccess {
    /// 系统的查询与请求。请求会弹出系统自己的窗。
    struct System {
        var isGranted: @MainActor (Permission) -> Bool = SystemPermissions.preflight
        var request: @MainActor (Permission) async -> Bool = SystemPermissions.ask
        /// 系统是否已经替用户记下答复；系统不说的为 nil，由我们自己记。
        var wasAsked: @MainActor (Permission) -> Bool? = SystemPermissions.answered
    }
    private let system: System, defaults: UserDefaults, focus: FocusKeeper, open: (URL) -> Void
    /// 正在说明或请求的那一项，同时只有一个。用户答完、只等系统时说明窗已经收起，alert 为 nil。
    private var current: (permission: Permission, alert: NSAlert?)?
    private let closed = ChangeSignal()
    /// 参数只为测试：不碰系统授权、用户的偏好与焦点，也不真的打开系统设置。
    init(system: System = System(), defaults: UserDefaults = .standard, focus: FocusKeeper = .shared,
         open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.system = system; self.defaults = defaults; self.focus = focus; self.open = open
    }

    func isGranted(_ permission: Permission) -> Bool { system.isGranted(permission) }
    /// 系统说得出就以它为准：重置过授权，或我们的偏好被清掉时，自己记的会对不上。
    func wasAsked(_ permission: Permission) -> Bool { system.wasAsked(permission) ?? defaults.bool(forKey: Self.askedKey(permission)) }
    private static func askedKey(_ permission: Permission) -> String { "host.askedPermission.\(permission.rawValue)" }
    private static func preflight(_ permission: Permission) -> Bool {
        switch permission {
        case .screenCapture: CGPreflightScreenCaptureAccess()
        case .accessibility: AXIsProcessTrusted()
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        // 语音识别还没有动作会用到，由 T31 连同用途说明一起补上。
        case .speechRecognition: false
        }
    }
    private static func answered(_ permission: Permission) -> Bool? {
        switch permission {
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined
        case .screenCapture, .accessibility, .speechRecognition: nil
        }
    }
    func request(_ permission: Permission, reason: String) async -> Bool {
        // 不叠第二个说明窗，把开着的带到前面。它说的就是这一项，便算说明过了；是别的权限则等它关掉再说明。
        while let current {
            if let alert = current.alert { NSApp.comeForward(); alert.window.makeKeyAndOrderFront(nil) }
            if current.permission == permission { return false }
            await untilClosed()
            if Task.isCancelled { return false }
            if isGranted(permission) { return true }
        }
        // 系统只在第一次请求时弹自己的窗，窗里就有去系统设置的按钮；之后不再弹，才由我们打开系统设置。
        let opensSettings = switch permission {
        case .screenCapture, .accessibility, .microphone: wasAsked(permission)
        case .speechRecognition: true
        }
        let alert = Self.explanation(permission, reason: reason, opensSettings: opensSettings)
        current = (permission, alert)
        defer { current = nil; closed.send() }
        // 要去系统设置时别把焦点还给原应用。
        var isLeaving = false
        let hold = opensSettings ? focus.hold() : nil
        defer { hold?.end(returning: !isLeaving) }
        guard await Prompt.show(alert, focus: focus) == Self.proceed, !Task.isCancelled else { return false }
        current?.alert = nil
        defaults.set(true, forKey: Self.askedKey(permission))
        // 第一次由系统弹窗：先把焦点还给原应用，系统的窗再出现在它上面。动作自己的占用此时还在，不会替我们还。
        if !opensSettings { focus.giveBack() }
        if await system.request(permission) { return true }
        // 等系统答复期间动作可能已取消，不再把用户带去系统设置。
        if opensSettings, !Task.isCancelled { openSettings(permission); isLeaving = true }
        return isGranted(permission)
    }
    private static func ask(_ permission: Permission) async -> Bool {
        switch permission {
        case .screenCapture: CGRequestScreenCaptureAccess()
        // 常量 kAXTrustedCheckOptionPrompt 是全局可变量，Swift 6 不允许直接引用。
        case .accessibility: AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        // 与前两项不同，等用户答完系统的窗才返回。
        case .microphone: await AVCaptureDevice.requestAccess(for: .audio)
        case .speechRecognition: false
        }
    }
    /// 等到开着的说明窗关掉，或自己被取消。
    private func untilClosed() async {
        let (turns, out) = AsyncStream<Void>.makeStream()
        let waiting = closed.observe { out.yield() }
        for await _ in turns { break }
        waiting.cancel()
    }
    /// 「继续」或「打开系统设置」。
    static let proceed = NSApplication.ModalResponse(rawValue: 1)
    /// 拒绝之后不会再有失败提示，所以用途和下一步都写在这一个窗里。
    static func explanation(_ permission: Permission, reason: String, opensSettings: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "允许\(permission.title)"
        alert.icon = NSApp.applicationIconImage   // macOS 27 起默认的应用图标不显示，要明给
        // 用途来自组件清单，没写句号的在这里补上，免得和下一句连成一片。
        let purpose = reason.isEmpty || reason.hasSuffix("。") ? reason : reason + "。"
        let next = opensSettings ? "在「\(permission.systemTitle)」里打开。" : ""
        alert.informativeText = [purpose, next].filter { !$0.isEmpty }.joined(separator: "\n")
        if opensSettings { alert.accessoryView = SwitchSample() }
        alert.addButton(withTitle: opensSettings ? "打开系统设置" : "继续").tag = proceed.rawValue
        alert.addButton(withTitle: "以后").keyEquivalent = "\u{1B}"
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

/// 示意系统设置里要打开的那一行：只是一张图，点不了。
private final class SwitchSample: NSView {
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 228, height: 52))
        let icon = NSImageView(image: NSApp.applicationIconImage), name = NSTextField(labelWithString: "一下"), toggle = NSSwitch()
        name.font = .systemFont(ofSize: 13, weight: .medium)
        toggle.state = .on; toggle.controlSize = .small; toggle.refusesFirstResponder = true
        toggle.sizeToFit(); name.sizeToFit()
        icon.frame = NSRect(x: 14, y: 12, width: 28, height: 28)
        name.setFrameOrigin(NSPoint(x: 53, y: (52 - name.frame.height) / 2))
        toggle.setFrameOrigin(NSPoint(x: bounds.width - 14 - toggle.frame.width, y: (52 - toggle.frame.height) / 2))
        toggle.autoresizingMask = .minXMargin
        [icon, name, toggle].forEach(addSubview)
        setAccessibilityElement(true); setAccessibilityRole(.image)
        setAccessibilityLabel("在系统设置里把「一下」的开关打开")
        setAccessibilityChildren([])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.quaternarySystemFill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
    }
}
