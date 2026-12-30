import Contracts
import SearchFiles
import SearchIndex
import SwiftUI

extension Registration {
    static let searchIndex = Registration(plugin: "search", services: { app in
        // 索引是文件组件的一部分：存在它的缓存目录里，后台活记在它名下，所以照它的清单领服务。
        app.capabilities.register(.fileIndex) { [unowned capabilities = app.capabilities] owner in DirectoryIndex(context: capabilities.context(for: owner, manifest: FilesComponent.manifest)) }
    }, settings: [SettingsSection(component: "search.files", slot: .page(order: 10)) { AnyView(FoldersSection(context: $0)) }], launch: { app in
        // 恢复模式里什么都不动，留给用户查看。
        let id = FilesComponent.manifest.id
        guard !app.runtime.recovering, let workload = app.capabilities.service(.workload, for: app.ledger.host) else { return }
        IdleIndex(workload: workload, preferences: app.vault.preferences(id, version: FilesComponent.manifest.settingsVersion),
                  folder: { [data = app.data] in data.existingDirectory(for: id, kind: .cache) }, isOff: { [weak runtime = app.runtime] in runtime?.state(of: id) == .off }).follow(app.center.changes)
    })
}

extension Composition {
    func listenForFolderCommands(in folder: URL) -> Subscription? {
        guard !runtime.recovering else { return nil }
        return FolderControl.listen(key: folder.appending(path: "Agent/folders")) { [weak self] in
            self?.settingsContext(FilesComponent.manifest.id)
        }
    }
}
