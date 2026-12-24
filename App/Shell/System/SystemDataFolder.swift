import Contracts
import Foundation
import PluginRuntime

/// 能力 `.dataFolder`：组件自己的数据目录。
@MainActor final class SystemDataFolder: DataFolder {
    private let vault: DataVault, component: ComponentID, owner: Owner
    /// - Parameter component: 给谁的目录。设置区的 Owner 是宿主租约，看不出是哪个组件，所以单独传。
    init(vault: DataVault, component: ComponentID, owner: Owner) { self.vault = vault; self.component = component; self.owner = owner }

    func url(_ kind: DataClass) throws(ActionError) -> URL {
        try owner.checkActive()
        return try vault.directory(for: component, kind: kind)
    }
}
