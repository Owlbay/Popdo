import AppWords
import Contracts
import Foundation

/// 外部交来一样内容时能做什么：拖入、粘贴用 `.intake`，系统选词用 `.service`。只看清单与开关，不创建实例、不读内容（TRN-01）。
enum ExternalEntry {
    enum Answer {
        case ready([ActionDescriptor])
        /// 有能处理的，但功能关着。
        case closed(ComponentID)
        case none
    }
    @MainActor static func answer(for kind: Content.Kind, from entry: EntryID, in center: any CommandCenter) -> Answer {
        let ready = center.actions(for: kind, target: nil, from: entry)
        guard ready.isEmpty else { return .ready(ready) }
        let closed = center.catalog.actions.compactMap { action -> (action: ActionDescriptor, component: ComponentID)? in
            guard case .start = action.role, let error = center.availability(of: action.id, kind: kind, from: entry),
                  case .component(let id) = FailureNotice.destination(for: error, in: center.catalog) else { return nil }
            return (action, id)
        }.min { ($0.action.placement.tier.rawValue, $0.action.placement.order, $0.action.id) < ($1.action.placement.tier.rawValue, $1.action.placement.order, $1.action.id) }
        return closed.map { .closed($0.component) } ?? .none
    }

    /// 能在一个文件夹里搜索的来源。关着的抛 `.disabled`，指得出去哪儿开启。
    @MainActor static func folderSource(in center: any CommandCenter) throws(ActionError) -> String {
        guard let found = center.catalog.components.lazy.compactMap({ component in
            component.sources.first { $0.understandsTokens && $0.categories.contains(.folders) }.map { (component: component.id, source: $0.id) }
        }).first else { throw .notAccepted }
        guard center.searchSources.contains(where: { $0.source.id == found.source }) else { throw .disabled(found.component) }
        return found.source
    }
    /// 把用户交来的文件夹换成搜索里的位置。标签由来源自己写，与逐字打出这个路径得到的一样。
    @MainActor static func place(of folder: URL, in center: any CommandCenter) throws(ActionError) -> SearchToken {
        let source = try folderSource(in: center), path = folder.path
        guard let (tokens, rest) = center.liftSearch(source, path.hasSuffix("/") ? path : path + "/", at: nil), rest.isEmpty,
              let place = tokens.last(where: { $0.trail != nil }) else { throw .failed(.file, tr("路径里有不成对的引号，先改名")) }   // 引号没收尾，后面的斜杠都不算
        return place
    }
}
