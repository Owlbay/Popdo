import Contracts
import CoreGraphics
import Foundation
import ScreenCaptureKit
import Words

/// ScreenCaptureKit 实现。`SCShareableContent` 等类型不是 Sendable，全部留在单个函数内部。
public struct SystemStillCapture: StillCapture {
    private let ownProcess: pid_t
    /// 唯一可以入图的本应用窗口。区域用相对窗口左上角的点，按所在屏幕换算。
    private let includedWindow: @MainActor @Sendable () -> (number: CGWindowID, regions: [CGRect])?
    public init(including window: @escaping @MainActor @Sendable () -> (number: CGWindowID, regions: [CGRect])? = { nil }) {
        ownProcess = ProcessInfo.processInfo.processIdentifier
        includedWindow = window
    }
    /// 真机检查用自己开的窗口当目标，那时传 0，表示不排除任何应用。
    init(ownProcess: pid_t) { self.ownProcess = ownProcess; includedWindow = { nil } }

    public func checkAccess() throws(ActionError) {
        if !CGPreflightScreenCaptureAccess() { throw .needsPermission(.screenCapture) }
    }

    public func canExcludeOwnWindows() async throws(ActionError) -> Bool {
        // 菜单栏图标一直在屏幕上，但它不是要藏的浮窗。
        let status = Int(CGWindowLevelForKey(.statusWindow))
        if !Self.frontToBack().contains(where: { $0.process == ownProcess && $0.layer < status }) { return true }
        // 按应用排除，所以系统的应用清单里得有本应用；没有就只能先把窗口藏起来。
        return try await shareable().applications.contains { $0.processID == ownProcess }
    }

    public func windows(on display: ScreenTarget.Display) async throws(ActionError) -> [WindowCandidate] {
        let content = try await shareable(), bounds = CGDisplayBounds(display.id)
        let included = await includedWindow()
        let order = Dictionary(Self.selectable(excluding: ownProcess, allowing: included?.number).enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return content.windows.compactMap { window -> (Int, WindowCandidate)? in
            guard let rank = order[window.windowID], let app = window.owningApplication, window.frame.intersects(bounds) else { return nil }
            let frame = window.frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
                .applying(CGAffineTransform(scaleX: display.scale, y: display.scale))
            let regions = app.processID == ownProcess && window.windowID == included?.number ? included?.regions ?? [] : []
            let pixels = regions.map { $0.applying(CGAffineTransform(scaleX: display.scale, y: display.scale)).offsetBy(dx: frame.minX, dy: frame.minY) }
            return (rank, WindowCandidate(window: .init(number: window.windowID, processID: app.processID), frame: frame, regions: pixels))
        }.sorted { $0.0 < $1.0 }.map(\.1)
    }

    public func capture(_ target: ScreenTarget) async throws(ActionError) -> CapturedFrame {
        let content = try await shareable()
        guard ScreenTargets.isCurrent(target) else { throw .stale }
        let filter: SCContentFilter, configuration = SCStreamConfiguration(), scale: CGFloat
        switch target {
        case .window(let wanted):
            guard let window = content.windows.first(where: {
                $0.windowID == wanted.number && $0.owningApplication?.processID == wanted.processID
            }) else { throw .stale }
            filter = SCContentFilter(desktopIndependentWindow: window)
            scale = CGFloat(filter.pointPixelScale)
            configuration.width = Int((filter.contentRect.width * scale).rounded())
            configuration.height = Int((filter.contentRect.height * scale).rounded())
        case .display(let wanted), .region(_, let wanted):
            guard let display = content.displays.first(where: { $0.displayID == wanted.id }) else { throw .stale }
            let mine = content.applications.filter { $0.processID == ownProcess }
            let number = await includedWindow()?.number
            let allowed = content.windows.filter { $0.windowID == number && $0.owningApplication?.processID == ownProcess }
            filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: allowed)
            scale = wanted.scale
            configuration.width = wanted.pixelWidth
            configuration.height = wanted.pixelHeight
        }
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true   // 输出尺寸按窗口本身算，带上阴影会被压缩进去
        if Task.isCancelled { throw .cancelled }
        do {
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            return CapturedFrame(image: image, scale: scale)
        } catch { throw Self.map(error) }
    }

    /// 用户能选的窗口，由前到后。置顶便签、画中画在普通层与程序坞之间，也要能选，否则点它会选中背后那扇。
    static func selectable(excluding own: pid_t, allowing number: CGWindowID? = nil) -> [CGWindowID] {
        let layers = Int(CGWindowLevelForKey(.normalWindow))..<Int(CGWindowLevelForKey(.dockWindow))
        // 有些应用常驻一个 1×1 的占位窗口，看不见，却会占去键盘切换的一格。
        return frontToBack().filter { layers.contains($0.layer) && ($0.process != own || $0.number == number) && $0.size.width > 1 && $0.size.height > 1 }.map(\.number)
    }
    /// 看得见的窗口，由前到后。`SCShareableContent.windows` 的头文件没有承诺次序，
    /// 而 CGWindow.h 写明 `kCGWindowListOptionOnScreenOnly` 由前到后，所以以它为准。
    static func frontToBack() -> [(number: CGWindowID, process: pid_t, layer: Int, size: CGSize)] {
        let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.compactMap { info in
            // 全透明的辅助窗口点不到也看不见，不能挡在用户想选的窗口前面。
            guard let number = info[kCGWindowNumber] as? CGWindowID, let process = info[kCGWindowOwnerPID] as? pid_t,
                  info[kCGWindowAlpha] as? Double ?? 1 > 0 else { return nil }
            let bounds = (info[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero
            return (number, process, info[kCGWindowLayer] as? Int ?? 0, bounds.size)
        }
    }
    private func shareable() async throws(ActionError) -> SCShareableContent {
        try checkAccess()
        do { return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) } catch { throw Self.map(error) }
    }
    private static func map(_ error: any Error) -> ActionError {
        if error is CancellationError { return .cancelled }
        if (error as? SCStreamError)?.code == .userDeclined { return .needsPermission(.screenCapture) }
        return .failed(.capture, tr("未能截取屏幕"))
    }
}
