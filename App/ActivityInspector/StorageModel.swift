import ActivityLedger
import Contracts
import Observation
import PluginRuntime

/// 占用空间组的状态：一个组件的一类数据一行。只在页面显示期间量，量的是真实目录。
@MainActor @Observable final class StorageModel {
    /// 还没量到的组件不在里面。
    private(set) var usage: [ComponentID: [DataClass: Int]] = [:]
    /// 从按下行尾的按钮到做完。询问前要先算大小，这段时间组件还不算忙。
    private(set) var acting: Set<ComponentID> = []
    let features: PluginCenterModel
    private let center: any CommandCenter
    private var subscription: Subscription?
    private var measuring: Task<Void, Never>?
    /// 上次看到的：正在执行的动作、各组件的运行状态。
    private var seen = Seen()
    private struct Seen: Equatable { var sessions: Set<InvocationID> = [], states: [ComponentID: ComponentState] = [:] }

    init(features: PluginCenterModel, center: any CommandCenter) { self.features = features; self.center = center }

    /// 存数据的组件，关着的也算。
    private var storing: [ComponentID] { features.catalog.components.filter { !$0.storedData.isEmpty || !$0.data.isEmpty }.map(\.id) }
    var rows: [StorageRow] {
        // 恢复模式下开着的也不运行，组件自己的动作发起不了。
        let on = features.isRecovering ? [] : features.plugins.flatMap(\.all).filter { $0.state == .idle || $0.state == .live }.map(\.id)
        return StorageSnapshot.rows(usage: usage, enabled: Set(on), catalog: features.catalog)
    }
    func isDisabled(_ row: StorageRow) -> Bool {
        guard let component = features.row(row.id.component) else { return true }
        if component.isBusy || component.state == .stopping || acting.contains(component.id) { return true }
        // 清缓存不问，会话写到一半的内容也在缓存里（录动图、长截图），不能让它顺手中断。后台工作不算，索引扫描时照样能清。
        if case .clearCache = row.button, component.task != nil { return true }
        // 要先开启的：没停干净开不了，恢复模式下开了也不运行。
        if case .enableThenAction = row.button { return features.isRecovering || !component.canSwitch }
        return false
    }

    func start() {
        guard subscription == nil else { return }
        seen = look()
        subscription = center.changes.observe { [weak self] in self?.follow() }
        measure()
    }
    func stop() {
        subscription?.cancel(); subscription = nil
        measuring?.cancel(); measuring = nil
    }
    private func look() -> Seen {
        let ids = storing
        return Seen(sessions: Set(center.sessions.filter { ids.contains($0.component) }.map(\.id)),
                    states: Dictionary(uniqueKeysWithValues: ids.compactMap { id in features.row(id).map { (id, $0.state) } }))
    }
    /// 只认动作结束与开关、停止，会话的进度不算，免得反复遍历目录。
    private func follow() {
        let last = seen
        seen = look()
        if !last.sessions.isSubset(of: seen.sessions) || last.states != seen.states { measure() }
    }
    /// 先开始的可能后量完，所以每次都作废上一次的。
    private func measure() {
        measuring?.cancel()
        measuring = Task { [weak self, features, storing] in
            for id in storing {
                let sizes = await features.usage(of: id)
                if Task.isCancelled { return }
                self?.usage[id] = sizes
            }
        }
    }

    func press(_ row: StorageRow) async {
        let id = row.id.component
        guard let button = row.button, acting.insert(id).inserted else { return }
        defer { acting.remove(id); if subscription != nil { measure() } }
        switch button {
        case .clearCache: await features.clearCache(id)
        // 与功能页右键菜单的「清除数据…」是同一条路。
        case .eraseContent: await features.eraseData(id)
        case .action where row.id.kind == .content: await features.eraseData(id)
        case .action(let action): await features.start(action)
        case .enableThenAction(_, let action):
            await features.setComponent(id, on: true)
            if features.row(id)?.isOn == true { await features.start(action) }   // 没开成的原因上一步已经说过
        }
    }
}
