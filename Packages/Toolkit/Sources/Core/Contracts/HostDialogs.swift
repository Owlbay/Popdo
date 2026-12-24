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
    public var rows: [Row], choice: Choice?
    /// 至多三个，恰好一个 `.cancel`。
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
    /// 至多一个按钮。
    public var button: String?
    /// false：约 4 秒后自己收起。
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
    func show(_ notice: Notice, onButton: (@MainActor () -> Void)?)
    /// 收起本组件这个 `key` 的提示；没有就什么也不做。
    func dismiss(key: String)
}

extension Capability where Service == any Prompts { public static var prompts: Self { Self("host.prompts") } }
extension Capability where Service == any Notices { public static var notices: Self { Self("host.notices") } }
