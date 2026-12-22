/// 让主线程上排队的任务前进，直到条件成立；超时返回 false，由调用处断言。
@MainActor public func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<1000 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(1)) }
    return condition()
}

/// 一道闸：在里面等的代码由测试决定何时放行。不响应取消，正好用来模拟卡住的操作。
@MainActor public final class Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = [], opened = false
    public private(set) var arrivals = 0
    public init() {}
    public func wait() async { arrivals += 1; if !opened { await withCheckedContinuation { waiters.append($0) } } }
    public func open() { opened = true; waiters.forEach { $0.resume() }; waiters = [] }
}
