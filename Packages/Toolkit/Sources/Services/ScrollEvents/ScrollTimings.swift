import Synchronization

/// 回调单次耗时的分布，大小固定。只有滚动线程记，任何线程可读；记一次不分配内存、不取锁。
final class ScrollTimings: Sendable {
    /// 5 毫秒以内每 0.1 毫秒一格，20 毫秒以内每 1 毫秒一格，再长的都在最后一格。1、5、20 毫秒几条线都正好是格子的边。
    private static let fine = 50, coarse = 15, size = fine + coarse + 1
    private nonisolated(unsafe) let cells: UnsafeMutablePointer<Atomic<Int>>   // 建好以后不变，里面的数是原子的
    private let peak = Atomic<UInt64>(0)

    init() {
        cells = .allocate(capacity: Self.size)
        for cell in 0..<Self.size { (cells + cell).initialize(to: Atomic(0)) }
    }
    deinit { cells.deinitialize(count: Self.size); cells.deallocate() }

    func record(_ nanoseconds: UInt64) {
        cells[Self.cell(nanoseconds)].wrappingAdd(1, ordering: .relaxed)
        peak.max(nanoseconds, ordering: .relaxed)
    }
    var count: Int { (0..<Self.size).reduce(0) { $0 + cells[$1].load(ordering: .relaxed) } }
    /// 最长的一次，纳秒。
    var longest: UInt64 { peak.load(ordering: .relaxed) }
    /// 有这么大比例的回调不超过多少纳秒，取所在格子的上边，不会说少。一次也没有时为 0。
    func quantile(_ share: Double) -> UInt64 {
        let total = count
        guard total > 0 else { return 0 }
        var seen = 0
        for cell in 0..<Self.size - 1 {
            seen += cells[cell].load(ordering: .relaxed)
            if Double(seen) >= share * Double(total) { return min(Self.edge(cell), longest) }
        }
        return longest
    }
    private static func cell(_ nanoseconds: UInt64) -> Int {
        let tenths = Int((min(nanoseconds, 1_000_000_000) + 99_999) / 100_000)   // 进位：恰好 1 毫秒算在「不超过 1 毫秒」里
        if tenths <= fine { return max(tenths, 1) - 1 }
        return min(fine + (tenths - fine + 9) / 10 - 1, size - 1)
    }
    private static func edge(_ cell: Int) -> UInt64 {
        cell < fine ? UInt64(cell + 1) * 100_000 : 5_000_000 + UInt64(cell - fine + 1) * 1_000_000
    }
}
