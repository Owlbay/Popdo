import Contracts

/// 宿主把真实服务或替身登记在这里；组件只能从自己的 ComponentContext 取到声明过的那几个（CTL-06）。
@MainActor public final class CapabilityRegistry {
    private struct Provider {
        let status: () -> ActionError?
        let make: (Owner) -> Any
    }
    private var providers: [CapabilityID: Provider] = [:]
    public init() {}

    /// 同一把钥匙重复登记时后者覆盖前者，测试据此替换单项服务。
    /// - status: 当前能否使用（占用、待配置）；须立即返回，不得探测网络或弹授权。
    /// - make: 为某组件的这次启用创建门面，用量因此能归到具体组件；首次领取时才调用。
    public func register<S>(_ key: Capability<S>, status: @escaping () -> ActionError? = { nil },
                            make: @escaping (Owner) -> S) {
        providers[key.id] = Provider(status: status, make: make)
    }
    public func contains(_ id: CapabilityID) -> Bool { providers[id] != nil }
    /// nil 表示可用；没有登记返回 `.missing`。
    public func status(_ id: CapabilityID) -> ActionError? {
        guard let provider = providers[id] else { return .missing(id) }
        return provider.status()
    }
    /// 只供装配处在一把钥匙的 `make` 里领另一把：不查清单，记在同一个 Owner 名下。没登记返回 nil。
    public func service<S>(_ key: Capability<S>, for owner: Owner) -> S? { providers[key.id]?.make(owner) as? S }
    public func context(for owner: Owner, manifest: ComponentManifest) -> ComponentContext {
        let allowed = manifest.declaredCapabilities
        var made: [CapabilityID: Any] = [:]
        return ComponentContext(owner: owner) { [weak self] id in
            guard allowed.contains(id) else { return nil }
            if let service = made[id] { return service }
            made[id] = self?.providers[id]?.make(owner)
            return made[id]
        }
    }
}
