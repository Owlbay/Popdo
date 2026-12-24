import Contracts

/// 界面上出现的全部句子。要改文字只改这里，`WordingTests` 逐条核对。
enum Wording {
    static let recognizing = "识别中", cancel = "取消"
    static let copied = "已复制", empty = "没有文字"
    static let again = "重新选", retry = "重试"

    static func progress(_ done: Int, _ total: Int) -> String { "\(done) / \(total)" }
    static func lines(_ count: Int) -> String { "\(count) 行" }
    /// 给旁白念的。
    static func copied(_ count: Int) -> String { "\(copied) \(lines(count))" }
    /// 从提示上重来时没有路由替这里说原因。用户自己取消的不说。
    static func text(for error: ActionError) -> String? {
        switch error {
        case .cancelled: nil
        case .failed(_, let text), .needsSetup(let text): text
        case .needsPermission: "缺录屏权限"
        case .busy: "先结束正在进行的任务"
        case .stale: "内容或目标变了"
        case .disabled, .missing, .notAccepted: "现在不能这样做"
        }
    }
}
