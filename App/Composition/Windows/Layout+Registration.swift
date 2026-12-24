import Contracts
import SwiftUI
import WindowsLayout

extension Registration {
    static let windowsLayout = Registration(
        plugin: "windows", components: [LayoutComponent.self],
        services: { app in
            // 截图与录制的调用从头到尾都在进行中，所以看有没有这样的调用就够；实时采集的占用再兜一层。
            let probe = CaptureProbe { [weak app] in
                guard let app else { return false }
                return app.liveOccupancy() != nil || app.center.sessions.contains { !$0.action.effects.isDisjoint(with: [.capturesScreen, .startsLiveCapture]) }
            }
            app.capabilities.register(.captureProbe) { _ in probe }
        },
        settings: [SettingsSection(component: LayoutComponent.manifest.id, slot: .page(order: 0)) { AnyView(LayoutSettingsView(context: $0)) }],
        beforeEnable: [LayoutComponent.manifest.id: LayoutConsent.ask])
}
