import PhrasesList
import SwiftUI

extension Registration {
    static let phrasesList = Registration(plugin: "phrases", components: [PhrasesComponent.self], settings: [
        SettingsSection(component: PhrasesComponent.manifest.id, slot: .page(order: 0)) { AnyView(PhrasesSection(context: $0)) },
    ])
}
