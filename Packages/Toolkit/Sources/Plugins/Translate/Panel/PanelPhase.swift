import Contracts
import TranslateCommon

/// 译文一侧此刻是什么。
package enum PanelPhase: Equatable {
    /// 还没开始。
    case idle
    /// 已收到的片段是到此刻为止的全文，没有时为 nil。
    case running(Working?, partial: String?)
    case waiting(Waiting)
    case done(TranslationOutput)
    /// 收到一半断了，或用户叫停。
    case unfinished(String)
    /// 改过原文，旧译文不再算数。
    case stale(String)
    /// 原文出自的那张图改过，字已经全部清掉（XFR-05）。
    case outdated
    case failed(TranslationFailure)
    /// 走不了，原文照旧可改。
    case blocked(PanelBlock)
}
/// 不必开始就知道走不了的原因。
package enum PanelBlock: Equatable {
    /// 一个引擎都没开。
    case allOff
    /// 开着的引擎都没有可用的服务配置。
    case noService(engine: String)
    /// 这条路线所属的引擎没开。
    case closed(engine: String)
    /// 首选指着的服务不在了。
    case preferredMissing
    /// 这次选的服务不在了。
    case gone(service: String)
    case systemOnly
}
