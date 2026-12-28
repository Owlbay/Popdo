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
        },
        settings: [SettingsSection(component: MouseScrollComponent.manifest.id, slot: .page(order: 0), actions: ["mouse.scroll.toggle"]) { AnyView(MouseScrollSettingsView(context: $0)) }],
        beforeEnable: [MouseScrollComponent.manifest.id: MouseScrollConsent.ask])
}
