/// 登记前整批校验的结果。纯函数，与声明次序无关（MOD-04）。
public struct Catalog: Sendable {
    public struct Conflict: Sendable, Hashable {
        public enum Reason: String, Sendable {
            case duplicatePlugin, duplicateComponent, duplicateAction
            /// 与宿主保留的 ID 重名：只隔离插件一方，设置与退出永远可用（HST-01）。
            case reservedID
            case incompatibleContract
        }
        public let reason: Reason
        public let id: String
        /// 涉及的来源（插件或「插件/组件」），已排序，供界面提示。
        public let sources: [String]
    }

    /// 已剔除被隔离的插件、组件与动作，按 order、id 排序，不含宿主。
    public private(set) var plugins: [PluginManifest] = []
    public private(set) var conflicts: [Conflict] = []
    public let host: ComponentManifest
    private var componentIndex: [ComponentID: (plugin: PluginID?, manifest: ComponentManifest)] = [:]
    private var actionIndex: [ActionID: (owner: ComponentID, action: ActionDescriptor)] = [:]

    /// - Parameter host: 宿主自己的动作，`id` 必须是 `.host`。
    public init(host: ComponentManifest, plugins manifests: [PluginManifest]) {
        precondition(host.id == .host)
        self.host = host
        let sorted = manifests.sorted { ($0.order, $0.id, $0.title) < ($1.order, $1.id, $1.title) }
        let compatible = sorted.filter { $0.contract == contractVersion }
        var found: Set<Conflict> = []
        for bad in sorted where bad.contract != contractVersion {
            found.insert(Conflict(reason: .incompatibleContract, id: bad.id.rawValue, sources: [bad.title]))
        }

        // 先在全部清单上计数，再决定隔离谁：被隔离模块的动作也参与计数，结果才只取决于集合。
        let pairs = compatible.flatMap { plugin in plugin.components.map { (plugin: plugin.id, component: $0) } }
        let pluginGroups = Dictionary(grouping: compatible, by: \.id)
        let componentGroups = Dictionary(grouping: pairs, by: \.component.id)
        let actionGroups = Dictionary(grouping: pairs.flatMap { pair in
            pair.component.actions.map { (action: $0.id, source: "\(pair.plugin)/\(pair.component.id)") }
        }, by: \.action)
        let reserved = Set(host.actions.map(\.id))

        for (id, group) in pluginGroups where group.count > 1 {
            found.insert(Conflict(reason: .duplicatePlugin, id: id.rawValue, sources: group.map(\.title).sorted()))
        }
        for (id, group) in componentGroups where group.count > 1 || id == .host {
            found.insert(Conflict(reason: id == .host ? .reservedID : .duplicateComponent, id: id.rawValue,
                                  sources: group.map { "\($0.plugin)/\($0.component.title)" }.sorted()))
        }
        for (id, group) in actionGroups where group.count > 1 || reserved.contains(id) {
            found.insert(Conflict(reason: reserved.contains(id) ? .reservedID : .duplicateAction, id: id.rawValue,
                                  sources: group.map(\.source).sorted()))
        }

        var misused: [EntryID: [String]] = [:]
        for var plugin in compatible where pluginGroups[plugin.id]?.count == 1 {
            plugin.components.removeAll { $0.id == .host || componentGroups[$0.id]!.count > 1 }
            for index in plugin.components.indices {
                // 保留入口不能当成自己的界面：否则外部入口的限制、宿主入口的身份都能被一份清单改掉（CTL-08）。
                // 只剔除那一项，每个入口合成一条 `.reservedID` 冲突，组件照常登记。
                for entry in EntryID.reserved.intersection(plugin.components[index].surfaces) {
                    misused[entry, default: []].append("\(plugin.id)/\(plugin.components[index].title)")
                }
                plugin.components[index].surfaces.removeAll(where: EntryID.reserved.contains)
                plugin.components[index].actions.removeAll { actionGroups[$0.id]!.count > 1 || reserved.contains($0.id) }
                register(plugin.components[index], in: plugin.id)
            }
            if !plugin.components.isEmpty { plugins.append(plugin) }
        }
        for (entry, sources) in misused { found.insert(Conflict(reason: .reservedID, id: entry.rawValue, sources: sources.sorted())) }
        register(host, in: nil)
        conflicts = found.sorted { ($0.id, $0.reason.rawValue) < ($1.id, $1.reason.rawValue) }
    }
    private mutating func register(_ component: ComponentManifest, in plugin: PluginID?) {
        componentIndex[component.id] = (plugin, component)
        for action in component.actions { actionIndex[action.id] = (component.id, action) }
    }

    /// 可开关的组件，不含宿主。
    public var components: [ComponentManifest] { plugins.flatMap(\.components) }
    /// 含宿主动作。
    public var actions: [ActionDescriptor] { host.actions + components.flatMap(\.actions) }
    public func component(_ id: ComponentID) -> ComponentManifest? { componentIndex[id]?.manifest }
    public func plugin(_ id: PluginID) -> PluginManifest? { plugins.first { $0.id == id } }
    /// 宿主返回 nil。
    public func plugin(of id: ComponentID) -> PluginID? { componentIndex[id]?.plugin }
    public func action(_ id: ActionID) -> ActionDescriptor? { actionIndex[id]?.action }
    public func owner(of id: ActionID) -> ComponentID? { actionIndex[id]?.owner }
    /// 把保存过的动作编号换成现在的：本来就是现在的原样返回，是某个动作 `formerIDs` 里的返回那个动作的编号，都不是返回 nil。
    public func currentID(for id: ActionID) -> ActionID? {
        if actionIndex[id] != nil { return id }
        return actions.first { $0.formerIDs.contains(id) }?.id
    }
    /// 全部组件声明的自有入口，已不含保留入口。路由把它们认作本应用自己的界面。
    public var surfaces: Set<EntryID> { Set(components.flatMap(\.surfaces)) }
}
