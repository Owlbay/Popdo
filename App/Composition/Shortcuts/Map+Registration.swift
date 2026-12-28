import ShortcutsMap
import SwiftUI

extension Registration {
    static let shortcutsMap = Registration(plugin: "shortcuts", components: [MapComponent.self], settings: [
        SettingsSection(component: "shortcuts.map", slot: .afterActions) { AnyView(MapHoldSection($0)) },
        SettingsSection(component: "shortcuts.map", slot: .page(order: 0)) { AnyView(MapPermissionSection($0)) },
    ])
}
