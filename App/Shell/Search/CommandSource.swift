import AppWords
import Contracts

/// 命令来源：只读描述，不创建任何业务实例（MOD-01）。
@MainActor final class CommandSource: SearchSource {
    static let id = "commands"
    let descriptor = SearchSourceDescriptor(id: CommandSource.id, title: tr("命令"), order: 0, categories: [.commands])
    private let center: any CommandCenter
    private let shortcut: (ActionID) -> KeyCombo?
    private let favorites: FavoritesStore?, onFull: () -> Void
    /// - Parameter favorites: 常用项；不给就没有「固定」。
    /// - Parameter onFull: 满了还要固定，去说明原因。
    init(center: any CommandCenter, shortcut: @escaping (ActionID) -> KeyCombo?, favorites: FavoritesStore? = nil, onFull: @escaping () -> Void = {}) {
        self.center = center; self.shortcut = shortcut; self.favorites = favorites; self.onFull = onFull
    }

    func search(_ request: SearchRequest, target: ScreenTarget?, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        let actions = center.actions(for: .empty, target: nil, from: .search)
        let pinned = favorites?.visible ?? []
        // 空词时常用项排最前；有词时只看匹配得多好。
        let sorted = pinned.compactMap { id in actions.first { $0.id == id } } + actions.filter { !pinned.contains($0.id) }
        var ranked = CommandSearch.ranked(request.text.allSatisfy(\.isWhitespace) ? sorted : actions, query: request.text) { [center] in Self.plugin(of: $0, in: center.catalog)?.title }
        // 功能名也认其他语言的。只算「包含」，排在后面：`screenshot` 要先给「区域截图」，不是截图功能的每一条。
        let found = Set(ranked.map(\.action.id)), others = Set(CommandSearch.ranked(center.catalog.plugins.map(Self.foreign), query: request.text).map(\.action.id.rawValue))
        ranked += actions.filter { !found.contains($0.id) && Self.plugin(of: $0.id, in: center.catalog).map { others.contains($0.id.rawValue) } == true }.map { ($0, 3) }
        update(SearchBatch(items: ranked.map { item(for: $0.action, level: $0.level, target: target, isPinned: pinned.contains($0.action.id)) }, isFinal: true))
        return nil
    }
    /// 只带着功能在其他语言里的名称，拿去比对。
    private static func foreign(_ plugin: PluginManifest) -> ActionDescriptor {
        var one = ActionDescriptor(id: ActionID(rawValue: plugin.id.rawValue), title: "")
        one.searchNames = plugin.searchNames
        return one
    }
    private static func plugin(of action: ActionID, in catalog: Catalog) -> PluginManifest? {
        catalog.owner(of: action).flatMap(catalog.plugin(of:)).flatMap(catalog.plugin)
    }
    private func item(for action: ActionDescriptor, level: Int, target: ScreenTarget?, isPinned: Bool) -> SearchResult {
        let origin = Self.plugin(of: action.id, in: center.catalog)?.title ?? center.catalog.host.title
        let combo = shortcut(action.id), call = Invocation(action: action.id, source: .search, target: action.usesTarget ? target : nil)
        var details: [SearchResult.Detail] = []
        if let combo { details.append(.init(label: tr(key: .init("shortcut.one", defaultValue: "快捷键", comment: "搜索结果里单个组合键的标签")), value: combo.spokenText)) }
        if !action.aliases.isEmpty { details.append(.init(label: tr("也叫"), value: Words.list(action.aliases))) }
        return SearchResult(id: action.id.rawValue, title: action.title, icon: .symbol(action.symbol), origin: origin, level: level, shortcut: combo?.displayText, accessories: isPinned ? [.symbol("pin.fill", name: tr(key: .init("favorites.on", defaultValue: "已固定", comment: "旁白：这条命令已在菜单栏的常用项里")))] : [], details: details,
                            actions: [.init(id: "run", title: tr("执行"), symbol: action.symbol, effect: .run { [center] in
                                _ = try? center.start(call)   // 失败由 onFailure 统一提示
                            })] + pin(action, isPinned: isPinned))
    }
    private func pin(_ action: ActionDescriptor, isPinned: Bool) -> [SearchResult.Action] {
        guard let favorites, favorites.canPin(action.id) else { return [] }
        if isPinned { return [.init(id: "unpin", title: FavoritesSection.remove, symbol: "pin.slash", startsGroup: true, staysOpen: true, effect: .run { favorites.unpin(action.id) })] }
        // 浮层里不放点不了的，满了也能点，由通用页说明。
        return [.init(id: "pin", title: tr(key: .init("favorites.add", defaultValue: "固定", comment: "动作：把命令放进菜单栏的常用项。文件、应用的「固定」是另一回事")), symbol: "pin", startsGroup: true, staysOpen: !favorites.isFull, effect: .run { [onFull] in if !favorites.pin(action.id) { onFull() } })]
    }
}
