import Contracts
import Words

/// 界面上出现的全部句子。要改文字只改这里，`WordingTests` 逐条核对。
enum Wording {
    static let recognizing = tr("识别中"), cancel = tr("取消")
    static let copied = tr("已复制"), empty = tr("没有文字")
    static let again = tr("重新选"), retry = tr("重试")

    static func progress(_ done: Int, _ total: Int) -> String { "\(done) / \(total)" }
    static func lines(_ count: Int) -> String { tr("\(count) 行") }
    /// 给旁白念的。
    static func copied(_ count: Int) -> String { tr("已复制 \(count) 行") }
    /// 从提示上重来时没有路由替这里说原因。用户自己取消的不说。
    static func text(for error: ActionError) -> String? {
        switch error {
        case .cancelled: nil
        case .failed(_, let text), .needsSetup(let text): text
        case .needsPermission: tr("缺\(Permission.screenCapture.shortName)权限")
        case .busy: tr("先结束正在进行的任务")
        case .stale: tr("内容或目标变了")
        case .disabled, .missing, .notAccepted: tr("现在不能这样做")
        }
    }
}
