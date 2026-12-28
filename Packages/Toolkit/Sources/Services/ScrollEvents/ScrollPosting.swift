import Synchronization

/// 小步发不发得出去（规格第 8 节「能不能投递」）。系统刚授权时答的可能是旧话，所以它答「不能」时先给自己发一个探针看看。
///
/// 任何线程可读。改它的有四处：会话开始、看护、宿主报授权变化、滚动线程核对的结果。几处同时改时只认自己看到的那个旧值，不会互相盖掉。
final class ScrollPosting: Sendable {
    enum Standing: UInt8, AtomicRepresentable {
        /// 系统答「能」。
        case granted
        /// 本次会话核对通过了，系统以后再说「不能」也不变。
        case verified
        /// 系统答「不能」，还没核对过：不吞，来一格想平滑的滚动就去核对。
        case pending
        /// 核对没通过。
        case refused
        /// 也是核对没通过，只是宿主说授权变过，准许再核对一次。界面上与 `refused` 一样。
        case retrying
    }
    private let value: Atomic<Standing>
    init(_ canPost: Bool) { value = Atomic(canPost ? .granted : .pending) }

    var standing: Standing { value.load(ordering: .acquiring) }
    var isRefused: Bool { [.refused, .retrying].contains(standing) }
    private func change(_ old: Standing, _ new: Standing) -> Bool { value.compareExchange(expected: old, desired: new, ordering: .acquiringAndReleasing).exchanged }

    /// 看护问到的。「不能投递」不会因为系统仍答「不能」就重试。
    func hear(_ canPost: Bool) {
        if canPost { _ = change(.pending, .granted) || change(.refused, .granted) || change(.retrying, .granted) } else { _ = change(.granted, .pending) }
    }
    /// 宿主报授权变化：只重新定「不能投递」。系统仍答「不能」时它不变，只准许再核对一次。
    func judgeAgain(_ canPost: Bool) {
        if canPost { _ = change(.refused, .granted) || change(.retrying, .granted) } else { _ = change(.refused, .retrying) }
    }
    /// 核对到点，或收到了探针。核对途中系统改口的不算。
    func settle(_ isHeard: Bool) {
        let new = isHeard ? Standing.verified : .refused
        _ = change(.pending, new) || change(.retrying, new)
    }
}
