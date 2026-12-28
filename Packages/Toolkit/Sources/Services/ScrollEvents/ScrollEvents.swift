import Contracts

// MARK: 一格滚动

public struct ScrollAxes: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let vertical = ScrollAxes(rawValue: 1), horizontal = ScrollAxes(rawValue: 2)
}
/// 竖、横两个方向的量，符号照系统的。
public struct ScrollVector: Sendable, Hashable {
    public var vertical: Double, horizontal: Double
    public init(vertical: Double = 0, horizontal: Double = 0) { self.vertical = vertical; self.horizontal = horizontal }
    public static let zero = ScrollVector()
}
/// 事件自己带着的修饰键。
public struct ScrollModifiers: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let shift = ScrollModifiers(rawValue: 1), control = ScrollModifiers(rawValue: 2), option = ScrollModifiers(rawValue: 4), command = ScrollModifiers(rawValue: 8)
}
/// 系统已经定好这一格给谁。
public struct ScrollTarget: Sendable, Hashable {
    public var pid: Int32, bundleID: String?, path: String?
    /// 假：还没查到是哪个应用，或者根本查不到。
    public var isKnown: Bool
    public init(pid: Int32, bundleID: String? = nil, path: String? = nil, isKnown: Bool = false) {
        self.pid = pid; self.bundleID = bundleID; self.path = path; self.isKnown = isKnown
    }
}
/// 一格滚动，只有数，没有系统对象。
public struct ScrollSample: Sendable, Hashable {
    public var pixels: ScrollVector, lines: ScrollVector
    /// 事件自己的时间，只用来算与上一格隔了多久。
    public var seconds: Double
    public var modifiers: ScrollModifiers
    public var target: ScrollTarget
    public init(pixels: ScrollVector, lines: ScrollVector, seconds: Double, modifiers: ScrollModifiers = [], target: ScrollTarget) {
        self.pixels = pixels; self.lines = lines; self.seconds = seconds; self.modifiers = modifiers; self.target = target
    }
}

// MARK: 规则

/// 两件事互不相干：反转哪些轴、要不要接过来做平滑。
public struct ScrollDecision: Sendable, Hashable {
    public var flip: ScrollAxes, animate: Bool
    public init(flip: ScrollAxes = [], animate: Bool = false) { self.flip = flip; self.animate = animate }
}
/// 一段还没走完的滚动。值类型，只由滚动线程持有。曲线由组件给。
public protocol ScrollGlide: Sendable {
    /// 假：取整后为零或不是有限数，什么也没记。
    mutating func add(_ sample: ScrollSample, flip: ScrollAxes) -> Bool
    /// 走一帧，给出整数像素。
    mutating func step(_ seconds: Double) -> (pixels: ScrollVector, isLast: Bool)
    /// 把剩下的一次取完。
    mutating func rest() -> ScrollVector
    /// 距离、速度、小数一起清。
    mutating func clear()
}
/// 不做平滑时用的：一格也不收，所以每一格都改好放行。
public struct NoGlide: ScrollGlide {
    public init() {}
    public mutating func add(_ sample: ScrollSample, flip: ScrollAxes) -> Bool { false }
    public mutating func step(_ seconds: Double) -> (pixels: ScrollVector, isLast: Bool) { (.zero, true) }
    public mutating func rest() -> ScrollVector { .zero }
    public mutating func clear() {}
}
/// 一份不可变的规则，要改就整份换。
public struct ScrollPolicy: Sendable {
    /// 在滚动线程上每格调用一次。纯函数：只看传入的值和自己带的快照，不等锁、不碰主线程；它慢，用户的滚轮就慢。
    public var decide: @Sendable (ScrollSample) -> ScrollDecision
    /// 空的初值。
    public var glide: any ScrollGlide
    public init(glide: any ScrollGlide = NoGlide(), decide: @escaping @Sendable (ScrollSample) -> ScrollDecision) { self.decide = decide; self.glide = glide }
}

// MARK: 状态与会话

public enum ScrollState: Hashable, Sendable {
    case off, starting, running
    /// 该告诉用户的直通：方向照改，平滑停了。
    case passthrough(Reason)
    /// 系统说没授权。
    case needsPermission
    /// 系统说已授权却用不了。
    case refused(Refusal)
    /// 短时间里断开太多次，或滚动线程卡死。
    case failed

    public enum Reason: Hashable, Sendable { case clock, mark, post, slow }
    public enum Refusal: Hashable, Sendable {
        /// 建不成。
        case blocked
        /// 只放行了部分应用。
        case partial
    }
}
/// 一次处理。`needsPermission`、`refused`、`failed` 之后它不会自己再试：先 `cancel()`、`finish()`，再开一个新的。
public protocol ScrollSession: AnyObject, Sendable {
    /// 任何线程；下一格起生效，并清掉余量。
    func update(_ policy: ScrollPolicy)
    /// 任何线程；清余量，时钟要重新证明。
    func clear()
    /// 任何线程，不等滚动线程，可重复调用。返回后滚轮已经交还系统，也不会再有新的拦截器投入使用。
    /// 正在建的那一个由建它的线程随即停用并失效，`finish()` 返回真时才保证也没了。
    func cancel()
    /// 等滚动线程退出，最多 1 秒。先 `cancel()`。返回假是还没退出，可以再调用。
    func finish() async -> Bool
}
/// 能力 `.scrollEvents`：全应用唯一能改写系统滚动事件的地方，同时只服务一个会话。
@MainActor public protocol ScrollEventsService: AnyObject {
    /// 不请求授权。没授权、建不成都不抛错，由 `onChange` 报状态；它总在这个调用返回之后才来。
    /// - Parameter owner: 作废时等于 `cancel()`。
    /// - Throws: 已有会话在用、或上一个还没收尾完时抛 `.busy(占用者, nil)`。
    func begin(_ policy: ScrollPolicy, for owner: Owner, onChange: @escaping @MainActor (ScrollState) -> Void) throws(ActionError) -> any ScrollSession
    /// 可能也在改滚动的其他应用的名称。每次现读系统的清单，不留着，也不自己看变化。
    func rivals() -> [String]
}

extension Capability where Service == any ScrollEventsService {
    public static var scrollEvents: Self { Self("service.scrollEvents") }
}
