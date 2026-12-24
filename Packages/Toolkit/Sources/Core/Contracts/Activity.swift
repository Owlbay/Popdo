/// 组件正在做的一件后台的事：常驻监听、后台作业，或被系统暂缓的作业。菜单、功能页、「正在运行」页据此显示。
public struct Activity: Sendable, Identifiable, Equatable {
    public enum State: Sendable, Equatable {
        case running, listening
        /// 用户按的暂停。
        case paused
        /// 系统暂缓，原因就是 `WorkJob.state` 给的那个。
        case deferred(DeferralReason)
        /// 需要用户处理，附一句原因。
        case attention(String)
    }
    /// 组件内唯一且稳定。
    public var id: String
    public var title: String, symbol: String
    /// 「3 个目录」「3 / 8 段」「复制时」。
    public var detail: String?
    public var fraction: Double?
    public var state: State
    /// 本组件的一个动作：暂停、继续或取消。nil 表示只能关组件。
    public var control: ActionID?
    public init(id: String, title: String, symbol: String, detail: String? = nil, fraction: Double? = nil,
                state: State, control: ActionID? = nil) {
        self.id = id; self.title = title; self.symbol = symbol
        self.detail = detail; self.fraction = fraction; self.state = state; self.control = control
    }
}

/// 会话的计时。只在开始、暂停、继续、收尾时各报一次，显示方按时钟自己算，不靠每秒 `report`。
public struct SessionClock: Sendable, Equatable {
    /// 已经累计的时长，不含正在走的这一段。
    public var elapsed: Duration
    /// 这一段从什么时候开始走；暂停或已收尾时为 nil。
    public var runningSince: ContinuousClock.Instant?
    public init(elapsed: Duration = .zero, runningSince: ContinuousClock.Instant? = nil) {
        self.elapsed = elapsed; self.runningSince = runningSince
    }
}
