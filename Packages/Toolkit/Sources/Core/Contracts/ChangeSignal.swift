import Foundation
import Synchronization

/// 订阅凭据。必须被持有：释放或 `cancel()` 后不再收到通知。
public final class Subscription: Sendable {
    /// 是否有效单独记，不看闭包在不在：闭包每经过一次泛型的锁，调试构建都会再包一层，
    /// 长期订阅收上万次通知后，结束时会栈溢出。闭包因此只在结束时取一次。
    private struct State { var isActive = true; var onEnd: (@MainActor @Sendable () -> Void)? }
    private let state: Mutex<State>
    /// - Parameter onEnd: 结束时恰好执行一次，提供方据此在最后一个订阅者离开后撤掉系统监听（CTL-06）。
    ///   在主线程结束时当场执行，否则转到主线程。
    public init(onEnd: @escaping @MainActor @Sendable () -> Void = {}) { state = Mutex(State(onEnd: onEnd)) }
    public var isActive: Bool { state.withLock { $0.isActive } }
    public func cancel() {
        guard let end = state.withLock({ state in defer { state = State(isActive: false) }; return state.onEnd }) else { return }
        if Thread.isMainThread { MainActor.assumeIsolated(end) } else { Task { @MainActor in end() } }
    }
    deinit { cancel() }
}

/// 「有变化，请重新读取」。同步、主线程、不带数据。
/// 用同步回调而不用 AsyncStream：停用时所有入口必须在同一段执行里失效，测试也不必等待。
@MainActor public final class ChangeSignal {
    private struct Entry { weak var token: Subscription?; let body: @MainActor () -> Void }
    private var entries: [Entry] = []
    /// 不碰主线程状态，所以任何地方都能造（`Ledger` 这类不在主线程隔离里的类型也能持有一个）。
    public nonisolated init() {}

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
