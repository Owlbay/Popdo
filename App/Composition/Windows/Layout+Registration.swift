import SwiftUI
import WindowsLayout

extension Registration {
    static let windowsLayout = Registration(
        plugin: "windows", components: [LayoutComponent.self],
        settings: [SettingsSection(component: LayoutComponent.manifest.id, slot: .page(order: 0)) { AnyView(LayoutSettingsView(context: $0)) }],
        beforeEnable: [LayoutComponent.manifest.id: LayoutConsent.ask])
}
