import Contracts
import Foundation

/// 从菜单、搜索跳到设置里的短语一栏时带的参数。只带编号，不带内容。
enum PhrasesReveal {
    static let anchor = "phrases", new = "new", edit = "edit"
    static func target(_ argument: String? = nil) -> RevealTarget { .feature("phrases", anchor: anchor, argument: argument) }
    static func target(editing id: UUID) -> RevealTarget { target("\(edit):\(id.uuidString)") }
}
