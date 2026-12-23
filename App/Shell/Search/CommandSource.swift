import Contracts

/// 命令来源：只读描述，不创建任何业务实例（MOD-01）。
@MainActor final class CommandSource: SearchSource {
    let id = "commands", title = "命令"
    private let center: any CommandCenter
    private let shortcut: (ActionID) -> KeyCombo?
    init(center: any CommandCenter, shortcut: @escaping (ActionID) -> KeyCombo?) { self.center = center; self.shortcut = shortcut }

    func search(_ query: String, update: @escaping @MainActor (SearchOutcome) -> Void) -> Task<Void, Never>? {
        let actions = center.actions(for: .empty, target: nil, from: .search)
        let ranked = CommandSearch.rank(actions, query: query) { [center] in Self.plugin(of: $0, in: center.catalog)?.title }
        update(.finished(ranked.map(item)))
        return nil
    }
    private static func plugin(of action: ActionID, in catalog: Catalog) -> PluginManifest? {
        catalog.owner(of: action).flatMap(catalog.plugin(of:)).flatMap(catalog.plugin)
    }
    private func item(for action: ActionDescriptor) -> SearchItem {
        let origin = Self.plugin(of: action.id, in: center.catalog)?.title ?? center.catalog.host.title
        let combo = shortcut(action.id)
        var details: [(label: String, value: String)] = []
        if let combo { details.append((label: "快捷键", value: combo.spokenText)) }
        if !action.aliases.isEmpty { details.append((label: "也叫", value: action.aliases.joined(separator: "、"))) }
        return SearchItem(id: action.id.rawValue, title: action.title, symbol: action.symbol, origin: origin, shortcut: combo?.displayText, details: details,
                          actions: [.init(id: "run", title: "执行", symbol: action.symbol) { [center] in
                              _ = try? center.start(Invocation(action: action.id, source: .search))   // 失败由 onFailure 统一提示
                          }])
    }
}
