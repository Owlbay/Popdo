import SpeechDictation
import SwiftUI

extension Registration {
    static let speechDictation = Registration(plugin: "speech", components: [DictationComponent.self], settings: [
        SettingsSection(component: "speech.dictation", slot: .afterActions) { _ in AnyView(DictationTriggerRow()) },
        SettingsSection(component: "speech.dictation", slot: .page(order: 0)) { AnyView(DictationSettingsView(context: $0)) },
    ])
}
