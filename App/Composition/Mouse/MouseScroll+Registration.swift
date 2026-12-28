import Contracts
import MouseScroll
import SwiftUI

extension Registration {
    static let mouseScroll = Registration(
        plugin: "mouse", components: [MouseScrollComponent.self],
        services: { app in
            // 与「去允许」去的是同一页，已经授权时也照样打开。
            let door = SystemSettingsDoor { [weak app] in app?.permissions.openSettings(.accessibility) }
            app.capabilities.register(.systemSettings) { _ in door }
            // 只认长截图：它等画面停稳才拼。录制与别的截图不受平滑影响，不算。
            let probe = LongCaptureProbe { [weak app] in app?.center.sessions.contains { $0.component == "capture.scroll" } == true }
            app.capabilities.register(.longCapture) { _ in probe }
        },
        settings: [SettingsSection(component: MouseScrollComponent.manifest.id, slot: .page(order: 0), actions: ["mouse.scroll.toggle"]) { AnyView(MouseScrollSettingsView(context: $0)) }],
        beforeEnable: [MouseScrollComponent.manifest.id: MouseScrollConsent.ask])
}
