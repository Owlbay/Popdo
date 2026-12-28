import Contracts

/// 全应用唯一的滚动事件服务，在 App 的 `ScrollEvents+Registration.swift` 里登记。没有会话时没有线程、没有定时器、没有拦截器，也不听系统事件。
@MainActor public final class ScrollCenter: ScrollEventsService {
    private struct Seat { let run: ScrollRun, component: ComponentID, watches: [Subscription] }
    private let kit: ScrollKit, events: any SystemEvents, trustChanges: () -> ChangeSignal?, list: any ScrollTapList
    private var seat: Seat?

    /// - Parameter trustChanges: 授权可能变了的信号，与组件从 `PermissionGate.changes` 收到的是同一个。每次开始时现取。
    public convenience init(events: any SystemEvents, trustChanges: @escaping () -> ChangeSignal?) { self.init(kit: .system, events: events, trustChanges: trustChanges) }
    init(kit: ScrollKit, events: any SystemEvents, trustChanges: @escaping () -> ChangeSignal? = { nil }, list: any ScrollTapList = SystemTapList()) {
        self.kit = kit; self.events = events; self.trustChanges = trustChanges; self.list = list
    }

    public func begin(_ policy: ScrollPolicy, for owner: Owner, onChange: @escaping @MainActor (ScrollState) -> Void) throws(ActionError) -> any ScrollSession {
        try owner.checkActive()
        // 收尾完的会话会通知到主线程再让出席位；刚收尾完、通知还在路上时，以它自己说的为准。
        if let seat, !seat.run.isGone { throw .busy(seat.component, nil) }
        let run = ScrollRun(policy, owner: owner, kit: kit, onChange: onChange) { [weak self] run in
            if self?.seat?.run === run { self?.seat = nil }
        }
        seat = Seat(run: run, component: owner.component, watches: [
            owner.onRevoke { run.cancel() },
            events.observe { event in
                switch event {
                // 熄屏、切换用户也报成锁屏，而亮屏没有对应的「解锁」，所以不等它：下一格滚动自会重新证明时钟。
                case .locked, .willSleep: run.clear()
                case .didWake: run.wake(); run.renewClocks()
                case .displaysChanged: run.renewClocks()
                case .unlocked: break
                }
            },
        ] + (trustChanges().map { [$0.observe { run.reviewPosting() }] } ?? []))
        run.open()
        return run
    }
    public func rivals() -> [String] { list.rivals() }
}
