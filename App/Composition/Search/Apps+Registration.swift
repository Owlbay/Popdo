import Contracts
import SearchApps
import SwiftUI

extension Registration {
    static let searchApps = Registration(plugin: "search", components: [AppsComponent.self], services: { app in
        app.capabilities.register(.appFolders) { _ in SystemAppFolders() }
        app.capabilities.register(.appWorkspace) { _ in SystemWorkspace() }
    }, settings: [SettingsSection(component: "search.apps", slot: .below) { AnyView(AppsSection(context: $0)) }])
}
