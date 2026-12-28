import Synchronization

/// 小步发不发得出去（规格第 8 节「能不能投递」）。系统刚授权时答的可能是旧话，所以它答「不能」时先发一段看看。
///
/// 任何线程可读。改它的有四处：会话开始、看护、宿主报授权变化、滚动线程核对的结果。几处同时改时只认自己看到的那个旧值，不会互相盖掉。
final class ScrollPosting: Sendable {
    enum Standing: UInt8, AtomicRepresentable {
        /// 系统答「能」。
        case granted
        /// 本次会话核对通过了，系统以后再说「不能」也不变。
        case verified
        /// 系统答「不能」，还没核对：照常发，同时核对。
        case pending
        /// 核对没通过。
        case refused
    }
    private let value: Atomic<Standing>
    init(_ canPost: Bool) { value = Atomic(canPost ? .granted : .pending) }

    var standing: Standing { value.load(ordering: .acquiring) }
    private func change(_ old: Standing, _ new: Standing) -> Bool { value.compareExchange(expected: old, desired: new, ordering: .acquiringAndReleasing).exchanged }

    /// 看护问到的。「不能投递」不会因为系统仍答「不能」就重试。
    func hear(_ canPost: Bool) {
        if canPost { _ = change(.pending, .granted) || change(.refused, .granted) } else { _ = change(.granted, .pending) }
    }
    /// 宿主报授权变化：只重新定「不能投递」。
    func judgeAgain(_ canPost: Bool) { _ = change(.refused, canPost ? .granted : .pending) }
    /// 核对到点或收到了小步，只对「待证实」作数。
    /// - Returns: 真是刚变成「不能投递」。
    func settle(_ isHeard: Bool) -> Bool { change(.pending, isHeard ? .verified : .refused) && !isHeard }
}
