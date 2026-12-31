import AppKit
import Contracts
import StillCapture

/// 一块屏幕：身份，加上它在 AppKit 全局坐标里的位置。
struct SelectionScreen: Equatable {
    var display: ScreenTarget.Display
    var frame: CGRect
    /// 冻结时系统给出的可用区域，采用 AppKit 全局坐标。未指定时使用整屏。
    var visibleFrame: CGRect?
    /// 仅用于窗口命中。AppKit 左下原点的点换成选区左上原点的像素。
    var windowArea: CGRect {
        guard let visibleFrame else { return limit }
        let local = CGRect(x: visibleFrame.minX - frame.minX, y: frame.maxY - visibleFrame.maxY,
                           width: visibleFrame.width, height: visibleFrame.height)
        return local.applying(CGAffineTransform(scaleX: display.scale, y: display.scale)).intersection(limit)
    }
    /// 该屏像素范围，选区不得超出。
    var limit: CGRect { CGRect(x: 0, y: 0, width: display.pixelWidth, height: display.pixelHeight) }
}

/// 选区从系统读取的几样东西，测试换成假屏幕与手动的钟。
@MainActor struct SelectionEnvironment {
    var screens: () -> [SelectionScreen]
    /// AppKit 全局坐标。
    var pointer: () -> CGPoint
    var isCurrent: (ScreenTarget) -> Bool
    /// 倒计时用的钟。
    var sleep: @MainActor (Duration) async -> Void
    /// 选定窗口后多久看一次它是否还在。系统没有「别的应用关了窗口」的公开通知；只在选定期间才查。
    var windowCheck: Duration
    /// `notify` 的话留多久：十几个字看清楚够用，又不会一直挡着画面。
    var noticeTime = Duration.seconds(4)
    /// 选区层排版、收事件都照常，只是不上屏、不要键盘：整套选区在后台就能测，不打扰正在用电脑的人。
    var isUnseen = false
    var reserveEscape: SelectionCenter.EscapeRegistration = { _ in nil }
    /// 让旁白读出来。
    var announce: (String) -> Void = { text in
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
    /// 窗口里那一点上的控件各占哪块，由内到外，都是该屏像素。读不到时为空，那就只认窗口。
    var elements: @Sendable (CGPoint, ScreenTarget.Window, ScreenTarget.Display) async -> [CGRect] = { _, _, _ in [] }

    static let system = SelectionEnvironment(
        screens: {
            let displays = ScreenTargets.displays(), key = NSDeviceDescriptionKey("NSScreenNumber")
            return NSScreen.screens.compactMap { screen in
                let id = (screen.deviceDescription[key] as? NSNumber)?.uint32Value
                return displays.first { $0.id == id }.map { SelectionScreen(display: $0, frame: screen.frame, visibleFrame: screen.visibleFrame) }
            }
        },
        pointer: { NSEvent.mouseLocation },
        isCurrent: ScreenTargets.isCurrent,
        sleep: wait,
        windowCheck: .milliseconds(500),
        elements: { await ScreenElements.frames(at: $0, of: $1, on: $2) })
    private static func wait(_ duration: Duration) async { try? await Task.sleep(for: duration) }
}

/// typed throws 过不了 Task 与任务组，先装进 Result。
nonisolated(nonsending) func result<Value>(_ body: nonisolated(nonsending) () async throws(ActionError) -> Value) async -> Result<Value, ActionError> {
    do throws(ActionError) { return .success(try await body()) } catch { return .failure(error) }
}
