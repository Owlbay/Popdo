import Contracts

/// 宿主喂进来的 Popdo 自己的一个全局键，只转述，不判断。
public struct OwnKey: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        /// 已注册成功。录键期间暂时撤下的也算。
        case active
        /// 没注册上，与 `HotkeyRejection` 的三种一一对应。
        case occupied, reserved, refusedBySystem
        /// 撤下。`needs` 列出能提供的功能，空表示没有功能能提供。
        case featureOff(Feature), needs([Feature])
        /// 别的撤下原因，含按组件整体暂停。
        case idle
    }
    public struct Feature: Sendable, Equatable {
        public var id: ComponentID, title: String
        public init(id: ComponentID, title: String) { self.id = id; self.title = title }
    }
    public var id: ActionID, title: String, aliases: [String], symbol: String, combo: KeyCombo, state: State
    /// 其他语言的名称，只供查找。
    public var searchNames: SearchNames
    public init(id: ActionID, title: String, aliases: [String] = [], symbol: String = "", combo: KeyCombo, state: State, searchNames: SearchNames = SearchNames()) {
        self.id = id; self.title = title; self.aliases = aliases; self.symbol = symbol; self.combo = combo; self.state = state; self.searchNames = searchNames
    }
}
/// 固定按键的一行。同名的几个键并成一行，编号取第一个的。
public struct FixedKey: Sendable, Equatable {
    /// `place` 是所在界面的名字，如「搜索」。
    public var id: ActionID, title: String, scope: ScopeID, place: String, combos: [KeyCombo]
    /// 没列出的只用来判断全局键撞上了谁，不进条目、计数与反查。
    public var isListed: Bool
    public init(id: ActionID, title: String, scope: ScopeID, place: String, combos: [KeyCombo], isListed: Bool = true) {
        self.id = id; self.title = title; self.scope = scope; self.place = place; self.combos = combos; self.isListed = isListed
    }
}
extension [FixedKey] {
    /// 全局键撞上的是哪一个。几个界面都有时先认列出的：用户在「固定按键」里找得到它。
    public func owner(of combo: KeyCombo) -> FixedKey? {
        let found = filter { $0.combos.contains(combo) }
        return found.first(where: \.isListed) ?? found.first
    }
}
/// 两组都已排好序，目录照这个次序给条目。
public struct OwnKeys: Sendable, Equatable {
    public var global: [OwnKey], fixed: [FixedKey]
    public init(global: [OwnKey] = [], fixed: [FixedKey] = []) { self.global = global; self.fixed = fixed }
}
