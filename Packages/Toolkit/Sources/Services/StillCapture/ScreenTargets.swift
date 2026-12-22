import ColorSync
import Contracts
import CoreGraphics

/// 屏幕与窗口身份的查询和复核。不截图、不需要权限。
public enum ScreenTargets {
    /// 接到 `CommandRouter.isTargetCurrent`。
    public static func isCurrent(_ target: ScreenTarget) -> Bool {
        switch target {
        case .display(let display), .region(_, let display): return displays().contains(display)
        case .window(let window):
            let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, window.number) as? [[CFString: Any]] ?? []
            // 很多应用关窗只是收起，窗口编号仍在，所以还要看它是否在屏幕上。被别的窗口遮住仍算在屏幕上。
            return list.contains { $0[kCGWindowNumber] as? CGWindowID == window.number
                && $0[kCGWindowOwnerPID] as? Int32 == window.processID && $0[kCGWindowIsOnscreen] as? Bool == true }
        }
    }
    /// 当前全部显示器。
    public static func displays() -> [ScreenTarget.Display] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).compactMap(display)
    }
    private static func display(_ id: CGDirectDisplayID) -> ScreenTarget.Display? {
        guard let mode = CGDisplayCopyDisplayMode(id), mode.width > 0,
              let raw = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
              let uuid = CFUUIDCreateString(nil, raw) as String? else { return nil }
        // 竖放时 mode 的宽高可能与画面相反，所以只用它算比例，尺寸以 bounds 为准。
        let bounds = CGDisplayBounds(id), scale = CGFloat(mode.pixelWidth) / CGFloat(mode.width)
        return .init(id: id, uuid: uuid, pixelWidth: Int((bounds.width * scale).rounded()),
                     pixelHeight: Int((bounds.height * scale).rounded()), scale: scale)
    }
}
