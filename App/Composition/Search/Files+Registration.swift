import Contracts
import SearchFiles
import SwiftUI

extension Registration {
    /// 「目录」一组排在 10，由独立索引登记。
    static let searchFiles = Registration(plugin: "search", components: [FilesComponent.self], services: { app in
        app.capabilities.register(.spotlight) { _ in SystemSpotlight() }
        app.capabilities.register(.fileDisk) { _ in SystemFileDisk() }
    }, settings: [SettingsSection(component: "search.files", slot: .below) { AnyView(FilesSection(context: $0)) },
                  SettingsSection(component: "search.files", slot: .page(order: 20)) { AnyView(ExcludeSection(context: $0)) }])
}
