import Contracts
import Observation
import PluginRuntime

/// 「权限与数据」页的状态。权限只查不请求；占用与清除走 `PluginCenterModel` 现有的接口。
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
    struct StorageRow: Identifiable, Equatable {
        let id: ComponentID, title: String, symbol: String
        let state: ComponentState?, isBusy: Bool
    }

    private(set) var permissionRows: [PermissionRow] = []
    /// 还没读到的组件不在里面。
    private(set) var bytes: [ComponentID: Int] = [:]
    /// 在本页清过几次。开关状态清完与清之前一样，页面靠它知道要重读占用。
    private(set) var erasures = 0
    /// 从按下「清除…」到做完。询问前要先算大小，这段时间组件还不算忙。
    private(set) var erasing: Set<ComponentID> = []
    let center: PluginCenterModel
    private let commands: any CommandCenter, permissions: any PermissionAccess
    private var subscription: Subscription?
    private var ongoing: Set<InvocationID> = []
    private var measuring: Task<Void, Never>?
    /// 第几次读占用。先开始的可能后算完，只认最后一次的结果。
    private var round = 0

    init(center: PluginCenterModel, commands: any CommandCenter, permissions: any PermissionAccess) {
        self.center = center; self.commands = commands; self.permissions = permissions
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
            let (title, symbol) = switch permission {
            case .screenCapture: ("录屏", "display")
            case .accessibility: ("辅助功能", "macwindow")
            case .microphone: ("麦克风", "mic")
            case .speechRecognition: ("语音识别", "waveform")
            }
            return PermissionRow(id: permission, title: title, symbol: symbol, users: users.map(\.title).joined(separator: "、"),
                                 purpose: purposes.joined(separator: "\n"),
                                 access: permissions.isGranted(permission) ? .allowed : permissions.wasAsked(permission) ? .denied : .whenUsed)
        }
        if fresh != permissionRows { permissionRows = fresh }
    }
    func openSettings(_ permission: Permission) { center.openSettings(permission) }

    /// 只有存数据的组件，关着的也算。
    var storageRows: [StorageRow] {
        center.catalog.plugins.flatMap { plugin in
            plugin.components.filter { !$0.storedData.isEmpty }.map { component in
                let row = center.row(component.id)
                return StorageRow(id: component.id, title: component.title, symbol: component.symbol.isEmpty ? plugin.symbol : component.symbol,
                                  state: row?.state, isBusy: row?.isBusy ?? false)
            }
        }
    }
    /// 页面显示期间跟着动作走：一闪而过的动作前后状态都一样，页面看不出数据变了。
    func start() {
        guard subscription == nil else { return }
        ongoing = storingSessions
        subscription = commands.changes.observe { [weak self] in self?.remeasureIfFinished() }
    }
    func stop() {
        subscription?.cancel(); subscription = nil
        measuring?.cancel()
    }
    private var storingSessions: Set<InvocationID> {
        let storing = Set(storageRows.map(\.id))
        return Set(commands.sessions.filter { storing.contains($0.component) }.map(\.id))
    }
    /// 只认动作结束，会话的进度不算，免得反复遍历目录。由这里直接读：靠页面的 `task(id:)` 触发，同一帧里连变几次会丢。
    private func remeasureIfFinished() {
        let running = storingSessions, hasFinished = !ongoing.isSubset(of: running)
        ongoing = running
        guard hasFinished else { return }
        measuring?.cancel()
        measuring = Task { [weak self] in await self?.measure() }
    }
    /// 由页面在显示期间调用；页面消失时任务取消，不再往下读。
    func measure() async {
        // 还没开始就被取消的，不能把别人正在读的作废。
        if Task.isCancelled { return }
        round += 1
        let current = round
        for row in storageRows {
            if Task.isCancelled { return }
            let size = await center.bytes(of: row.id)
            if Task.isCancelled || current != round { return }
            bytes[row.id] = size
        }
    }
    func erase(_ id: ComponentID) async {
        guard erasing.insert(id).inserted else { return }
        defer { erasing.remove(id) }
        await center.eraseData(id)
        erasures += 1
    }
}
