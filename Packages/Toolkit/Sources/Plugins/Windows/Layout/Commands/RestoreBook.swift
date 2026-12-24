import Contracts
import CoreGraphics

/// 每扇窗口最近一次实际改变布局前的样子。只在内存里，组件关掉即无（WIN-08）。
struct RestoreBook: Equatable, Sendable {
    struct Record: Equatable, Sendable {
        /// 操作前在哪块屏。
        var displayUUID: String
        var before: CGRect
        /// 操作后读回来的。现在的位置与它不同，就是用户自己挪过了。
        var after: CGRect
        /// 写了却没等到回应时才有：`after` 是写之前的位置，这里装着那时能用的一条（没有就空着；用数组只因为结构体装不下自己）。
        var unanswered: [Record]?

        /// 窗口现在停在 `current`，该照哪一条还原；nil 是没有可还原的。
        func settled(at current: CGRect) -> Record? {
            if current.isClose(to: after) { return unanswered.map(\.first) ?? self }   // 等到现在也没照做，就当那次没有发生
            // 没等到回应的那次后来照做了，做到哪里算哪里；已经在原位的不用再还原。
            guard unanswered != nil, !current.isClose(to: before) else { return nil }
            return Record(displayUUID: displayUUID, before: before, after: current)
        }
    }
    enum Change: Equatable, Sendable { case keep, set(Record), drop }
    static let capacity = 64
    private var records: [(window: ScreenTarget.Window, record: Record)] = []

    var windows: Set<ScreenTarget.Window> { Set(records.map(\.window)) }
    subscript(_ window: ScreenTarget.Window) -> Record? { records.first { $0.window == window }?.record }
    mutating func apply(_ change: Change, to window: ScreenTarget.Window) {
        guard change != .keep else { return }
        records.removeAll { $0.window == window }
        if case .set(let record) = change { records.append((window, record)) }
        if records.count > Self.capacity { records.removeFirst() }
    }
    /// 只留还在的窗口。不监听窗口关闭，下一次命令时顺带清。
    mutating func keep(only windows: Set<ScreenTarget.Window>) { records.removeAll { !windows.contains($0.window) } }
    static func == (a: Self, b: Self) -> Bool { a.records.elementsEqual(b.records) { $0 == $1 } }
}
