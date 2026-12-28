import Contracts

/// 全应用唯一的滚动事件服务，在 App 的 `ScrollEvents+Registration.swift` 里登记。没有会话时没有线程、没有定时器、没有拦截器，也不听系统事件。
@MainActor public final class ScrollCenter: ScrollEventsService {
    private struct Seat { let run: ScrollRun, component: ComponentID, watches: [Subscription] }
    private let kit: ScrollKit, events: any SystemEvents
    private var seat: Seat?

    public convenience init(events: any SystemEvents) { self.init(kit: .system, events: events) }
    init(kit: ScrollKit, events: any SystemEvents) { self.kit = kit; self.events = events }

    public func begin(_ policy: ScrollPolicy, for owner: Owner, onChange: @escaping @MainActor (ScrollState) -> Void) throws(ActionError) -> any ScrollSession {
        try owner.checkActive()
        // 收尾完的会话会通知到主线程再让出席位；刚收尾完、通知还在路上时，以它自己说的为准。
        if let seat, !seat.run.isGone { throw .busy(seat.component, nil) }
        let run = ScrollRun(policy, owner: owner, kit: kit, onChange: onChange) { [weak self] run in
            if self?.seat?.run === run { self?.seat = nil }
        }
        seat = Seat(run: run, component: owner.component, watches: [
            owner.onRevoke { run.cancel() },
            events.observe { if $0 == .didWake { run.wake() } },
        ])
        run.open()
        return run
    }
    /// 读系统的拦截器清单由 T10 接上，在那之前一个也不报。
    public func rivals() -> [String] { [] }
}
