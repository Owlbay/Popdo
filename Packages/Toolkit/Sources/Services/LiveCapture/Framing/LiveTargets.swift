import AppKit
import AVFoundation
import Contracts
import StillCapture
import Words

/// 一块屏幕：身份、名称，加上它在 AppKit 全局坐标里的位置。
struct LiveScreen: Equatable {
    var display: ScreenTarget.Display
    var name: String
    var frame: CGRect
    /// 该屏像素范围。
    var limit: CGRect { CGRect(x: 0, y: 0, width: display.pixelWidth, height: display.pixelHeight) }
    /// 像素矩形在 AppKit 全局坐标里的位置。
    func global(_ rect: CGRect) -> CGRect {
        let scale = display.scale
        return CGRect(x: frame.minX + rect.minX / scale, y: frame.maxY - rect.maxY / scale, width: rect.width / scale, height: rect.height / scale)
    }
}
struct LiveWindow: Equatable {
    var window: ScreenTarget.Window
    var app: String
    /// 所在屏的像素坐标，左上原点。
    var frame: CGRect
}
/// 一个目标此刻在哪里、多大。
struct LivePlace: Equatable {
    var screen: LiveScreen, rect: CGRect
    var global: CGRect { screen.global(rect) }
}

/// 从系统读取的几样东西，测试换成假屏幕与手动的钟。
@MainActor struct LiveEnvironment {
    var screens: @MainActor () -> [LiveScreen]
    /// 由前到后，不含本应用。
    var windows: @MainActor (LiveScreen) -> [LiveWindow]
    /// 目标不在了返回 nil。
    var place: @MainActor (ScreenTarget) -> LivePlace?
    /// AppKit 全局坐标。
    var pointer: @MainActor () -> CGPoint
    /// 系统现在用的麦克风，也是打开开关时先选的那一个。
    var defaultMicrophone: @MainActor () -> String?
    var sleep: @MainActor (Duration) async -> Void
    /// 多久看一次目标还在不在、挪到了哪里。系统没有别的应用关窗、移窗的公开通知；只在有会话时才查。
    var check: Duration
    var now: () -> ContinuousClock.Instant = { .now }
    /// 让旁白读出来。
    var announce: (String) -> Void = { text in
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    static let system = LiveEnvironment(
        screens: screens, windows: windows, place: place, pointer: { NSEvent.mouseLocation },
        defaultMicrophone: { AVCaptureDevice.default(for: .audio)?.uniqueID }, sleep: wait, check: .milliseconds(250))

    private static func screens() -> [LiveScreen] {
        let displays = ScreenTargets.displays(), key = NSDeviceDescriptionKey("NSScreenNumber")
        return NSScreen.screens.compactMap { screen in
            let id = (screen.deviceDescription[key] as? NSNumber)?.uint32Value
            return displays.first { $0.id == id }.map { LiveScreen(display: $0, name: screen.localizedName, frame: screen.frame) }
        }
    }
    private static func windows(_ screen: LiveScreen) -> [LiveWindow] {
        ScreenTargets.windows(on: screen.display).map { LiveWindow(window: $0.window, app: name(of: $0.window), frame: $0.frame) }
    }
    static func name(of window: ScreenTarget.Window) -> String { NSRunningApplication(processIdentifier: window.processID)?.localizedName ?? tr(key: .init("window.one", defaultValue: "窗口", comment: "单独一扇窗")) }
    private static func place(_ target: ScreenTarget) -> LivePlace? {
        guard ScreenTargets.isCurrent(target) else { return nil }
        let screens = screens()
        switch target {
        case .display(let display): return screens.first { $0.display == display }.map { LivePlace(screen: $0, rect: $0.limit) }
        case .region(let rect, let display): return screens.first { $0.display == display }.map { LivePlace(screen: $0, rect: rect) }
        case .window(let window):
            // 跨两块屏时算在露出更多的那一块上。
            return screens.compactMap { screen in windows(screen).first { $0.window == window }.map { LivePlace(screen: screen, rect: $0.frame) } }
                .max { a, b in a.visible < b.visible }
        }
    }
    private static func wait(_ duration: Duration) async { try? await Task.sleep(for: duration) }
}
extension LivePlace {
    fileprivate var visible: CGFloat { let part = rect.intersection(screen.limit); return part.isNull ? 0 : part.width * part.height }
}
