import Contracts
import CoreGraphics

/// 最近一次半屏动作。同一扇窗、同一块屏、同一个动作连着来，且窗口还在上次放的地方，才往下走一步（WIN-06）。
struct SizeCycle: Equatable, Sendable {
    var window: ScreenTarget.Window, action: LayoutAction, displayUUID: String
    var frame: CGRect, step: Int

    static func step(after last: SizeCycle?, _ action: LayoutAction, window: ScreenTarget.Window, displayUUID: String, current: CGRect) -> Int {
        guard action.isHalf, let last, last.window == window, last.action == action, last.displayUUID == displayUUID, last.frame.isClose(to: current) else { return 0 }
        return (last.step + 1) % 3
    }
}
