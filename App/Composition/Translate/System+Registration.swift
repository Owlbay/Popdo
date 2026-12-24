import SwiftUI
import TranslateSystem

extension Registration {
    static let translateSystem = Registration(plugin: "translate", components: [TranslateSystemComponent.self], settings: [
        SettingsSection(component: "translate.system", slot: .below) { _ in AnyView(LanguagePacksRow()) },
    ])
}
