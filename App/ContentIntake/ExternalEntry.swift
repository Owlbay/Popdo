import Contracts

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
}
