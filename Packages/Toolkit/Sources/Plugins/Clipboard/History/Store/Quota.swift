import Foundation

/// 过期、预判与淘汰。纯函数，只看编号、字节、时间和是否收藏。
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
    }
    enum Plan: Equatable, Sendable { case store(removing: [Int64]), refuse(Refusal) }

    /// 「不限」的那一项永远不会超过。
    static func exceeds(_ value: Int, _ limit: Int?) -> Bool { limit.map { value > $0 } ?? false }
    /// 收藏不过期。
    static func isExpired(_ item: Item, _ limits: Limits, now: Date) -> Bool {
        !item.isFavorite && limits.keep[item.kind].map { item.copiedAt < now.addingTimeInterval(-$0) } ?? false
    }
    /// - Parameter duplicate: 新内容撞上的旧行；它只更新，不算多一条。
    static func plan(bytes: Int, replacing duplicate: Int64? = nil, among items: [Item], _ limits: Limits, now: Date) -> Plan {
        let old = items.first { $0.id == duplicate }, others = items.filter { $0.id != duplicate }
        // 已经在库里、又没有变大的，收下它不需要任何空间。
        if old.map({ bytes > $0.bytes }) ?? true {
            if exceeds(bytes, limits.bytes) { return .refuse(.tooLarge) }
            let favorites = others.filter(\.isFavorite)
            if exceeds(favorites.reduce(bytes, { $0 + $1.bytes }), limits.bytes) { return .refuse(.favoritesFillBytes) }
            if old == nil, exceeds(favorites.count + 1, limits.count) { return .refuse(.favoritesFillCount) }
        }
        return .store(removing: excess(among: others, limits, now: now, reserving: (1, bytes)))
    }
    /// 要删的普通项：先是过期的，再从最旧的起，直到其余的放得下。
    static func excess(among items: [Item], _ limits: Limits, now: Date, reserving extra: (count: Int, bytes: Int) = (0, 0)) -> [Int64] {
        var removed = items.filter { isExpired($0, limits, now: now) }.map(\.id)
        let kept = items.filter { !isExpired($0, limits, now: now) }
        var count = kept.count + extra.count, bytes = kept.reduce(extra.bytes) { $0 + $1.bytes }
        for item in kept.filter({ !$0.isFavorite }).sorted(by: { ($0.copiedAt, $0.id) < ($1.copiedAt, $1.id) }) {
            guard exceeds(count, limits.count) || exceeds(bytes, limits.bytes) else { break }
            removed.append(item.id); count -= 1; bytes -= item.bytes
        }
        return removed
    }
}
