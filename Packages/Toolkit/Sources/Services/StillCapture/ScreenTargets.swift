import ColorSync
import Contracts
import CoreGraphics
import Foundation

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
    /// 能录的窗口，由前到后，与选区列出的是同一批：含置顶的浮动窗口，不含本应用、桌面层与更高的系统层。
    /// 只读位置与所属应用，不读标题，所以不需要权限。`frame` 是该屏像素坐标，左上原点，伸出屏幕的部分也算。
    public static func windows(on display: ScreenTarget.Display) -> [WindowCandidate] {
        let bounds = CGDisplayBounds(display.id), own = ProcessInfo.processInfo.processIdentifier
        let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]] ?? []
        let found = Dictionary(list.compactMap { info -> (CGWindowID, WindowCandidate)? in
            guard let number = info[kCGWindowNumber] as? CGWindowID, let process = info[kCGWindowOwnerPID] as? Int32,
                  let frame = (info[kCGWindowBounds] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }), frame.intersects(bounds) else { return nil }
            let local = frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY).applying(CGAffineTransform(scaleX: display.scale, y: display.scale))
            return (number, WindowCandidate(window: .init(number: number, processID: process), frame: local))
        }) { first, _ in first }
        return SystemStillCapture.selectable(excluding: own).compactMap { found[$0] }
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
