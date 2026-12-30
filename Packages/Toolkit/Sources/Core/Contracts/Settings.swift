import Foundation

/// 设置区、开启前确认、关着时的维护拿到的全部外界。不是组件实例，也不会创建实例（MOD-01、MOD-03）。
/// 由宿主按**这个组件的编号**造好各项再交进来；组件关着时照样可用。
@MainActor public final class SettingsContext {
    public let component: ComponentID
    /// 本组件的偏好，可读写。
    public let preferences: any Preferences
    /// 开关、活实例、会话变化，或 `deliver` 送来了新参数。绑定看 `shortcuts.changes`，授权看 `permissions.changes`。
    public let changes = ChangeSignal()
    public let prompts: any Prompts, reveal: any Revealing
    /// 按本组件的清单放行权限、按本组件暂停全局键，不是宿主自己的那一份。
    public let permissions: any PermissionGate, shortcuts: any Shortcuts

    private let center: any CommandCenter, host: any ComponentHost
    private let existingFolder: (DataClass) -> URL?
    private let services: ComponentContext
    private let onClose: @MainActor () -> Void
    private var argument: String?
    private var subscription: Subscription?

    /// - Parameters:
    ///   - folder: 这一类的数据目录；不存在返回 nil，不创建。
    ///   - services: 用宿主租约（`Ledger.hostLease()`）和本组件的清单造的上下文，`service(_:)` 从它领。
    ///   - onClose: `close()` 时调用一次，宿主在里面结束租约。
    public init(component: ComponentID, preferences: any Preferences, prompts: any Prompts, reveal: any Revealing,
                permissions: any PermissionGate, shortcuts: any Shortcuts,
                center: any CommandCenter, host: any ComponentHost,
                folder: @escaping (DataClass) -> URL?, services: ComponentContext,
                onClose: @escaping @MainActor () -> Void = {}) {
        self.component = component; self.preferences = preferences; self.prompts = prompts; self.reveal = reveal
        self.permissions = permissions; self.shortcuts = shortcuts
        self.center = center; self.host = host
        existingFolder = folder; self.services = services; self.onClose = onClose
        subscription = center.changes.observe { [weak self] in self?.changes.send() }
    }

    /// 换掉其中几样、其余照旧的一份，关它就是关原来那份。首次打开窗先问、点「开始」才落实时垫一层用。
    public func replacing(preferences: any Preferences, prompts: any Prompts, permissions: any PermissionGate, shortcuts: any Shortcuts) -> SettingsContext {
        SettingsContext(component: component, preferences: preferences, prompts: prompts, reveal: reveal, permissions: permissions, shortcuts: shortcuts,
                        center: center, host: host, folder: existingFolder, services: services, onClose: close)
    }

    /// 现在能不能用：开关开着，且不在停止、释放失败或恢复模式里。
    public var isEnabled: Bool { host.admission(of: component) == nil }
    /// 排序时也保留暂时关闭的组件。只读清单，实际可用性仍由路由判断。
    public func actions(at entry: EntryID) -> [ActionDescriptor] {
        center.catalog.actions.filter { $0.entries.contains(entry) }
    }
    /// 只取已有的，不创建。
    public func liveInstance() -> (any Component)? { host.liveInstance(of: component) }
    /// 不存在返回 nil，不创建。
    public func folder(_ kind: DataClass) -> URL? { existingFolder(kind) }

    /// `RevealTarget.feature(…, argument:)` 带来的参数，取一次即清。
    public func takeArgument() -> String? { defer { argument = nil }; return argument }
    /// 宿主送来新参数（设置窗已开着时也可以再送）；随即发 `changes`。
    public func deliver(_ argument: String?) { self.argument = argument; changes.send() }

    /// 领用本组件清单里声明过的共享能力（麦克风设备、服务目录、实时采集的设置）。记在宿主租约名下，`close()` 后再用抛 `.disabled`。
    /// 按组件区分的五把（偏好、数据目录、权限、快捷键、交接）不从这里领，一律抛 `.missing`：用上面的属性与 `perform`。
    public func service<S>(_ key: Capability<S>) throws(ActionError) -> S {
        if Self.perComponent.contains(key.id) { throw .missing(key.id) }
        return try services.service(key)
    }
    private static let perComponent: Set<CapabilityID> = [
        Capability.preferences.id, Capability.dataFolder.id, Capability.permissions.id, Capability.shortcuts.id, Capability.handoff.id,
    ]

    /// 以 `.settings` 入口发起**本组件**的动作并等到终态；别的组件的动作抛 `.notAccepted`。失败原样抛回，宿主不另弹提示。
    @discardableResult public func perform(_ action: ActionID, input: Content = .empty) async throws(ActionError) -> Content {
        guard center.catalog.owner(of: action) == component else { throw .notAccepted }
        return try await center.start(Invocation(action: action, source: .settings, input: input)).value.get()
    }

    /// 页面不可见、设置窗关闭、确认或维护结束时由宿主调用：退订并结束租约。可重复调用。
    public func close() {
        guard subscription != nil else { return }
        subscription = nil
        onClose()
    }
}
