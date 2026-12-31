import Contracts
import CoreGraphics

struct WindowInfo: Equatable, Sendable {
    let window: ScreenTarget.Window, frame: CGRect
    /// 普通窗口是 0。
    let layer: Int
}
/// 一次批量读到的窗口状况。没有的属性为 nil。
struct WindowTraits: Equatable, Sendable {
    var role, subrole: String?
    var isModal = false, isMinimized = false
    /// 读这一项用的是未公开的属性名，读不到时为 nil，改用别的办法判断。
    var isFullScreen: Bool?
    var canMove = true, canResize = true
    var frame: CGRect
}
enum WindowFault: Error, Equatable {
    /// 权限没了。
    case untrusted
    /// 对不上这扇窗，不猜。
    case notFound
    /// 对方没有在时限内回应。
    case unresponsive
    /// 对方拒绝了每一次写入。
    case refused
    /// 写过了，却读不回来：可能已经照做，也可能稍后才照做。
    case unconfirmed
}

/// 读写别的应用的窗口。实现不持有状态，都会等对方回应，只在后台调用。
protocol WindowSystem: Sendable {
    /// 辅助功能授权。不弹窗，很快。
    var isTrusted: Bool { get }
    /// 屏幕上的窗口，从前往后。
    func onScreen() -> [WindowInfo]
    /// 窗口不在了、编号换了进程都返回 nil；最小化、在别的桌面的仍返回。
    func info(_ window: ScreenTarget.Window) -> WindowInfo?
    /// 这些窗口里还在的。
    func existing(_ windows: Set<ScreenTarget.Window>) -> Set<ScreenTarget.Window>
    /// - Parameter timeout: 等对方回应的秒数。
    func inspect(_ window: ScreenTarget.Window, timeout: Double) async throws(WindowFault) -> WindowTraits
    /// motion 非空时先平滑过渡，最后落位只读回一次，不反复强改（WIN-13）。写过之后才出的错一律是 `.unconfirmed`，别的错都表示没有写进去。
    /// - Parameter stop: 每写一步之前问一次；为真就不再写，已写的不回滚，照常读回。
    func place(_ window: ScreenTarget.Window, _ rect: CGRect, motion: WindowMotion?, resize: Bool, stop: @Sendable () -> Bool) async throws(WindowFault) -> CGRect
}
