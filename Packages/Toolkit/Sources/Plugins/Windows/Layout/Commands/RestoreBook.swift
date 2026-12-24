import Contracts
import CoreGraphics

/// 每扇窗口最近一次实际改变布局前的样子。只在内存里，组件关掉即无（WIN-08）。
struct RestoreBook: Equatable, Sendable {
    struct Record: Equatable, Sendable {
        /// 操作前在哪块屏。连它那时的样子一起记：断开以后还要按它换算。
        var home: Display
        var before: CGRect
        /// 操作后读回来的。现在的位置与它不同，就是用户自己挪过了。
        var after: CGRect
        /// 操作后在哪块屏。主屏一换，全局坐标的原点跟着变，窗口没动数字也不同，要按它平移再比。
        var place: Display
        /// 写了却没等到回应时才有：`after` 是写之前的位置，这里装着那时能用的一条（没有就空着；用数组只因为结构体装不下自己）。
        var unanswered: [Record]?

        /// 窗口现在停在 `here` 这块屏的 `current`，该照哪一条还原；nil 是没有可还原的。
        func settled(at current: CGRect, on here: Display, in displays: DisplayLayout) -> Record? {
            if isUntouched(at: current, in: displays) { return unanswered.map(\.first) ?? self }   // 等到现在也没照做，就当那次没有发生
            // 没等到回应的那次后来照做了，做到哪里算哪里；已经在原位的不用再还原。
            guard unanswered != nil, !current.isClose(to: displays.shifted(before, on: home)) else { return nil }
            return Record(home: home, before: before, after: current, place: here)
        }
        /// 还停在操作后的位置，用户没挪过。
        func isUntouched(at current: CGRect, in displays: DisplayLayout) -> Bool { current.isClose(to: displays.shifted(after, on: place)) }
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

private extension DisplayLayout {
    /// 当时在 `display` 上的矩形，现在的坐标是多少。那块屏不在了就照原样。
    func shifted(_ rect: CGRect, on display: Display) -> CGRect {
        guard let now = displays.first(where: { $0.uuid == display.uuid }) else { return rect }
        return rect.offsetBy(dx: now.frame.minX - display.frame.minX, dy: now.frame.minY - display.frame.minY)
    }
}
