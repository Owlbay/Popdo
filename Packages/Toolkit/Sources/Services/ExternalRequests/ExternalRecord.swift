import Contracts
import os

/// 一次外接请求留下的全部诊断。没有能放正文、地址、密钥或文件名的字段。
public struct ExternalRecord: Sendable, Equatable {
    public enum Kind: String, Sendable { case business, test, list }
    public var kind: Kind
    public var component: ComponentID
    /// 用户勾过「不再询问」，这次没有弹确认框。
    public var isUnasked = false
    /// 为 false 时请求还没有发出去。
    public var isSent: Bool
    /// "ok" 或错误类别。
    public var outcome: String
    public var milliseconds: Int
    public var sentBytes: Int, receivedBytes: Int

    private static let logger = Logger(subsystem: "local.popdo.app", category: "external")
    public static func write(_ record: ExternalRecord) {
        logger.info("""
            \(record.kind.rawValue, privacy: .public) \(record.component.rawValue, privacy: .public) \(record.outcome, privacy: .public) \
            unasked=\(record.isUnasked) sent=\(record.isSent) \(record.milliseconds)ms out=\(record.sentBytes) in=\(record.receivedBytes)
            """)
    }
}
