import AppWords
import Contracts

/// 没有开启的动作与功能本身（QCK-04）。只在本机拿查询词比对目录：关着的组件没有实例，查询词到不了它。
@MainActor final class FeatureSource: SearchSource {
    /// 同级时排在命令后面、应用前面。没有名字：它是命令的补充，不写进搜索框的占位字。
    let descriptor = SearchSourceDescriptor(id: "features", title: "", order: 1, categories: [.commands])
    /// 同一个组件的动作开起来是一回事，命中再多也只列这几行。
    private static let perComponent = 3
    /// 与所在功能是一回事的组件，与组件是一回事的动作：只列功能、动作那一行。按编号认，不比名称：译名各写各的，差一个字就多出一行。
    static let wholeFeature: Set<ComponentID> = ["capture.shot", "ocr.text", "shortcuts.map", "phrases.list"]
    static let wholeComponent: [ComponentID: ActionID] = ["capture.scroll": "capture.scroll.start", "speech.dictation": "speech.dictation.start"]
    private let center: any CommandCenter, features: PluginCenterModel
    private let isOn: (ComponentID) -> Bool, reveal: (RevealTarget) -> Void

    init(center: any CommandCenter, features: PluginCenterModel, isOn: @escaping (ComponentID) -> Bool, reveal: @escaping (RevealTarget) -> Void) {
        self.center = center; self.features = features; self.isOn = isOn; self.reveal = reveal
    }

    func search(_ request: SearchRequest, target: ScreenTarget?, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        let isBlank = request.text.allSatisfy(\.isWhitespace)
        update(SearchBatch(items: isBlank ? [] : closedActions(request.text) + names(request.text), isFinal: true))
        return nil
    }

    private func closedActions(_ query: String) -> [SearchResult] {
        guard !features.isRecovering else { return [] }   // 恢复模式下开了也不运行
        var counts: [ComponentID: Int] = [:]
        let actions = center.catalog.components.filter { !isOn($0.id) }.flatMap(\.actions).filter {
            guard case .start = $0.role else { return false }
            return $0.scope == .global && $0.entries.contains(.search) && $0.accepts.contains(.empty)
        }
        return CommandSearch.ranked(actions, query: query).compactMap { action, level in
            guard let owner = center.catalog.owner(of: action.id) else { return nil }
            counts[owner, default: 0] += 1
            guard counts[owner]! <= Self.perComponent else { return nil }
            return closed("action.\(action.id)", action.title, action.symbol, origin: center.catalog.plugin(of: owner).flatMap(center.catalog.plugin)?.title ?? "", level: level) { [self] in await enable(owner) }
        }
    }
    /// 功能名与组件名。回车是去它的设置，不如动作要紧，所以只与「包含」同级，排在命令后面。
    private func names(_ query: String) -> [SearchResult] {
        center.catalog.plugins.flatMap { plugin -> [SearchResult] in
            let parts = plugin.components.filter { !$0.isShared }
            guard !parts.isEmpty else { return [] }
            var found: [SearchResult] = []
            let isListed = matches(plugin.title, plugin.searchNames, query)
            if isListed {
                let id = "plugin.\(plugin.id)"
                if parts.contains(where: { isOn($0.id) }) || features.isRecovering { found.append(open(id, plugin.title, plugin.symbol, .feature(plugin.id))) } else {
                    found.append(closed(id, plugin.title, plugin.symbol, origin: tr("设置"), level: 3) { [self] in await enable(plugin.id) })
                }
            }
            for part in parts where !Self.wholeFeature.contains(part.id) && matches(part.title, part.searchNames, query) {
                // 中文分得开的两个名称可能译成同一个词：功能那一行已经在了，再列就是分不出的两行。
                if isListed && part.title == plugin.title { continue }
                let id = "component.\(part.id)", symbol = features.symbol(of: part.id)
                if isOn(part.id) || features.isRecovering { found.append(open(id, part.title, symbol, .component(part.id))) }
                // 那个动作已经有一行，做的是同一件事。
                else if !part.actions.contains(where: { $0.id == Self.wholeComponent[part.id] && $0.entries.contains(.search) }) {
                    found.append(closed(id, part.title, symbol, origin: tr("设置"), level: 3) { [self] in await enable(part.id) })
                }
            }
            return found
        }
    }
    /// 公共部分没有自己的开关，开的是整个功能。
    private func enable(_ id: ComponentID) async {
        if center.catalog.component(id)?.isShared == true, let plugin = center.catalog.plugin(of: id) { await enable(plugin) } else { await features.setComponent(id, on: true) }
    }
    private func enable(_ id: PluginID) async {
        await features.setPlugin(id, on: true)
        if features.choosing != nil { reveal(.feature(id)) }   // 没有默认项，要用户先勾
    }
    private func matches(_ title: String, _ names: SearchNames, _ query: String) -> Bool {
        var one = ActionDescriptor(id: "", title: title)
        one.searchNames = names
        return !CommandSearch.rank([one], query: query).isEmpty
    }

    private func open(_ id: String, _ title: String, _ symbol: String, _ place: RevealTarget) -> SearchResult {
        SearchResult(id: id, title: title, icon: .symbol(symbol), origin: tr("设置"), level: 3,
                     actions: [.init(id: "open", title: tr("打开"), symbol: symbol, effect: .run { [reveal] in reveal(place) })])
    }
    private func closed(_ id: String, _ title: String, _ symbol: String, origin: String, level: Int, enable: @escaping @MainActor @Sendable () async -> Void) -> SearchResult {
        SearchResult(id: id, title: title, icon: .symbol(symbol), origin: origin, level: level, accessories: [.button(tr("去开启"))], isDimmed: true,
                     actions: [.init(id: "enable", title: tr("去开启"), symbol: "switch.2", staysOpen: true, effect: .run { await enable() })])
    }
}
