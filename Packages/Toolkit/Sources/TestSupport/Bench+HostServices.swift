import Contracts
import PluginRuntime

/// 宿主能力的全部替身。组件与它的设置区用的是同一份，一边改了另一边看得到。
@MainActor public final class HostFakes {
    public let prompts = FakePrompts(), notices = FakeNotices(), reveal = FakeReveal(), files = FakeFiles(), fileWork = FakeFileWork()
    public let shortcuts: FakeShortcuts, permissions: FakePermissionGate, folders = FakeDataFolder()
    /// 组件偏好，存在临时文件里。
    public let vault: PreferenceVault
    private let scratch = ScratchDefaults()
    init(permissions: FakePermissions, catalog: Catalog) {
        shortcuts = FakeShortcuts { catalog.owner(of: $0) }
        self.permissions = FakePermissionGate(permissions) { catalog.component($0)?.permissions ?? [:] }
        vault = PreferenceVault(defaults: scratch.defaults)
    }
}

extension Bench {
    /// 登记七项宿主能力、数据目录与偏好的替身，答案与记录在 `bench.fakes` 里。
    /// - Parameter missing: 不登记的几项，用来测「宿主没有提供」。
    @discardableResult public func addHostServices(without missing: Set<CapabilityID> = []) -> HostFakes {
        func add<S>(_ key: Capability<S>, _ make: @escaping (Owner) -> S) {
            if !missing.contains(key.id) { capabilities.register(key, make: make) }
        }
        let fakes = fakes, catalog = router.catalog
        add(.prompts) { fakes.prompts.service(for: $0) }
        add(.notices) { fakes.notices.service(for: $0) }
        add(.reveal) { fakes.reveal.service(for: $0) }
        add(.files) { fakes.files.service(for: $0) }
        add(.fileWork) { fakes.fileWork.service(for: $0) }
        add(.shortcuts) { fakes.shortcuts.service(for: $0) }
        add(.permissions) { fakes.permissions.service(for: $0) }
        add(.dataFolder) { fakes.folders.service(for: $0) }
        add(.preferences) { fakes.vault.preferences($0.component, version: catalog.component($0.component)?.settingsVersion ?? 1) }
        return fakes
    }

    /// 与正式宿主同样的造法：一段宿主租约加这个组件的清单，`close()` 时结束租约。不必先 `addHostServices()`；
    /// 经 `service(_:)` 领的共享能力要测试自己登记。
    /// - Parameter preferences: 测试自己登记了 `.preferences` 时传同一份；默认用 `fakes.vault` 里的。
    public func settingsContext(for id: ComponentID, preferences: (any Preferences)? = nil) -> SettingsContext {
        guard let manifest = router.catalog.component(id) else { preconditionFailure("目录里没有 \(id)") }
        let (owner, end) = ledger.hostLease(), fakes = fakes
        return SettingsContext(component: id,
                               preferences: preferences ?? fakes.vault.preferences(id, version: manifest.settingsVersion),
                               prompts: fakes.prompts.service(for: owner), reveal: fakes.reveal.service(for: owner),
                               permissions: fakes.permissions.service(for: owner, component: id),
                               shortcuts: fakes.shortcuts.service(for: owner, component: id),
                               center: router, host: runtime, folder: { fakes.folders.existing($0, of: id) },
                               services: capabilities.context(for: owner, manifest: manifest), onClose: end)
    }
}
