import AppWords
import Contracts
import Observation

/// 「权限与数据」页的状态。权限只查不请求；占用空间另有模型。
@MainActor @Observable final class PermissionsDataModel {
    enum Access: Equatable {
        case allowed
        /// 问过，仍没给。
        case denied
        /// 没问过。
        case whenUsed
    }
    struct PermissionRow: Identifiable, Equatable {
        let id: Permission, title: String, symbol: String
        /// 用到它的功能。
        let users: String
        /// 各组件清单里的用途说明。
        let purpose: String
        let access: Access
    }

    private(set) var permissionRows: [PermissionRow] = []
    let center: PluginCenterModel
    let storage: StorageModel
    private let permissions: any PermissionAccess

    init(center: PluginCenterModel, commands: any CommandCenter, permissions: any PermissionAccess) {
        self.center = center; self.permissions = permissions; storage = StorageModel(features: center, center: commands)
    }

    /// 有问过仍没给、而开着的功能离不了的权限。与侧栏同一个算法。
    var needsAttention: Bool { permissionRows.contains { $0.access == .denied && center.requires($0.id) } }

    /// 授权状态系统不会通知，打开页面和回到应用时各读一次。
    func readPermissions() {
        // 次序照画板，不是枚举声明的次序。
        let fresh = [Permission.screenCapture, .accessibility, .microphone, .speechRecognition].compactMap { permission -> PermissionRow? in
            let users = center.catalog.plugins.filter { $0.components.contains { $0.permissions[permission] != nil } }
            guard !users.isEmpty else { return nil }
            var purposes: [String] = []
            for text in center.catalog.components.compactMap({ $0.permissions[permission] }) where !purposes.contains(text) { purposes.append(text) }
            let symbol = switch permission {
            case .screenCapture: "display"
            case .accessibility: "macwindow"
            case .microphone: "mic"
            case .speechRecognition: "waveform"
            }
            return PermissionRow(id: permission, title: permission.shortName, symbol: symbol, users: Words.list(users.map(\.title)),
                                 purpose: purposes.joined(separator: "\n"),
                                 access: permissions.isGranted(permission) ? .allowed : permissions.wasAsked(permission) ? .denied : .whenUsed)
        }
        if fresh != permissionRows { permissionRows = fresh }
    }
    func openSettings(_ permission: Permission) { center.openSettings(permission) }
}
