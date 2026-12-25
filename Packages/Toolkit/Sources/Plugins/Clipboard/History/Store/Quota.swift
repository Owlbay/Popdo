import Foundation

/// 过期、预判与淘汰。纯函数，不碰库：只看汇总，要淘汰时再看最旧的那几条。
enum Quota {
    /// 没有的那一项是不限。
    struct Limits: Equatable, Sendable {
        var keep: [HistoryKind: TimeInterval], count: Int?, bytes: Int?
        init(keep: [HistoryKind: TimeInterval], count: Int?, bytes: Int?) { self.keep = keep; self.count = count; self.bytes = bytes }
        /// 四种类型保存一样久。
        init(keep: TimeInterval, count: Int?, bytes: Int?) {
            self.init(keep: Dictionary(uniqueKeysWithValues: HistoryKind.allCases.map { ($0, keep) }), count: count, bytes: bytes)
        }
    }
    struct Item: Equatable, Sendable {
        var id: Int64, kind: HistoryKind, bytes: Int, copiedAt: Date, isFavorite: Bool
    }
    enum Refusal: Equatable, Sendable {
        /// 这一项自己就超过容量上限。
        case tooLarge
        /// 收藏占着，普通项全让出来也放不下。
        case favoritesFillBytes, favoritesFillCount
        /// 存下之后磁盘剩余不到 `reserve`。`canClean` 是历史自己腾得出差的那些。
        case diskLow(canClean: Bool)
    }
    /// 磁盘至少留这么多，写满会连累别的应用。
    static let reserve = 1 << 30
    /// 读不到余量就当够用。
    static func isLow(_ free: Int?, storing bytes: Int = 0) -> Bool { free.map { $0 - bytes < reserve } ?? false }
    struct Sum: Equatable, Sendable { var count = 0, bytes = 0 }
    /// 没过期的普通项与全部收藏各占多少。过期的不算：它们随时会被清掉。
    struct Totals: Equatable, Sendable {
        var plain = Sum(), favorites = Sum()
        var count: Int { plain.count + favorites.count }
        var bytes: Int { plain.bytes + favorites.bytes }
        /// 除开这一条。它过期了就本来没算在里面。
        func excluding(_ item: Item?, _ limits: Limits, now: Date) -> Self {
            guard let item, !isExpired(item, limits, now: now) else { return self }
            var rest = self
            let place = item.isFavorite ? \Self.favorites : \.plain
            rest[keyPath: place].count -= 1; rest[keyPath: place].bytes -= item.bytes
            return rest
        }
    }

    /// 「不限」的那一项永远不会超过。
    static func exceeds(_ value: Int, _ limit: Int?) -> Bool { limit.map { value > $0 } ?? false }
    /// 收藏不过期。
    static func isExpired(_ item: Item, _ limits: Limits, now: Date) -> Bool {
        !item.isFavorite && limits.keep[item.kind].map { item.copiedAt < now.addingTimeInterval(-$0) } ?? false
    }
    /// 收不收得下，nil 是收得下。只看收藏：普通项全都可以让出来。
    /// - Parameters:
    ///   - old: 新内容撞上的旧行；它只更新，不算多一条。
    ///   - others: 除开旧行的。
    static func refusal(bytes: Int, replacing old: Item? = nil, _ others: Totals, _ limits: Limits) -> Refusal? {
        // 已经在库里、又没有变大的，收下它不需要任何空间。
        if let old, bytes <= old.bytes { return nil }
        if exceeds(bytes, limits.bytes) { return .tooLarge }
        if exceeds(others.favorites.bytes + bytes, limits.bytes) { return .favoritesFillBytes }
        return old == nil && exceeds(others.favorites.count + 1, limits.count) ? .favoritesFillCount : nil
    }
    /// 超出上限，而且还有普通项可以淘汰。
    static func isOver(_ totals: Totals, _ limits: Limits) -> Bool {
        totals.plain.count > 0 && (exceeds(totals.count, limits.count) || exceeds(totals.bytes, limits.bytes))
    }
    /// 要淘汰的普通项：从最旧的起，直到其余的放得下。
    /// - Parameter oldest: 没过期的普通项，最旧的在前。超了才去取；取不全就只淘汰取来的这些。
    /// - Returns: `isDone` 是淘汰之后放得下了，或者普通项已经一条不剩。
    static func excess<E: Error>(_ totals: Totals, _ limits: Limits, reserving extra: Sum = Sum(), oldest: () throws(E) -> [Item]) throws(E) -> (items: [Item], isDone: Bool) {
        var count = totals.count + extra.count, bytes = totals.bytes + extra.bytes, removed: [Item] = []
        func isOver() -> Bool { exceeds(count, limits.count) || exceeds(bytes, limits.bytes) }
        guard totals.plain.count > 0, isOver() else { return ([], true) }
        for item in try oldest() {
            guard isOver() else { break }
            removed.append(item); count -= 1; bytes -= item.bytes
        }
        return (removed, !isOver() || removed.count >= totals.plain.count)
    }
}
