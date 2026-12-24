import Contracts

/// 命令来源：只读描述，不创建任何业务实例（MOD-01）。
@MainActor final class CommandSource: SearchSource {
    static let id = "commands"
    let descriptor = SearchSourceDescriptor(id: CommandSource.id, title: "命令", order: 0)
    private let center: any CommandCenter
    private let shortcut: (ActionID) -> KeyCombo?
    init(center: any CommandCenter, shortcut: @escaping (ActionID) -> KeyCombo?) { self.center = center; self.shortcut = shortcut }

    func search(_ request: SearchRequest, target: ScreenTarget?, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        let actions = center.actions(for: .empty, target: nil, from: .search)
        let ranked = CommandSearch.ranked(actions, query: request.text) { [center] in Self.plugin(of: $0, in: center.catalog)?.title }
        update(SearchBatch(items: ranked.map { item(for: $0.action, level: $0.level, target: target) }, isFinal: true))
        return nil
    }
    private static func plugin(of action: ActionID, in catalog: Catalog) -> PluginManifest? {
        catalog.owner(of: action).flatMap(catalog.plugin(of:)).flatMap(catalog.plugin)
    }
    private func item(for action: ActionDescriptor, level: Int, target: ScreenTarget?) -> SearchResult {
        let origin = Self.plugin(of: action.id, in: center.catalog)?.title ?? center.catalog.host.title
        let combo = shortcut(action.id), call = Invocation(action: action.id, source: .search, target: action.usesTarget ? target : nil)
        var details: [SearchResult.Detail] = []
        if let combo { details.append(.init(label: "快捷键", value: combo.spokenText)) }
        if !action.aliases.isEmpty { details.append(.init(label: "也叫", value: action.aliases.joined(separator: "、"))) }
        return SearchResult(id: action.id.rawValue, title: action.title, icon: .symbol(action.symbol), origin: origin, level: level, shortcut: combo?.displayText, details: details,
                            actions: [.init(id: "run", title: "执行", symbol: action.symbol, effect: .run { [center] in
                                _ = try? center.start(call)   // 失败由 onFailure 统一提示
                            })])
    }
}
