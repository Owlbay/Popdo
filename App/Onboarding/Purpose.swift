import AppWords
import Contracts

/// 首次打开的用途（QCK-01）。
enum Purpose: CaseIterable {
    case recommended, search, shots, custom

    var title: String { switch self { case .recommended: tr("推荐"); case .search: tr("只用搜索"); case .shots: tr("截图与标注"); case .custom: tr("自选") } }

    /// 除「自选」以外各用途选中的组件，都只取已交付的。一样也没有的、与「推荐」选出同样东西的不出现。
    static func presets(in catalog: Catalog) -> [(purpose: Purpose, components: Set<ComponentID>)] {
        let own = catalog.components.filter { !$0.isShared }, all = Set(own.map(\.id)), usual = Set(own.filter(\.enabledByDefault).map(\.id))
        let rest: [(purpose: Purpose, components: Set<ComponentID>)] = [
            (.search, all.intersection(["search.apps", "search.files"])), (.shots, all.intersection(["capture.shot", "capture.editor", "capture.pin"])),
        ]
        return (usual.isEmpty ? [] : [(.recommended, usual)]) + rest.filter { !$0.components.isEmpty && $0.components != usual }
    }
}

/// 首次打开窗里的一个功能与它能勾的组件。公共部分跟着功能走，不列。
struct PurposeFeature: Identifiable {
    struct Part: Identifiable { let id: ComponentID, title: String }
    let id: PluginID, title: String, symbol: String, parts: [Part]

    static func all(in catalog: Catalog) -> [Self] {
        catalog.plugins.compactMap { plugin in
            let parts = plugin.components.filter { !$0.isShared }.map { Part(id: $0.id, title: $0.title) }
            return parts.isEmpty ? nil : Self(id: plugin.id, title: plugin.title, symbol: plugin.symbol, parts: parts)
        }
    }
}

/// 点「开始」时要改的组件开关，只有与现在不同的。
struct FirstRunChoice: Equatable {
    var components: [ComponentID: Bool] = [:]
    /// 勾选时已经问过、也答应了的，开启时照它落实。
    var agreed: [ComponentID: Consent] = [:]
    /// 「自动检查更新」勾没勾，没有那一行时为空。
    var checksUpdates: Bool?
}
