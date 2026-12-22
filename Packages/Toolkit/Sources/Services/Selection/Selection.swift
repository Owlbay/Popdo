import AppKit
import Contracts

public struct SelectionOptions: Sendable, Equatable {
    public enum Mode: Sendable { case region, window, display }
    /// 一次性延时，倒计时结束后才冻结画面。
    public enum Delay: Int, Sendable, CaseIterable { case none = 0, three = 3, five = 5 }
    public var mode: Mode
    public var delay: Delay
    /// true：松手即确认（快速取字）；false：可微调，等回车或工具栏。
    public var confirmsOnRelease: Bool
    public init(mode: Mode, delay: Delay = .none, confirmsOnRelease: Bool = false) {
        self.mode = mode; self.delay = delay; self.confirmsOnRelease = confirmsOnRelease
    }
}

/// 能力 `.selection`。登记时按 Owner 各发一份门面，全应用同时只有一个选区。
@MainActor public protocol SelectionService: AnyObject {
    /// 复核权限、倒计时、冻结画面并显示选区层；返回时画面已冻结，整个过程只采集一次
    /// （窗口模式在用户点定窗口时采集那一扇）。
    /// 已有选区或实时会话抛 `.busy`，倒计时中取消抛 `.cancelled`。抛错时屏幕上不留任何窗口。
    func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession
}

/// 一次选区。由调用方持有直到 `close()`；复制或保存失败时选区仍在，可以重试。
@MainActor public protocol SelectionSession: AnyObject {
    /// 当前选中的位置，尚未选定时为 nil。
    var target: ScreenTarget? { get }
    /// `target` 由无变有、由有变无或换到另一块屏时发送；拖动过程中不发。工具栏据此增减「录屏」这类只认位置的按钮。
    var changes: ChangeSignal { get }
    /// 贴着选区摆放工具栏：避开选区、不出屏、拖动时自动隐藏，视图自身尺寸变化后重新摆放。内容归调用方。
    func attach(_ toolbar: NSView)
    /// 等到回车、松手（confirmsOnRelease）或 `confirm()`。Esc 或 Task 取消抛 `.cancelled`；
    /// 按 Esc 当场收起选区层，此后 `confirmed()` 与 `image()` 一直抛 `.cancelled`，正在出图也不例外。
    /// 断屏、锁屏、休眠抛 `.stale`，之后再等仍抛 `.stale`。可反复等待。
    /// 目标窗口关闭**不抛错**：选区服务撤掉高亮、把 `target` 置 nil 并提示重新选择，这里继续等（CAP-03）。
    func confirmed() async throws(ActionError) -> ScreenTarget
    /// 工具栏按钮与回车走同一个出口。`target` 为 nil 时不起作用。
    func confirm()
    /// 从冻结画面取当前选区的独立合成图，归调用组件持有。整屏底图不对外提供。
    /// 点定后才发现窗口已关闭时抛 `.stale` 并同样回到选择，调用方接着等 `confirmed()` 即可。
    func image() async throws(ActionError) -> ImageRef
    /// 暂时让开：藏起选区层与工具栏、交出键盘焦点，冻结画面与选区保留。选区层盖在菜单栏之上，
    /// 因此弹保存面板、确认框或实时预览之前都要调用，否则它们会被压在下面。
    /// 返回的闭包恢复显示，重复调用或 `close()` 之后调用都无害；做成了就直接 `close()`，不必恢复。
    func stepAside() -> @MainActor () -> Void
    /// 收起选区层与工具栏、释放冻结画面、收起幕布，重复调用无害。
    func close()
}

extension Capability where Service == any SelectionService {
    public static var selection: Self { Self("service.selection") }
}
