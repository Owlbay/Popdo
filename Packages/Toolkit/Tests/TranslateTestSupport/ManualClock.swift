/// 由测试拨动的时钟。不响应取消：取消了的等待也会到点，被测的代码要自己认出来。
@MainActor public final class ManualClock {
    private var now = Duration.zero, sleepers: [(until: Duration, wake: CheckedContinuation<Void, Never>)] = []
    public init() {}
    public func wait(_ length: Duration) async {
        let until = now + length
        await withCheckedContinuation { sleepers.append((until, $0)) }
    }
    /// 先让刚排上的等待开始，再往前拨，最后让醒来的都走完。
    public func advance(_ length: Duration) async {
        for _ in 0..<50 { await Task.yield() }
        now += length
        let due = sleepers.filter { $0.until <= now }
        sleepers.removeAll { $0.until <= now }
        due.forEach { $0.wake.resume() }
        for _ in 0..<50 { await Task.yield() }
    }
}
