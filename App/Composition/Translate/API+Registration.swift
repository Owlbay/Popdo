import SwiftUI
import TranslateAPI

extension Registration {
    static let translateAPI = Registration(plugin: "translate", components: [TranslateAPIComponent.self], settings: [
        SettingsSection(component: "translate.api", slot: .trailing) { AnyView(AddServiceAccessory($0)) },
    ])
}
