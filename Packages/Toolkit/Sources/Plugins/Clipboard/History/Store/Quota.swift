import Foundation

/// 过期、预判与淘汰。纯函数，只看编号、字节、时间和是否收藏。
enum Quota {
    struct Limits: Equatable, Sendable { var keep: TimeInterval, count: Int, bytes: Int }
    struct Item: Equatable, Sendable {
        var id: Int64, bytes: Int, copiedAt: Date, isFavorite: Bool
    }
    enum Refusal: Equatable, Sendable {
        /// 这一项自己就超过容量上限。
        case tooLarge
        /// 收藏占着，普通项全让出来也放不下。
        case favoritesFillBytes, favoritesFillCount
    }
    enum Plan: Equatable, Sendable { case store(removing: [Int64]), refuse(Refusal) }

    /// 收藏不过期。
    static func isExpired(_ item: Item, _ limits: Limits, now: Date) -> Bool {
        !item.isFavorite && item.copiedAt < now.addingTimeInterval(-limits.keep)
    }
    /// - Parameter duplicate: 新内容撞上的旧行；它只更新，不算多一条。
    static func plan(bytes: Int, replacing duplicate: Int64? = nil, among items: [Item], _ limits: Limits, now: Date) -> Plan {
        let old = items.first { $0.id == duplicate }, others = items.filter { $0.id != duplicate }
        // 已经在库里、又没有变大的，收下它不需要任何空间。
        if old.map({ bytes > $0.bytes }) ?? true {
            if bytes > limits.bytes { return .refuse(.tooLarge) }
            let favorites = others.filter(\.isFavorite)
            if favorites.reduce(bytes, { $0 + $1.bytes }) > limits.bytes { return .refuse(.favoritesFillBytes) }
            if old == nil, favorites.count + 1 > limits.count { return .refuse(.favoritesFillCount) }
        }
        return .store(removing: excess(among: others, limits, now: now, reserving: (1, bytes)))
    }
    /// 要删的普通项：先是过期的，再从最旧的起，直到其余的放得下。
    static func excess(among items: [Item], _ limits: Limits, now: Date, reserving extra: (count: Int, bytes: Int) = (0, 0)) -> [Int64] {
        var removed = items.filter { isExpired($0, limits, now: now) }.map(\.id)
        let kept = items.filter { !isExpired($0, limits, now: now) }
        var count = kept.count + extra.count, bytes = kept.reduce(extra.bytes) { $0 + $1.bytes }
        for item in kept.filter({ !$0.isFavorite }).sorted(by: { ($0.copiedAt, $0.id) < ($1.copiedAt, $1.id) }) {
            guard count > limits.count || bytes > limits.bytes else { break }
            removed.append(item.id); count -= 1; bytes -= item.bytes
        }
        return removed
    }
}
