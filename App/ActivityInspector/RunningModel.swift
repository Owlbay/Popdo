import ActivityLedger
import Contracts
import Observation
import PluginRuntime

/// 「正在运行」页的状态。只在页面显示期间跟随变化，每次都从来源整个重算，不另存一份。
@MainActor @Observable final class RunningModel {
    private(set) var rows: [ActivityRow] = []
    /// 按了还没做完的行，做完之前不能再按。
    private(set) var acting: Set<ActivityRow.ID> = []
    @ObservationIgnored private var watching: [Subscription] = []
    @ObservationIgnored private var pending: Task<Void, Never>?
    private let center: any CommandCenter, runtime: PluginRuntime, ledger: Ledger, features: PluginCenterModel

    /// 长截图结束后留下的是一张图，所以不叫「停止」。
    private static let finishTitles: [ActionID: String] = ["capture.scroll.start": "完成"]

    init(center: any CommandCenter, runtime: PluginRuntime, ledger: Ledger, features: PluginCenterModel) {
        self.center = center; self.runtime = runtime; self.ledger = ledger; self.features = features
    }

    func start() {
        guard watching.isEmpty else { return }
        // 编辑窗口关掉时不发命令的变化，但会放掉图像，所以账本也要听。
        watching = [center.changes, ledger.changes].map { $0.observe { [weak self] in self?.schedule() } }
        read()
    }
    func stop() {
        watching.forEach { $0.cancel() }; watching = []
        pending?.cancel(); pending = nil
    }
    /// 同一轮里来几次变化只重算一次。
    private func schedule() {
        guard pending == nil else { return }
        pending = Task { [weak self] in
            guard !Task.isCancelled, let self else { return }
            pending = nil
            read()
        }
    }
    /// 未保存内容改了不发变化，页面在窗口之间切换时也调它。
    func read() {
        let catalog = center.catalog
        var unreleased: [ComponentID: Unreleased] = [:], unsaved: [(component: ComponentID, item: UnsavedItem)] = []
        for id in catalog.components.map(\.id) {
            switch runtime.state(of: id) {
            case .stopping: unreleased[id] = .stopping
            case .releaseFailed(let reason): unreleased[id] = .failed(reason)
            default: unsaved += (runtime.liveInstance(of: id)?.unsaved ?? []).map { (id, $0) }
            }
        }
        var fresh = ActivitySnapshot.rows(sessions: center.sessions, unreleased: unreleased, activities: center.activities, holdings: center.holdings,
                                          unsaved: unsaved, catalog: catalog, finishTitles: Self.finishTitles) { $0.text }
        for index in fresh.indices where fresh[index].symbol.isEmpty { fresh[index].symbol = features.symbol(of: fresh[index].owner) }
        if fresh != rows { rows = fresh }
    }

    func press(_ button: ActivityRow.Button, in row: ActivityRow) async {
        guard acting.insert(row.id).inserted else { return }
        defer { acting.remove(row.id) }
        switch button {
        case .control(let control, let session): center.control(control, session: session)
        case .cancel(let session): center.cancel(session)
        case .action(let action, let entry): await features.start(action, from: entry)
        case .closeComponent(let id): await features.setComponent(id, on: false)
        case .retryRelease(let id): await features.retryRelease(id)
        case .open(let id, let version):
            // 列出来之后又改过的，编号换了，仍是同一份。
            let items = runtime.liveInstance(of: id)?.unsaved ?? []
            (items.first { $0.id == version } ?? items.first { $0.id.sharesSource(with: version) })?.reveal()
        }
    }
}
