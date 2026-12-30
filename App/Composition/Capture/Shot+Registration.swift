import CaptureShot
import SwiftUI

extension Registration {
    static let shot = Registration(plugin: "capture", components: [ShotComponent.self], settings: [
        SettingsSection(component: ShotComponent.manifest.id, slot: .below) { AnyView(ShotToolbarSettings(context: $0)) }
    ])
}
