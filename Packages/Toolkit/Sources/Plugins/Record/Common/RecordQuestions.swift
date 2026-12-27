import Contracts
import Words

extension Question.Icon {
    /// 录制停了、没录到、打不开：已经出错。
    public static var recordFailure: Question.Icon { .init("exclamationmark.triangle", tone: .failure) }
}
extension Prompts {
    /// 宿主不会替我们提示的失败，自己说一句；已经交代过的不重复。
    public func explain(_ error: ActionError) async {
        if case .failed(let code, let text) = error, code != .told { _ = await ask(Question(title: text, icon: .recordFailure, buttons: [.init(id: "close", title: tr("关闭"), role: .cancel)])) }
    }
}
