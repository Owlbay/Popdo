/// 一次调用。入口适配器只填最少字段，`report` 由路由接管。
public struct Invocation: Sendable, Identifiable {
    public let id: InvocationID
    public let action: ActionID
    public let source: EntryID
    /// 组件收到时，图像引用已经记在自己名下：存下来即持有，丢掉即释放。
    public package(set) var input: Content
    /// 输入来自可继续修改的画布时填写；路由只对 `followsSource` 的动作保留它。
    public package(set) var version: ContentVersion?
    public let target: ScreenTarget?
    /// 快捷键触发时由快捷键中心按绑定填：按住还是按一下。别的入口为 nil。
    public let trigger: ActionDescriptor.Trigger?
    /// 报告阶段；停用后的报告会被丢弃。持续动作的**首次报告表示「已经开始」**：
    /// 用户确认预览、采集已在进行时才能调用，发起方收到后就会收掉选区（CAP-05）。
    public package(set) var report: @MainActor @Sendable (SessionStatus) -> Void = { _ in }

    public init(id: InvocationID = InvocationID(), action: ActionID, source: EntryID,
                input: Content = .empty, version: ContentVersion? = nil, target: ScreenTarget? = nil,
                trigger: ActionDescriptor.Trigger? = nil) {
        self.id = id; self.action = action; self.source = source
        self.input = input; self.version = version; self.target = target; self.trigger = trigger
    }
}

/// 一次尚未返回的 `perform`。
public struct Session: Sendable, Identifiable {
    public let id: InvocationID
    public let action: ActionDescriptor
    public let component: ComponentID
    /// nil 表示还没报告过；对持续动作即「还在预览或请求权限」。
    public package(set) var status: SessionStatus?
    /// 开始后已收到「结束」，正在保存、导出。此时暂停、继续、再次结束都不再送达，只能等它完成或取消。
    /// 组件报来停住的时钟、没说暂停，也算收尾。只有同一次调用里从头再来才退得出：之后报来新起的计时（没录到、重新录），或带 `isRestart` 的状态，暂停、继续、结束重新有效。
    public package(set) var isFinishing = false
    package init(id: InvocationID, action: ActionDescriptor, component: ComponentID) {
        self.id = id; self.action = action; self.component = component
    }
    /// 在收尾，不再采集。没带 `isFinishing` 的看时钟：没说暂停却停着，就是收尾。
    public var isWindingUp: Bool { isFinishing || status.map { $0.clock != nil && $0.clock?.runningSince == nil && !$0.paused } == true }
    /// 已经开始，不在收尾。
    public var isUnderway: Bool { status != nil && !isWindingUp }
}

/// 宿主可代发的会话控制。取消不在此列：取消统一走 Task 取消，对任何会话始终可用。
public enum SessionControl: Hashable, Sendable {
    /// 回到已有会话的界面。
    case reveal
    case pause, resume
    /// 正常结束并进入后续（停止录制、松开按键）。首次 `report` 之后只送达一次；
    /// 之前（预览、准备设备时）也可能送达，可以不理会，也可以就此结束，后者须容许开始后再收到一次。
    case finish
}

public struct SessionStatus: Sendable, Equatable {
    public var text: String
    public var fraction: Double?
    public var paused: Bool
    /// 带计时的会话（录制、听写）在开始、暂停、继续、收尾时各报一次。
    public var clock: SessionClock?
    /// 组件自己进入了收尾（从浮条停、到了上限、锁屏）：之后不再收「结束」「暂停」，只能取消。报过一次就一直算，后面的报告不用再带；同一次调用里重新来一遍的，报新起的计时或 `isRestart` 就不算了。
    public var isFinishing: Bool
    /// 这一遍是从头再来的，不在收尾。给不带计时的会话用：重来的那一遍真的开始时报一次，之后的报告不要再带，否则按过「结束」又会退出收尾。与 `isFinishing` 同时为真时按收尾算。
    public var isRestart: Bool
    public init(_ text: String, fraction: Double? = nil, paused: Bool = false, clock: SessionClock? = nil, isFinishing: Bool = false, isRestart: Bool = false) {
        self.text = text; self.fraction = fraction; self.paused = paused; self.clock = clock; self.isFinishing = isFinishing; self.isRestart = isRestart
    }
}

/// 不能执行、没有执行完，都用这一个类型：执行前它是「不可用原因」，执行后它是「非成功终态」。
public enum ActionError: Error, Sendable, Equatable {
    case cancelled
    /// 已停用、正在停止或被隔离。
    case disabled(ComponentID)
    case missing(CapabilityID)
    case needsSetup(String)
    case needsPermission(Permission)
    case busy(ComponentID?, InvocationID?)
    /// 入口、内容类型或作用域不被该动作接受，或动作不存在。
    case notAccepted
    /// 目标、内容版本、会话、图像引用或调用编号已失效；对 `whileLive` 动作表示此刻不适用。
    case stale
    /// 诊断只记录 code。文案面向用户，不得写入日志。
    case failed(FailureCode, String)
}
public enum FailureCode: String, Sendable {
    case capture, clipboard, file, diskFull, image, hotkey, release, internalError, external
    /// 组件已经在自己的界面里交代过：功能页照记，宿主不再弹窗。
    case told
}
