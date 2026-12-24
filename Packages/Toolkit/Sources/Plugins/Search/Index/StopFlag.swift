import Synchronization

/// 一次查询自己的「不用查了」。任意线程可以举起，举起就不放下。
final class StopFlag: Sendable {
    private let state = Atomic(false)
    var isRaised: Bool { state.load(ordering: .relaxed) }
    func raise() { state.store(true, ordering: .relaxed) }
}
