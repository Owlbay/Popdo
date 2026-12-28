import Contracts
import ScrollEvents
import Synchronization

/// 滚动事件服务的替身：状态由测试报，滚一格由测试给，看组件怎么判。不碰系统。
/// 同时只服务一个会话、`Owner` 作废等于 `cancel()`、账本占用，都与正式的一样。
@MainActor public final class FakeScrollEvents: ScrollEventsService {
    /// 每次 `begin` 之后依次报的状态。
    public var opening: [ScrollState] = [.starting, .running]
    /// 之后的 `finish()` 都答这个；改回真再收尾一次才算完。
    public var finishes = true { didSet { session?.setFinishes(finishes) } }
    public var others: [String] = []
    /// `begin` 成功了几次。
    public private(set) var begins = 0
    /// 最近一个会话；结束后仍留着供查看。
    public private(set) var session: FakeScrollSession?
    public init() {}

    public func begin(_ policy: ScrollPolicy, for owner: Owner, onChange: @escaping @MainActor (ScrollState) -> Void) throws(ActionError) -> any ScrollSession {
        try owner.checkActive()
        if let session, !session.isGone { throw .busy(session.component, nil) }
        begins += 1
        let session = FakeScrollSession(policy, owner: owner, finishes: finishes, onChange: onChange)
        self.session = session
        let states = opening
        Task { for state in states { session.report(state) } }
        return session
    }
    public func rivals() -> [String] { others }
}
public final class FakeScrollSession: ScrollSession {
    private struct State { var policy: ScrollPolicy, updates = 0, clears = 0, isCancelled = false, finishes: Bool, hold: Hold? }
    private let state: Mutex<State>, onChange: @MainActor (ScrollState) -> Void
    public let component: ComponentID
    @MainActor private var revoked: Subscription?

    @MainActor fileprivate init(_ policy: ScrollPolicy, owner: Owner, finishes: Bool, onChange: @escaping @MainActor (ScrollState) -> Void) {
        component = owner.component; self.onChange = onChange
        state = Mutex(State(policy: policy, finishes: finishes, hold: owner.ledger.hold(label: "滚动替身", for: owner)))
        revoked = owner.onRevoke { [weak self] in self?.cancel() }
    }
    public var policy: ScrollPolicy { state.withLock { $0.policy } }
    /// 换过几次规则、清过几次余量；换规则也清。
    public var updates: Int { state.withLock { $0.updates } }
    public var clears: Int { state.withLock { $0.clears } }
    public var isCancelled: Bool { state.withLock { $0.isCancelled } }
    /// 已经取消，也收尾完了。
    public var isGone: Bool { state.withLock { $0.isCancelled && $0.hold == nil } }

    public func update(_ policy: ScrollPolicy) { state.withLock { $0.policy = policy; $0.updates += 1; $0.clears += 1 } }
    public func clear() { state.withLock { $0.clears += 1 } }
    public func cancel() { end { $0.isCancelled = true } }
    public func finish() async -> Bool { isGone }
    fileprivate func setFinishes(_ value: Bool) { end { $0.finishes = value } }
    /// 取消了又收得了尾，才放开占用。占用带到锁外才放。
    private func end(_ change: (inout State) -> Void) {
        let hold = state.withLock { state -> Hold? in
            change(&state)
            guard state.isCancelled, state.finishes else { return nil }
            defer { state.hold = nil }
            return state.hold
        }
        hold?.release()
    }

    /// 系统那边变了。取消以后不再有变化。
    @MainActor public func report(_ state: ScrollState) { if !isCancelled { onChange(state) } }
    /// 滚一格，看现在的规则怎么判。
    public func decide(_ sample: ScrollSample) -> ScrollDecision { policy.decide(sample) }
}
extension Bench {
    /// 登记滚动事件服务的替身。
    @discardableResult public func addScrollEvents() -> FakeScrollEvents {
        let scroll = FakeScrollEvents()
        capabilities.register(.scrollEvents) { _ in scroll }
        return scroll
    }
}
