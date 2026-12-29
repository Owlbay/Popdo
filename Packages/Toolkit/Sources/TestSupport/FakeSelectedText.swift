import Contracts

/// 取词替身：答案由测试给，记下问了几次。
@MainActor public final class FakeSelectedText: SelectedTextSource {
    public var text: String?
    public private(set) var reads = 0
    /// 设了就停在「正在读」。
    public var gate: Gate?
    private var isReading = false
    public init(_ text: String? = nil) { self.text = text }
    /// 与正式的一样：上一次没结束时再调，直接返回 nil。
    public func read() async -> String? {
        reads += 1
        if isReading { return nil }
        isReading = true
        defer { isReading = false }
        await gate?.wait()
        return text
    }
}

/// 剪贴板被借用的替身：何时借、何时还由测试决定。
@MainActor public final class FakeClipboardBorrow: ClipboardBorrow {
    private let ended = ChangeSignal()
    private var restored: Int?
    public private(set) var isBorrowed = false
    public init() {}
    public func observe(_ body: @escaping @MainActor (Int?) -> Void) -> Subscription {
        ended.observe { [weak self] in if let self { body(restored) } }
    }
    public func begin() { isBorrowed = true }
    /// - Parameter restored: 还原后的计数；没还原传 nil。
    public func end(restored: Int?) { isBorrowed = false; self.restored = restored; ended.send() }
}
