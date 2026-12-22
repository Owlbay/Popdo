import Foundation
import Synchronization

/// 订阅凭据。必须被持有：释放或 `cancel()` 后不再收到通知。
public final class Subscription: Sendable {
    /// 非 nil 即仍有效。
    private let onEnd: Mutex<(@MainActor @Sendable () -> Void)?>
    /// - Parameter onEnd: 结束时恰好执行一次，提供方据此在最后一个订阅者离开后撤掉系统监听（CTL-06）。
    ///   在主线程结束时当场执行，否则转到主线程。
    public init(onEnd: @escaping @MainActor @Sendable () -> Void = {}) { self.onEnd = Mutex(onEnd) }
    public var isActive: Bool { onEnd.withLock { $0 != nil } }
    public func cancel() {
        guard let end = onEnd.withLock({ value in defer { value = nil }; return value }) else { return }
        if Thread.isMainThread { MainActor.assumeIsolated(end) } else { Task { @MainActor in end() } }
    }
    deinit { cancel() }
}

/// 「有变化，请重新读取」。同步、主线程、不带数据。
/// 用同步回调而不用 AsyncStream：停用时所有入口必须在同一段执行里失效，测试也不必等待。
@MainActor public final class ChangeSignal {
    private struct Entry { weak var token: Subscription?; let body: @MainActor () -> Void }
    private var entries: [Entry] = []
    public init() {}

    public func observe(_ body: @escaping @MainActor () -> Void) -> Subscription {
        let token = Subscription()
        entries.append(Entry(token: token, body: body))
        return token
    }
    public func send() {
        entries.removeAll { $0.token?.isActive != true }
        for entry in entries where entry.token?.isActive == true { entry.body() }
    }
}
