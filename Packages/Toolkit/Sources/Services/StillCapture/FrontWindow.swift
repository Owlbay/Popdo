import Contracts
import CoreGraphics
import Foundation

extension ScreenTargets {
    /// 此刻最前面的普通窗口，本应用自己的不算。只看编号、层级与所属进程，不截图、不需要权限。
    /// 接到 `HotkeyCenter.target`；菜单与搜索在打开前各取一次。
    public static func frontWindow() -> ScreenTarget? { frontWindow(in: SystemStillCapture.frontToBack(), except: getpid()) }

    /// - Parameter windows: 看得见的窗口，由前到后。
    static func frontWindow(in windows: [(number: CGWindowID, process: pid_t, layer: Int, size: CGSize)], except own: pid_t) -> ScreenTarget? {
        // 菜单、浮层、程序坞不在普通层；1×1 的是有些应用常驻的占位窗口。
        windows.first { $0.layer == Int(CGWindowLevelForKey(.normalWindow)) && $0.process != own && $0.size.width > 1 && $0.size.height > 1 }
            .map { .window(.init(number: $0.number, processID: $0.process)) }
    }
}
