import Contracts
import Foundation

/// 为什么现在不能插入，结果面板据此只留「复制」。
public enum InsertionBlock: Sendable, Equatable {
    /// 应用、窗口、控件或光标变了。一旦出现就不再恢复。
    case changed
    case secure, terminal, hasSelection, notFound, needsPermission
}
public enum InsertionOutcome: Sendable, Equatable { case inserted, unverified }

/// 开始听写时记下的目标。不透明，细节在实现方手里。
public struct InsertionTicket: Sendable, Hashable {
    public let id: UUID
    public let appName: String?
    public init(id: UUID = UUID(), appName: String?) { self.id = id; self.appName = appName }
}

/// 能力 `.textInsertion`：把文字写进别的应用（T32）。可缺席，缺了听写只有「复制」。
@MainActor public protocol TextInsertion: AnyObject {
    /// 开始听写时调用一次。不弹授权；没权限、认不出也照样返回凭据，之后 `check` 给出原因。
    func capture() async -> InsertionTicket
    /// 此刻还能不能插入。只读。
    func check(_ ticket: InsertionTicket) async -> InsertionBlock?
    /// 先复核再写，只写一次。复核不过抛 `.stale`、不写，原因再用 `check` 取。
    /// 抛别的错一律当作「可能已写进去」，调用方不会再试。
    func insert(_ text: String, into ticket: InsertionTicket) async throws(ActionError) -> InsertionOutcome
    func discard(_ ticket: InsertionTicket)
}
extension Capability where Service == any TextInsertion { public static var textInsertion: Self { Self("speech.insertion") } }
