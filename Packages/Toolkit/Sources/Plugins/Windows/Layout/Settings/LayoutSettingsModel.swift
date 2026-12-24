import Contracts
import Observation

/// 设置页的状态。只读写设置，不为了画自己去创建组件实例。
@MainActor @Observable final class LayoutSettingsModel {
    private(set) var settings: LayoutSettings
    private(set) var isKeysOn: Bool
    /// 也在管理窗口的应用，与系统自带的平铺。进「拖动吸附」页时各看一眼，不轮询。
    private(set) var rival: String?
    private(set) var tilesByDragging = false
    let context: SettingsContext, environment: LayoutEnvironment
    @ObservationIgnored private var subscriptions: [Subscription] = []

    init(context: SettingsContext, environment: LayoutEnvironment) {
        self.context = context; self.environment = environment
        settings = .load(from: context.preferences); isKeysOn = !context.shortcuts.isOwnPaused
        // 提示上的「排除」、快捷键页也会改这两样。
        subscriptions = [context.changes.observe { [weak self] in self?.reload() }, context.shortcuts.changes.observe { [weak self] in self?.reload() }]
    }
    private func reload() {
        let latest = LayoutSettings.load(from: context.preferences), isOn = !context.shortcuts.isOwnPaused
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
    func setKeysOn(_ isOn: Bool) {
        context.shortcuts.isOwnPaused = !isOn
        reload()
    }

    enum Spacing: String, CaseIterable { case margin = "屏幕边距", gap = "窗口间距" }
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
