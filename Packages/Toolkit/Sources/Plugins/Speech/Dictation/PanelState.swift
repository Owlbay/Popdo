import Contracts
import Foundation
import Words

/// 屏幕上该有什么。窗口只是它的投影，规则都在这里和 `Wording` 里查。
struct PanelState: Equatable {
    enum Strip: Equatable {
        case none
        case listening(Listening)
        case transcribing(draft: String)
        /// `hasButton`：对应的能力没领到时只有一句话。
        case notice(Tip, hasButton: Bool)
    }
    struct Listening: Equatable {
        /// 波形至多几根。
        static let bars = 26
        var isHold: Bool
        /// 现在绑着的键，如「⌃⌘M」；没绑为 nil。
        var key: String?
        var draft = ""
        var seconds = 0
        /// 0…1，新的在后面。
        var levels: [Double] = []
    }
    /// 等用户校对的文字。
    struct Review: Equatable {
        var text: String
        var note: Note?
        /// 能插入时是那个应用的名字（认不出名字为空串）；不能插入为 nil。
        var target: String?
        var hasCopyFailed = false
        var canTranslate = false, canRedo = false
        /// 已经收下，正在复制或插入：按钮不可点，字也不能改。
        var isBusy = false
        /// 插入时让开，免得挡着或抢走键盘。
        var isHidden = false

        var primary: String {
            if hasCopyFailed { return tr("再复制一次") }
            guard let target else { return tr("复制") }
            return target.isEmpty ? tr("插入") : tr("插入到「\(target)」")
        }
        /// 主按钮放不下整句时的写法。
        var shortPrimary: String { !hasCopyFailed && target?.isEmpty == false ? tr("插入") : primary }
        var canDeliver: Bool { !isBusy && !text.allSatisfy(\.isWhitespace) }
    }
    var strip = Strip.none
    var review: Review?
    var isEmpty: Bool { strip == .none && review == nil }
}

/// 浮条与结果面板上能做的事。
enum PanelCommand: Equatable {
    case stop, cancel
    /// 提示上的按钮、×。
    case act, dismiss
    case edit(String), deliver, copy, translate, redo, discard
    /// 警告条里的「去允许」。
    case allow
    /// 结果面板得到或失去键盘：目标可能变了。
    case focusChanged
}

/// 正式实现 `PanelWindows`。测试只记下「显示了什么」。
@MainActor protocol PanelSurface: AnyObject {
    var send: (PanelCommand) -> Void { get set }
    /// 什么都不该有时窗口全部关掉。
    func show(_ state: PanelState)
    /// 带到前面，结果面板同时拿到键盘。
    func bringForward()
    /// 按下交付的那个键抬起以后返回真，没有键按着就立即返回。等的时候键盘给了别处或面板关了，返回假。
    func keyReleased() async -> Bool
}
