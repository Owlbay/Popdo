import Contracts
import SwiftUI
import WindowsLayout

extension Registration {
    static let windowsLayout = Registration(
        plugin: "windows", components: [LayoutComponent.self],
        services: { app in
            app.capabilities.register(.layoutEnvironment) { _ in .system }
            // 截图与录制的调用从头到尾都在进行中，所以看有没有这样的调用就够；实时采集的占用再兜一层。
            let probe = CaptureProbe { [weak app] in
                guard let app else { return false }
                return app.liveOccupancy() != nil || app.center.sessions.contains { !$0.action.effects.isDisjoint(with: [.capturesScreen, .startsLiveCapture]) }
            }
            app.capabilities.register(.captureProbe) { _ in probe }
            // 与键帽同一份状态、同样的条件：正在录入或没录成时，格子里是录入框，不算。
            let conflicts = KeyConflicts(find: { [weak app] id in
                guard let model = app?.shortcuts, let row = model.row(id), case .conflicted(let reason) = row.status, let combo = row.binding?.combo,
                      model.recording != id, model.recorder.failure?.id != id else { return nil }
                return KeyConflict(combo: combo, reason: reason)
            }, combo: { [weak app] in app?.hotkeys.bindings[$0]?.combo })
            app.capabilities.register(.keyConflicts) { _ in conflicts }
        },
        settings: [SettingsSection(component: LayoutComponent.manifest.id, slot: .page(order: 0),
                                   actions: LayoutComponent.manifest.actions.filter { $0.entries.contains(.hotkey) }.map(\.id)) { AnyView(LayoutSettingsView(context: $0)) }],
        beforeEnable: [LayoutComponent.manifest.id: LayoutConsent.ask])
}
