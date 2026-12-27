import Contracts
import Observation
import Words

/// 设置页的状态。只读写设置，不为了画自己去创建组件实例。
@MainActor @Observable final class LayoutSettingsModel {
    private(set) var settings: LayoutSettings
    private(set) var isKeysOn: Bool
    /// 也在管理窗口的应用，与系统自带的平铺。进「拖动吸附」页时各看一眼，不轮询。
    private(set) var rival: String?
    private(set) var tilesByDragging = false
    let context: SettingsContext, environment: LayoutEnvironment
    private let conflicts: KeyConflicts?
    @ObservationIgnored private var subscriptions: [Subscription] = []

    init(context: SettingsContext, environment: LayoutEnvironment) {
        self.context = context; self.environment = environment
        conflicts = try? context.service(.keyConflicts)
        let settings = LayoutSettings.load(from: context.preferences)
        self.settings = settings; isKeysOn = Self.isKeysOn(settings, context)
        // 提示上的「排除」、快捷键页也会改这两样。
        subscriptions = [context.changes.observe { [weak self] in self?.reload() }, context.shortcuts.changes.observe { [weak self] in self?.reload() }]
    }
    /// 宿主那边默认不暂停。从没定过、功能也没开时照默认显示关，开启前确认会真的写成关。
    /// 「重置设置」会清掉定没定过，不清暂停，所以开着时只看有没有暂停。
    private static func isKeysOn(_ settings: LayoutSettings, _ context: SettingsContext) -> Bool {
        !context.shortcuts.isOwnPaused && (settings.didSetUpKeys || context.isEnabled)
    }
    private func reload() {
        let latest = LayoutSettings.load(from: context.preferences), isOn = Self.isKeysOn(latest, context)
        if latest != settings { settings = latest }
        if isOn != isKeysOn { isKeysOn = isOn }
    }

    func update(_ change: (inout LayoutSettings) -> Void) {
        let old = settings
        settings = LayoutSettings.update(in: context.preferences, change)
        // 组件关着时没有谁要对齐，下次开启自己会读。
        guard settings != old, context.isEnabled else { return }
        Task { [context] in try? await context.perform(LayoutComponent.sync) }
    }
    /// 打开吸附时顺带要权限（WIN-02）。组件关着时不问，等开启时再问。
    func setSnap(_ mode: SnapMode) {
        update { $0.set(mode) }
        let gate = context.permissions
        guard mode != .off, context.isEnabled, gate.neverAskedToMove else { return }
        Task { _ = try? await gate.request(.accessibility) }
    }
    func lookAround() {
        rival = KnownTools.running(in: environment.apps); tilesByDragging = environment.apps.tilesByDragging
    }
    /// 用户自己拨过就算定了，之后开启功能不再替他改。
    func setKeysOn(_ isOn: Bool) {
        context.shortcuts.isOwnPaused = !isOn
        update { $0.didSetUpKeys = true }
        reload()
    }
    func conflict(of action: LayoutAction) -> KeyConflict? { conflicts?.find(action.id) }
    /// 格子里的键帽上写着的键，算格子要多宽用。
    func combo(of action: LayoutAction) -> KeyCombo? { conflicts?.combo(action.id) }
    /// 绑着的组合、现在按下有没有用、功能开没开。录入期间三样都不变；改绑、重试成功、关掉功能都会变。
    struct KeyState: Equatable { let combo, usable: KeyCombo?, isEnabled: Bool }
    func keyState(of action: LayoutAction) -> KeyState { KeyState(combo: combo(of: action), usable: context.shortcuts.combo(for: action.id), isEnabled: context.isEnabled) }

    enum Spacing: CaseIterable {
        case margin, gap
        var title: String { switch self { case .margin: tr("屏幕边距"); case .gap: tr("窗口间距") } }
        var decrease: String { switch self { case .margin: tr("减小屏幕边距"); case .gap: tr("减小窗口间距") } }
        var increase: String { switch self { case .margin: tr("增大屏幕边距"); case .gap: tr("增大窗口间距") } }
    }
    func value(of spacing: Spacing) -> Int { spacing == .margin ? settings.screenMargin : settings.windowGap }
    /// 在每一块屏上都放得下的最大值。
    func limit(of spacing: Spacing) -> Int {
        let most = Geometry.limit(for: environment.displays.layout().displays.map(\.visible), margin: settings.screenMargin, gap: settings.windowGap)
        return spacing == .margin ? most.margin : most.gap
    }
    /// 放不下就不存，保留原值，返回上限。换了小屏后存着的值可能已经超限，往小里调总是可以的。
    func set(_ spacing: Spacing, to value: Int) -> Int? {
        let most = limit(of: spacing)
        guard value <= most || value < self.value(of: spacing) else { return most }
        update { if spacing == .margin { $0.screenMargin = max(0, value) } else { $0.windowGap = max(0, value) } }
        return nil
    }
}

/// 绑着却没有生效的键：是哪个组合，为什么。
public struct KeyConflict: Sendable {
    let combo: KeyCombo, reason: String
    public init(combo: KeyCombo, reason: String) { self.combo = combo; self.reason = reason }
}
/// 某个动作的键帽上写着什么、有没有生效，由登记处从快捷键页那份状态接上。宿主的键帽把原因写在键的左边，格子里放不下，要知道了自己摆。
public struct KeyConflicts: Sendable {
    let find: @MainActor @Sendable (ActionID) -> KeyConflict?
    /// 绑着的组合，生效与否都给。不能问 `Shortcuts.combo(for:)`：功能关着、只有一块屏时它是 nil，淡下去的键帽却照样画着。
    let combo: @MainActor @Sendable (ActionID) -> KeyCombo?
    public init(find: @escaping @MainActor @Sendable (ActionID) -> KeyConflict?, combo: @escaping @MainActor @Sendable (ActionID) -> KeyCombo?) { self.find = find; self.combo = combo }
}
extension Capability where Service == KeyConflicts { public static var keyConflicts: Self { Self("windows.keyConflicts") } }
