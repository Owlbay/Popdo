import Contracts

/// 「正在运行」页的一行。只描述，不持有实例；点了什么由页面照 `Button` 去做。
public struct ActivityRow: Identifiable, Equatable, Sendable {
    public enum ID: Hashable, Sendable {
        case release(ComponentID), session(InvocationID), activity(ComponentID, String), holding(ActionID), unsaved(ContentVersion)
    }
    /// 进行中、一直开着、留着的内容。
    public enum Group: Sendable, CaseIterable { case running, standing, kept }
    public enum Mark: Sendable { case none, recording, spinner, warning }
    public enum Button: Equatable, Sendable {
        /// 认准会话编号，页面开着时会话换了也不会停错。
        case control(SessionControl, InvocationID), cancel(InvocationID)
        /// 以这个入口发起组件自己的动作。
        case action(ActionID, from: EntryID)
        /// 关掉整个组件，与功能页的开关是同一件事。
        case closeComponent(ComponentID)
        case retryRelease(ComponentID)
        /// 回到这份没保存的内容。
        case open(ComponentID, ContentVersion)
    }
    public struct Labeled: Equatable, Sendable {
        /// `symbol` 空即只有文字。
        public var title: String, symbol: String, button: Button
        public init(_ title: String, symbol: String = "", _ button: Button) { self.title = title; self.symbol = symbol; self.button = button }
    }
    public var id: ID, group: Group, owner: ComponentID
    public var title: String, symbol: String
    public var detail: String?
    /// 带计时的会话才有。排在 `detail` 前面，由页面在显示期间自己按时钟算。
    public var clock: SessionClock?
    public var mark: Mark
    public var buttons: [Labeled]

    init(_ id: ID, _ group: Group, owner: ComponentID, title: String, symbol: String, detail: String? = nil, clock: SessionClock? = nil,
         mark: Mark = .none, buttons: [Labeled] = []) {
        self.id = id; self.group = group; self.owner = owner; self.title = title; self.symbol = symbol
        self.detail = detail; self.clock = clock; self.mark = mark; self.buttons = buttons
    }
}

/// 还没有停干净的组件。运行时的 `ComponentState` 在别的目标里，由页面换成它。
public enum Unreleased: Equatable, Sendable {
    case stopping
    /// 原因，如「仍占用：麦克风」。
    case failed(String)
}
