import SwiftUI
import TranslateModel

extension Registration {
    static let translateModel = Registration(plugin: "translate", components: [TranslateModelComponent.self], services: { $0.providers.add(.chatTranslation) }, settings: [
        SettingsSection(component: "translate.model", slot: .trailing) { AnyView(AddServiceAccessory($0)) },
    ])
}
