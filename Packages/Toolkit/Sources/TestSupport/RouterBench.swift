import CapabilityAccess
import CommandRouting
import Contracts

/// 插件运行时的最小替身：直接开关组件，没有询问、宽限与释放失败。
@MainActor public final class FakeHost: ComponentHost {
    public let changes = ChangeSignal()
    private let catalog: Catalog, types: [ComponentID: any Component.Type], capabilities: CapabilityRegistry, ledger: Ledger
    private var live: [ComponentID: (instance: any Component, owner: Owner)] = [:], epochs: [ComponentID: Int] = [:]
    private var off: Set<ComponentID> = []
    init(catalog: Catalog, types: [any Component.Type], capabilities: CapabilityRegistry, ledger: Ledger) {
        self.catalog = catalog; self.capabilities = capabilities; self.ledger = ledger
        self.types = Dictionary(uniqueKeysWithValues: types.map { ($0.manifest.id, $0) })
    }
    /// 立即作废本次启用并丢掉实例，不等在途调用。
    public func disable(_ id: ComponentID) { off.insert(id); live.removeValue(forKey: id)?.owner.revoke(); changes.send() }
    public func enable(_ id: ComponentID) { off.remove(id); changes.send() }

    public func admission(of id: ComponentID) -> ActionError? { off.contains(id) || types[id] == nil ? .disabled(id) : nil }
    public func type(of id: ComponentID) -> (any Component.Type)? { types[id] }
    public func liveInstance(of id: ComponentID) -> (any Component)? { live[id]?.instance }
    public func activate(_ id: ComponentID) throws(ActionError) -> (any Component, Owner) {
        if let reason = admission(of: id) { throw reason }
        if let known = live[id] { return known }
        epochs[id, default: 0] += 1
        let owner = Owner(component: id, epoch: epochs[id]!, ledger: ledger)
        let instance = try types[id]!.init(context: capabilities.context(for: owner, manifest: catalog.component(id)!))
        live[id] = (instance, owner)
        return (instance, owner)
    }
}

/// 只有路由、能力表和假运行时，T02 的测试从它开始。
@MainActor public final class RouterBench {
    public let ledger = Ledger(), capabilities = CapabilityRegistry(), permissions = FakePermissions()
    public let host: FakeHost, router: CommandRouter
    public private(set) var failures: [ActionError] = []
    /// 从 `.settings`、`.resume` 进来的失败。
    public private(set) var unattended: [ActionError] = []
    /// 目标是否仍有效；测试改它模拟窗口关闭、断屏。
    public var targetIsCurrent = true

    public init(_ types: any Component.Type...) {
        let all = types + [FakeHostComponent.self]
        let catalog = Catalog(host: FakeHostComponent.manifest,
                              plugins: [PluginManifest(id: "test", title: "test", components: types.map { $0.manifest })])
        host = FakeHost(catalog: catalog, types: all, capabilities: capabilities, ledger: ledger)
        weak var bench: RouterBench?
        router = CommandRouter(catalog: catalog, capabilities: capabilities, host: host, permissions: permissions,
                               isTargetCurrent: { _ in bench?.targetIsCurrent ?? true })
        capabilities.register(.handoff) { [unowned router] in router.handoff(for: $0) }
        bench = self
        router.onFailure = { [weak self] in self?.failures.append($1) }
        router.onUnattendedFailure = { [weak self] in self?.unattended.append($1) }
    }
    @discardableResult
    public func run(_ action: ActionID, from entry: EntryID = .menu, input: Content = .empty) async throws(ActionError) -> Content {
        try await router.start(Invocation(action: action, source: entry, input: input)).value.get()
    }
    public func instance<C: Component>(_ type: C.Type) -> C? { host.liveInstance(of: type.manifest.id) as? C }
}
