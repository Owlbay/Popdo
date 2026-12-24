import CapabilityAccess
import CommandRouting
import Contracts
import PluginRuntime

/// App/Composition 的缩影：真实的登记、路由与运行时，加上宿主服务替身。组件卡用它做端到端测试。
/// 选区、快捷键、宿主能力不是人人都要，由 `Bench+Selection`、`Bench+Hotkeys`、`Bench+HostServices` 按需接上。
@MainActor public final class Bench {
    public let ledger = Ledger(), capabilities = CapabilityRegistry(), curtain = Curtain()
    public let clipboard = FakeClipboard(), files = FakeImageFiles()
    public let permissions = FakePermissions(), events = FakeSystemEvents()
    public let runtime: PluginRuntime, router: CommandRouter
    public private(set) var failures: [ActionError] = []
    /// 宿主能力的替身，由 `Bench+HostServices` 按需接上。
    public private(set) lazy var fakes = HostFakes(permissions: permissions, catalog: router.catalog)

    public init(_ plugins: [PluginManifest], types: [any Component.Type], switches: SwitchBook = SwitchBook(),
                recovering: Bool = false, grace: Duration = .milliseconds(200)) {
        let catalog = Catalog(host: FakeHostComponent.manifest, plugins: plugins)
        runtime = PluginRuntime(catalog: catalog, types: types + [FakeHostComponent.self], capabilities: capabilities,
                                ledger: ledger, switches: switches, recovering: recovering, grace: grace)
        router = CommandRouter(catalog: catalog, capabilities: capabilities, host: runtime, permissions: permissions,
                               isTargetCurrent: { _ in true })
        capabilities.register(.clipboard) { [clipboard] in clipboard.owner = $0; return clipboard }
        capabilities.register(.imageFiles) { [files] in files.owner = $0; return files }
        capabilities.register(.curtain) { [curtain] _ in curtain }
        capabilities.register(.systemEvents) { [events] _ in events }
        capabilities.register(.handoff) { [unowned router] in router.handoff(for: $0) }
        capabilities.register(.unsaved) { [unowned runtime] owner in
            UnsavedGate { () async throws(ActionError) in try await runtime.settleUnsaved(of: owner.component) }
        }
        runtime.drain = { [weak router] in await router?.drain($0) }
        answer(.discard)
        router.onFailure = { [weak self] in self?.failures.append($1) }
    }
    /// 一个插件、若干组件的常用写法。
    public convenience init(plugin id: PluginID = "test", _ types: any Component.Type..., switches: SwitchBook = SwitchBook()) {
        self.init([PluginManifest(id: id, title: "\(id)", components: types.map { $0.manifest })], types: types, switches: switches)
    }
    /// 对全部未保存项给同一个答案；nil 即取消。
    public func answer(_ decision: UnsavedDecision?) {
        runtime.askUnsaved = { items in
            decision.map { decision in Dictionary(uniqueKeysWithValues: items.map { ($0.item.id, decision) }) }
        }
    }
    /// 等到终态。
    @discardableResult
    public func run(_ action: ActionID, from entry: EntryID = .menu, input: Content = .empty,
                    version: ContentVersion? = nil, target: ScreenTarget? = nil) async throws(ActionError) -> Content {
        try await router.start(Invocation(action: action, source: entry, input: input, version: version, target: target)).value.get()
    }
    public func instance<C: Component>(_ type: C.Type) -> C? { runtime.liveInstance(of: type.manifest.id) as? C }
}
