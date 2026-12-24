import Foundation

/// 不记录的应用。名称只供界面显示，判断只看编号。
public struct ExcludedApp: Codable, Hashable, Sendable, Identifiable {
    public var bundleID: String, name: String
    public var id: String { bundleID }
    public init(bundleID: String, name: String) { self.bundleID = bundleID; self.name = name }
}

struct HistorySettings: Codable, Equatable, Sendable {
    static let days = [1, 7, 30], counts = [100, 500, 1000], megabytes = [100, 200, 500]

    var keepDays = 7
    var maxCount = 500
    /// 1 MB = 1024 × 1024 字节。
    var maxMegabytes = 200
    var excluded: [ExcludedApp] = []
    /// 存盘：暂停多半为了避开敏感内容，重启后悄悄恢复比忘了继续更糟。
    var isPaused = false
    /// 「重置设置」会连同意一起清掉，下次开启重新说明；关了再开不重问。
    var consentedAt: Date?

    /// 越界的值收敛到最近的档位。
    var normalized: Self {
        func nearest(_ value: Int, _ steps: [Int]) -> Int { steps.min { abs($0 - value) < abs($1 - value) } ?? value }
        var copy = self
        copy.keepDays = nearest(keepDays, Self.days)
        copy.maxCount = nearest(maxCount, Self.counts)
        copy.maxMegabytes = nearest(maxMegabytes, Self.megabytes)
        return copy
    }
    var limits: Quota.Limits {
        Quota.Limits(keep: TimeInterval(keepDays) * 86400, count: maxCount, bytes: maxMegabytes << 20)
    }
}
