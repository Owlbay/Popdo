import ScrollEvents

/// 一格滚动怎么办。纯值：随规则整份换给滚动线程，那边只读它，不等锁、不查系统。
/// 停着、自己发的、触控板、零位移（规格第 2 节次序表的 1 至 4）服务已经先放行，不会问到这里。
struct ScrollRules: Equatable, Sendable {
    /// 从不反转、也不平滑：程序坞（含启动台）与 iPhone 镜像。
    private static let untouched: Set<String> = ["com.apple.dock", "com.apple.ScreenContinuity"]
    /// 收不到小步的应用：只反转，平滑了会滚不动。只列试出来的，不猜，所以现在是空的。
    private static let deaf: Set<String> = []

    private let flips: Bool, bundleIDs: Set<String>, paths: Set<String>, deaf: Set<String>
    /// 空的曲线；nil 是不平滑。
    private let curve: ScrollCurve?
    /// - Parameter isCapturing: 正在长截图。它等画面停稳才拼，平滑的拖尾会让它一直等。
    init(_ settings: MouseScrollSettings, isCapturing: Bool = false, deaf: Set<String> = Self.deaf) {
        flips = settings.flips; self.deaf = deaf
        curve = settings.smooths && !isCapturing ? ScrollCurve(speed: settings.speed, duration: settings.duration) : nil
        bundleIDs = Set(settings.excluded.compactMap(\.bundleID)); paths = Set(settings.excluded.filter { $0.bundleID == nil }.compactMap(\.path))
    }

    func decide(_ sample: ScrollSample) -> ScrollDecision {
        if leavesAlone(sample.target) { return ScrollDecision() }
        return ScrollDecision(flip: flips ? [.vertical, .horizontal] : [], animate: smooths(sample))
    }
    /// 还没查到是哪个应用的，当作没有排除。
    private func leavesAlone(_ target: ScrollTarget) -> Bool {
        guard target.isKnown else { return false }
        if let id = target.bundleID { return Self.untouched.contains(id) || bundleIDs.contains(id) }
        return target.path.map(paths.contains) ?? false
    }
    /// 带 ⌘ 或 ⌃ 的多半是缩放，一格要是一格。
    private func smooths(_ sample: ScrollSample) -> Bool {
        curve != nil && sample.modifiers.isDisjoint(with: [.command, .control]) && sample.target.isKnown && sample.target.bundleID.map(deaf.contains) != true
    }
    var policy: ScrollPolicy { ScrollPolicy(glide: curve ?? NoGlide()) { [self] in decide($0) } }
}
