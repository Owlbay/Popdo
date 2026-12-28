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
    /// 框选之前先圈出指针下的窗口或控件，点一下就选中。松手即确认的取字、翻译不圈：误点一下不该就开工。
    var catches: Bool { mode == .region && !confirmsOnRelease }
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
    /// 这次选区的内容版本：每次选区一个来源，改选即过期，`close()` 即关闭。
    var version: ContentVersion { get }
    /// `target` 由无变有、由有变无或换到另一块屏时发送；拖动过程中不发。工具栏据此增减「录屏」这类只认位置的按钮。
    /// 附属卡挂上、撤掉时也发，这时看 `accessory`。
    var changes: ChangeSignal { get }
    /// 用户正按着鼠标：拖出新选区、移动或改大小，工具栏此时藏着。松手后才为 false，那时 `target` 已是新的。
    /// 按下与松手都不发 `changes`，要用时现读。选好就自己开工的（选区 OCR）等它为 false 再开工。
    var isDragging: Bool { get }
    /// 贴着选区摆放工具栏：避开选区、不出屏、拖动时自动隐藏，视图自身尺寸变化后重新摆放。内容归调用方。
    func attach(_ toolbar: NSView)
    /// 工具栏下方挂着谁的附属卡（见 `SelectionAccessories`），工具栏据此点亮那个按钮；没有卡时为 nil。
    /// 卡在的时候回车归卡的主按钮，Esc 先撤卡。
    var accessory: ActionID? { get }
    /// 用户换了工具，或又点了一次点亮的按钮：撤掉附属卡。没有卡时什么也不做。
    func dismissAccessory()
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
    /// 正让开着，不论是谁让开的（附属卡的接收方也会）。这时写在工具栏里的话用户看不见。
    var isAside: Bool { get }
    /// 在选区层上写一句话，例如这次还没结束、用户又触发了一次截图。工具栏在的时候写在工具栏里更近，不必用它。
    /// - 写在用户正在看的那块屏上（指针或键盘最后所在），用户换屏就跟过去。旁白由这里念一次，调用方不要再念。
    /// - 显示约 4 秒，或到用户选定、改选目标为止；期间再调用换成新的一句，重新计时。
    /// - 与选区自己的提示（如「窗口已关闭，请重新选择」）各占一行，互不遮盖，也不改变选区与键盘焦点。
    /// - 让开期间、收场之后不显示，也不留到恢复之后再补。倒计时期间 `begin` 还没返回，没有会话可写，
    ///   屏幕上由倒计时小窗说明这次截图仍在进行。这些时候由调用方另想办法提醒。
    /// - Returns: 是否显示出来了。
    @discardableResult func notify(_ text: String) -> Bool
    /// 收起选区层与工具栏、释放冻结画面、收起幕布，重复调用无害。
    func close()
}
extension SelectionSession {
    /// 没有拖动这回事的替身不必写。
    public var isDragging: Bool { false }
}

extension Capability where Service == any SelectionService {
    public static var selection: Self { Self("service.selection") }
}
