import Contracts

/// 命令来源：只读描述，不创建任何业务实例（MOD-01）。
@MainActor final class CommandSource: SearchSource {
    static let id = "commands"
    let descriptor = SearchSourceDescriptor(id: CommandSource.id, title: "命令", order: 0, categories: [.commands])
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
        let ranked = CommandSearch.ranked(request.text.allSatisfy(\.isWhitespace) ? sorted : actions, query: request.text) { [center] in Self.plugin(of: $0, in: center.catalog)?.title }
        update(SearchBatch(items: ranked.map { item(for: $0.action, level: $0.level, target: target, isPinned: pinned.contains($0.action.id)) }, isFinal: true))
        return nil
    }
    private static func plugin(of action: ActionID, in catalog: Catalog) -> PluginManifest? {
        catalog.owner(of: action).flatMap(catalog.plugin(of:)).flatMap(catalog.plugin)
    }
    private func item(for action: ActionDescriptor, level: Int, target: ScreenTarget?, isPinned: Bool) -> SearchResult {
        let origin = Self.plugin(of: action.id, in: center.catalog)?.title ?? center.catalog.host.title
        let combo = shortcut(action.id), call = Invocation(action: action.id, source: .search, target: action.usesTarget ? target : nil)
        var details: [SearchResult.Detail] = []
        if let combo { details.append(.init(label: "快捷键", value: combo.spokenText)) }
        if !action.aliases.isEmpty { details.append(.init(label: "也叫", value: action.aliases.joined(separator: "、"))) }
        return SearchResult(id: action.id.rawValue, title: action.title, icon: .symbol(action.symbol), origin: origin, level: level, shortcut: combo?.displayText, accessories: isPinned ? [.symbol("pin.fill", name: "已固定")] : [], details: details,
                            actions: [.init(id: "run", title: "执行", symbol: action.symbol, effect: .run { [center] in
                                _ = try? center.start(call)   // 失败由 onFailure 统一提示
                            })] + pin(action, isPinned: isPinned))
    }
    private func pin(_ action: ActionDescriptor, isPinned: Bool) -> [SearchResult.Action] {
        guard let favorites, favorites.canPin(action.id) else { return [] }
        if isPinned { return [.init(id: "unpin", title: "取消固定", symbol: "pin.slash", startsGroup: true, staysOpen: true, effect: .run { favorites.unpin(action.id) })] }
        // 浮层里不放点不了的，满了也能点，由通用页说明。
        return [.init(id: "pin", title: "固定", symbol: "pin", startsGroup: true, staysOpen: !favorites.isFull, effect: .run { [onFull] in if !favorites.pin(action.id) { onFull() } })]
    }
}
