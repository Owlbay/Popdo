import ScrollEvents

/// 一格滚动怎么办。纯值：随规则整份换给滚动线程，那边只读它，不等锁、不查系统。
/// 停着、自己发的、触控板、零位移（规格第 2 节次序表的 1 至 4）服务已经先放行，不会问到这里。
struct ScrollRules: Equatable, Sendable {
    /// 从不反转、也不平滑：程序坞（含启动台）与 iPhone 镜像。
    private static let untouched: Set<String> = ["com.apple.dock", "com.apple.ScreenContinuity"]

    private let flips: Bool, bundleIDs: Set<String>, paths: Set<String>
    init(_ settings: MouseScrollSettings) {
        flips = settings.flips
        bundleIDs = Set(settings.excluded.compactMap(\.bundleID)); paths = Set(settings.excluded.filter { $0.bundleID == nil }.compactMap(\.path))
    }

    func decide(_ sample: ScrollSample) -> ScrollDecision {
        if leavesAlone(sample.target) { return ScrollDecision() }
        return ScrollDecision(flip: flips ? [.vertical, .horizontal] : [])
    }
    /// 还没查到是哪个应用的，当作没有排除。
    private func leavesAlone(_ target: ScrollTarget) -> Bool {
        guard target.isKnown else { return false }
        if let id = target.bundleID { return Self.untouched.contains(id) || bundleIDs.contains(id) }
        return target.path.map(paths.contains) ?? false
    }
    var policy: ScrollPolicy { ScrollPolicy { [self] in decide($0) } }
}
