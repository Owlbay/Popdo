import CoreGraphics

/// 一次询问：一句话、可带说明行与一个单选，至多三个按钮。
public struct Question: Sendable {
    public struct Row: Sendable {
        public var symbol: String, title: String, text: String
        public init(symbol: String, title: String, text: String) { self.symbol = symbol; self.title = title; self.text = text }
    }
    public struct Option: Sendable {
        public var id: String, title: String
        public init(id: String, title: String) { self.id = id; self.title = title }
    }
    public struct Choice: Sendable {
        public var label: String, options: [Option], selected: String
        public init(label: String, options: [Option], selected: String) { self.label = label; self.options = options; self.selected = selected }
    }
    public struct Button: Sendable {
        public enum Role: Sendable { case primary, normal, destructive, cancel }
        public var id: String, title: String, role: Role
        public init(id: String, title: String, role: Role = .normal) { self.id = id; self.title = title; self.role = role }
    }
    public var title: String, detail: String?
    /// 说明式的确认（「从现在起记录复制的内容？」）用得到这两项。
    /// 两样都有时，单选是一个弹出菜单，放在 `title` 与 `label` 相同的那一行里，没有这一行就排在最后；没有说明行时逐项列出。
    public var rows: [Row], choice: Choice?
    /// 至多三个，恰好一个 `.cancel`。从左到右写，与界面规格第 6 节的表同一个次序。
    /// 回车是 `.primary`，Esc 是 `.cancel`，⌘⌫ 是最右边那个 `.destructive`；只有一个按钮时回车与 Esc 都是它。
    public var buttons: [Button]
    public init(title: String, detail: String? = nil, rows: [Row] = [], choice: Choice? = nil, buttons: [Button]) {
        self.title = title; self.detail = detail; self.rows = rows; self.choice = choice; self.buttons = buttons
    }
}
public struct Answer: Sendable, Equatable {
    /// 按下的按钮的 `id`。
    public var button: String
    /// 有单选时是选中的那一项的 `id`。
    public var choice: String?
    public init(button: String, choice: String? = nil) { self.button = button; self.choice = choice }
}
/// 能力 `.prompts`。
@MainActor public protocol Prompts: AnyObject {
    /// 不阻塞。设置窗开着就贴在上面，否则居中。Task 取消或组件停用时收起，并按 `.cancel` 那个按钮返回。
    func ask(_ question: Question) async -> Answer
}

/// 不抢焦点的结果提示。
public struct Notice: Sendable {
    public enum Tone: Sendable { case done, plain, warning }
    public enum Place: Sendable {
        case pointer
        /// 贴着这个矩形。CG 全局坐标（左上为原点、逻辑点），与 `CGWindowList`、辅助功能一致；换算由实现做。
        case near(CGRect)
    }
    public var title: String, detail: String?
    public var tone: Tone, place: Place
    /// 至多一个按钮。按了就收起，`stays` 的除外：它等组件 `dismiss`、同 `key` 顶替，或用户点它自带的 ×。
    public var button: String?
    /// false：约 4 秒后自己收起。常驻的要给 `key`，组件才收得掉它。
    public var stays: Bool
    /// 同一个 key 的新提示顶掉旧的；也凭它 `dismiss`。
    public var key: String?
    public init(title: String, detail: String? = nil, tone: Tone = .plain, place: Place = .pointer,
                button: String? = nil, stays: Bool = false, key: String? = nil) {
        self.title = title; self.detail = detail; self.tone = tone; self.place = place
        self.button = button; self.stays = stays; self.key = key
    }
}
/// 能力 `.notices`。
@MainActor public protocol Notices: AnyObject {
    /// 不激活、不收键盘，旁白念一次。弹完不用管：不常驻的到时自己收起，同 `key` 的新提示顶掉旧的，组件停用时全部收起。
    /// - Parameter onButton: 按下按钮时执行。不常驻的此时已经收起，可以接着用同一个 `key` 弹下一条。
    func show(_ notice: Notice, onButton: (@MainActor () -> Void)?)
    /// 收起自己弹的、这个 `key` 的提示；没有就什么也不做。「自己」指这一次启用（设置区是这一次打开）：停用后再调用不影响重新启用后弹的。
    /// 同 `key` 顶替也只在自己弹的之间。
    func dismiss(key: String)
}

/// 能力 `.unsaved`。组件自己的动作要丢掉没保存的内容时用（「关闭全部贴图…」），与关闭功能时同一套询问。
@MainActor public struct UnsavedGate {
    /// 问完本组件的 `unsaved`、存好要存的才返回；没有就直接返回。返回后要接着丢弃，中间不得有 `await`。
    /// 用户取消抛 `.cancelled`，存不进去抛原因，两种都什么也没丢。
    public let settle: @MainActor () async throws(ActionError) -> Void
    public init(settle: @escaping @MainActor () async throws(ActionError) -> Void) { self.settle = settle }
}

extension Capability where Service == UnsavedGate { public static var unsaved: Self { Self("host.unsaved") } }
extension Capability where Service == any Prompts { public static var prompts: Self { Self("host.prompts") } }
extension Capability where Service == any Notices { public static var notices: Self { Self("host.notices") } }
