import Contracts
import CoreGraphics

/// 刚采到、未经合成的画面。只在 StillCapture 与 Selection 之间流动；
/// 它不是 `Content`，交接不出去，组件也拿不到。
public struct CapturedFrame: Sendable {
    public let image: CGImage
    /// 每点像素数。
    public let scale: CGFloat
    public init(image: CGImage, scale: CGFloat) { self.image = image; self.scale = scale }
}

public struct WindowCandidate: Sendable, Hashable {
    public let window: ScreenTarget.Window
    /// 该屏像素坐标，左上原点。
    public let frame: CGRect
    /// 本应用直接提供的区域，与 frame 在同一坐标系，无需辅助功能权限。
    public let regions: [CGRect]
    public init(window: ScreenTarget.Window, frame: CGRect, regions: [CGRect] = []) {
        self.window = window; self.frame = frame; self.regions = regions
    }
}

/// 单次静态采集，没有常驻流。只有 Selection 使用，业务组件不直接接触。
/// 约定：每次先查屏幕权限（未授予抛 `.needsPermission(.screenCapture)`），再核对目标仍是原来那个
/// （否则抛 `.stale`），绝不换目标；本应用只允许显式指定的窗口入图。
public protocol StillCapture: Sendable {
    /// 只查权限，不弹窗、不采集。倒计时之前先问一次，免得数完才说没有授权。
    func checkAccess() throws(ActionError)
    /// 过滤器能否排除本应用此刻显示着的窗口。false 时由选区服务先拉上幕布再采（CAP-01）。
    func canExcludeOwnWindows() async throws(ActionError) -> Bool
    /// 可选窗口，由前到后，含置顶的浮动窗口；不含本应用的其他窗口、桌面层，以及程序坞、菜单栏等更高的系统层。
    func windows(on display: ScreenTarget.Display) async throws(ActionError) -> [WindowCandidate]
    /// 传 `.region` 时返回所在整屏，由选区服务自行裁剪。整屏图的像素尺寸与 `Display` 一致。
    func capture(_ target: ScreenTarget) async throws(ActionError) -> CapturedFrame
}
