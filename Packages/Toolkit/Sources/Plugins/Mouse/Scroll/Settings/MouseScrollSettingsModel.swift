import Contracts
import Foundation
import Observation
import Words

/// 设置区的状态。只读写设置，不为了画自己去创建组件实例。
@MainActor @Observable final class MouseScrollSettingsModel {
    /// 最上面那一行，同时只有一行。
    enum Notice: Equatable { case permission, trouble(MouseScrollComponent.Trouble), paused, idle }
    private(set) var settings: MouseScrollSettings
    private(set) var notice: Notice?
    let apps: MouseScrollApps
    private let context: SettingsContext
    /// 正在拖的那一项，还没存。
    @ObservationIgnored private var dragging: (dial: ScrollDial, value: Double)?
    @ObservationIgnored private var subscriptions: [Subscription] = []

    init(context: SettingsContext, apps: MouseScrollApps = .system) {
        self.context = context; self.apps = apps
        let settings = MouseScrollSettings.load(from: context.preferences)
        self.settings = settings; notice = Self.notice(settings, context)
        subscriptions = [context.changes.observe { [weak self] in self?.reload() }, context.permissions.changes.observe { [weak self] in self?.reload() }]
    }
    /// 从上到下先中先显示。功能关着时都不说。
    private static func notice(_ settings: MouseScrollSettings, _ context: SettingsContext) -> Notice? {
        guard context.isEnabled else { return nil }
        let gate = context.permissions
        // 问过没给的，宿主已经在页头下面写着同一句、同一个按钮，不再画第二行。
        if !gate.isGranted(.accessibility) { return gate.wasAsked(.accessibility) ? nil : .permission }
        if let trouble = (context.liveInstance() as? MouseScrollComponent)?.trouble { return .trouble(trouble) }
        return settings.isPaused ? .paused : settings.hasWork ? nil : .idle
    }
    private func reload() {
        var latest = MouseScrollSettings.load(from: context.preferences)
        let notice = Self.notice(latest, context)
        if let dragging { latest[keyPath: dragging.dial.path] = dragging.value }   // 别处的改动不能把手里的滑块拽回去
        if latest != settings { settings = latest }
        if notice != self.notice { self.notice = notice }
    }

    /// 改了马上生效。不在这里请求授权。
    func update(_ change: (inout MouseScrollSettings) -> Void) {
        MouseScrollSettings.update(in: context.preferences, change)
        reload()
        // 组件关着时没有谁要对齐，下次开启自己会读。
        if context.isEnabled { perform(MouseScrollComponent.sync) }
    }
    /// 拖着时边拖边生效，不存。
    func drag(_ dial: ScrollDial, to raw: Double) {
        let value = dial.dragged(to: raw)
        guard value != settings[keyPath: dial.path] else { return }
        dragging = (dial, value)
        settings[keyPath: dial.path] = value
        (context.liveInstance() as? MouseScrollComponent)?.preview { $0[keyPath: dial.path] = value }
    }
    /// 松手：存这一次。
    func settle() {
        guard let (dial, value) = dragging else { return }
        dragging = nil
        update { $0[keyPath: dial.path] = value }
    }
    func step(_ dial: ScrollDial, by steps: Int) { update { $0[keyPath: dial.path] = dial.stepped($0[keyPath: dial.path], by: steps) } }
    func exclude(_ url: URL) {
        guard let app = apps.identity(url) else { return }
        update { $0.exclude(app, own: apps.own) }
    }
    func include(_ app: ExcludedApp) { update { $0.excluded.removeAll { $0.key == app.key } } }
    func allow() { Task { [context] in _ = try? await context.permissions.request(.accessibility) } }
    func perform(_ action: ActionID) {
        Task { [context] in
            // 设置区发起的，失败要自己说。
            do throws(ActionError) { try await context.perform(action) } catch {
                guard case .failed(let code, let text) = error, code != .told else { return }
                _ = await context.prompts.ask(Question(title: text, icon: .init("exclamationmark.triangle", tone: .failure), buttons: [.init(id: "close", title: tr("关闭"), role: .cancel)]))
            }
        }
    }
}
