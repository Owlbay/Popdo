import CoreGraphics

/// 一块屏。`visible` 已扣掉菜单栏与程序坞。
struct Display: Equatable, Sendable {
    let id: CGDirectDisplayID, uuid: String
    let frame, visible: CGRect
    var isPortrait: Bool { visible.height > visible.width }

    /// `NSScreen` 的矩形以主屏左下为原点，换成 CG 全局坐标。换算只在取屏幕时做这一次。
    static func flipped(_ rect: CGRect, mainHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// 某一刻的全部屏幕。每次命令现取，不缓存。
struct DisplayLayout: Equatable, Sendable { let displays: [Display] }
