import ClipboardHistory
import SwiftUI

extension Registration {
    static let clipboardHistory = Registration(plugin: "clipboard", components: [HistoryComponent.self], services: { app in
        let environment = HistoryEnvironment.system(app.pasteboard)
        app.capabilities.register(.historyEnvironment) { _ in environment }
    }, settings: [
        SettingsSection(component: "clipboard.history", slot: .below) { AnyView(HistoryStatusRow($0)) },
        SettingsSection(component: "clipboard.history", slot: .page(order: 0)) { AnyView(HistorySettingsSection($0)) },
    ], beforeEnable: ["clipboard.history": HistoryConsent.confirm], maintenance: ["clipboard.history": {
        await HistoryDesk.maintain(preferences: $0.preferences, folder: $0.folder(.content), now: .now)
    }])
}
