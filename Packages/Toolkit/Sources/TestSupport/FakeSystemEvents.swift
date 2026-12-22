import Contracts

@MainActor public final class FakeSystemEvents: SystemEvents {
    private let signal = ChangeSignal()
    private var last = SystemEvent.unlocked
    /// 当前订阅数。停用后应为 0；正式实现同样据此撤掉系统监听。
    public private(set) var observerCount = 0
    public init() {}
    public func observe(_ body: @escaping @MainActor (SystemEvent) -> Void) -> Subscription {
        let inner = signal.observe { [weak self] in if let self { body(last) } }
        observerCount += 1
        return Subscription { [weak self] in inner.cancel(); self?.observerCount -= 1 }
    }
    public func send(_ event: SystemEvent) { last = event; signal.send() }
}
