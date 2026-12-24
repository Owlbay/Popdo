import Contracts
import SearchFiles
import SearchIndex
import SwiftUI

extension Registration {
    static let searchIndex = Registration(plugin: "search", services: { app in
        // 索引是文件组件的一部分：存在它的缓存目录里，后台活记在它名下，所以照它的清单领服务。
        app.capabilities.register(.fileIndex) { [unowned capabilities = app.capabilities] owner in DirectoryIndex(context: capabilities.context(for: owner, manifest: FilesComponent.manifest)) }
    }, settings: [SettingsSection(component: "search.files", slot: .page(order: 10)) { AnyView(FoldersSection(context: $0)) }])
}
