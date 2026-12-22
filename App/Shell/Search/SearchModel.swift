import Contracts
import Observation

/// 一个搜索来源。命令是第一个，应用、文件等以后各自接入，互不影响。
@MainActor protocol SearchSource: AnyObject {
    var id: String { get }
    var title: String { get }
    /// `update` 可以当场调用，也可以稍后、分批调用，每次给出这个来源目前的全部结果。
    /// 返回值供面板关闭或换词时取消；已经发出的迟到结果由 `SearchModel` 按编号丢弃。
    func search(_ query: String, update: @escaping @MainActor (SearchOutcome) -> Void) -> Task<Void, Never>?
}

enum SearchOutcome {
    case partial([SearchItem])
    case finished([SearchItem])
    case failed(ActionError)
}

struct SearchItem: Identifiable {
    struct Action: Identifiable {
        /// 条目内唯一且稳定。刷新后按它找回选中的动作，不能随次序或文案变化。
        var id: String
        var title: String, symbol: String, run: @MainActor () -> Void
    }
    /// 来源内唯一且稳定。不同来源可以重名。
    var id: String
    var title: String, symbol: String
    /// 归属，如插件名。
    var origin: String
    var shortcut: String?
    /// 预览区逐行显示的说明。
    var details: [(label: String, value: String)] = []
    /// 第一个就是回车执行的默认动作，不能为空。
    var actions: [Action]
}

/// 搜索面板的全部状态与规则，不涉及窗口（HST-02 至 HST-05）。
@MainActor @Observable final class SearchModel {
    struct RowID: Hashable { let source: String, item: String }
    struct Row: Identifiable {
        let id: RowID, item: SearchItem
        /// 非 nil 时回车不执行，并显示这句原因。
        var unavailable: String?
    }
    enum Phase: Equatable { case loading, finished, failed(ActionError) }

    private(set) var query = ""
    private(set) var rows: [Row] = []
    private(set) var selection: RowID?
    /// ⌘K 展开的动作层里选中的动作；nil 即没有展开。`index` 是它最近所在的位置，动作失效后从这里继续移动。
    private var action: (id: String, index: Int)?
    private(set) var phases: [String: Phase] = [:]

    @ObservationIgnored let sources: [any SearchSource]
    @ObservationIgnored private var results: [String: [SearchItem]] = [:]
    /// 查询编号。每次换词、刷新、关闭都前进，旧编号的结果一律不收。
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []

    init(sources: [any SearchSource]) { self.sources = sources }

    var selected: Row? { rows.first { $0.id == selection } }
    var isActionsOpen: Bool { action != nil }
    /// 选中的动作现在排第几。没有展开，或刷新后已没有这个动作时为 nil。
    var actionIndex: Int? { action.flatMap { action in selected?.item.actions.firstIndex { $0.id == action.id } } }
    /// 回车不可用的原因，显示在底栏。
    var unavailable: String? { selected.flatMap { $0.unavailable ?? (isActionsOpen && actionIndex == nil ? "这个动作已失效，请重新选择" : nil) } }
    var isLoading: Bool { phases.values.contains(.loading) }
    /// 全部来源都查完且没有失败，才能说「没有匹配」。
    var isEmptyResult: Bool { rows.isEmpty && !phases.isEmpty && phases.values.allSatisfy { $0 == .finished } }
    var failures: [(title: String, error: ActionError)] {
        sources.compactMap { source in if case .failed(let error) = phases[source.id] { (source.title, error) } else { nil } }
    }

    // MARK: 查询

    func open() { search("") }
    func type(_ text: String) { if text != query { search(text) } }
    /// 可用动作变了：原词重查，已选中的对象不换。
    func refresh() { run() }
    func close() {
        stop()
        query = ""; rows = []; results = [:]; phases = [:]; selection = nil; action = nil
    }
    private func search(_ text: String) {
        query = text; results = [:]; rows = []; selection = nil; action = nil
        run()
    }
    private func stop() {
        generation += 1
        tasks.forEach { $0.cancel() }
        tasks = []
    }
    private func run() {
        stop()
        let current = generation
        for source in sources { phases[source.id] = .loading }
        for source in sources {
            let task = source.search(query) { [weak self] outcome in
                if let self, current == generation { accept(outcome, from: source.id) }
            }
            if let task { tasks.append(task) }
        }
    }
    private func accept(_ outcome: SearchOutcome, from source: String) {
        switch outcome {
        case .partial(let items): results[source] = items
        case .finished(let items): results[source] = items; phases[source] = .finished
        case .failed(let error): phases[source] = .failed(error)   // 已经到手的结果留着，只标记这个来源
        }
        rebuild()
    }

    private func rebuild() {
        let previous = rows
        var seen: Set<RowID> = []
        rows = sources.flatMap { source in
            (results[source.id] ?? []).map { Row(id: RowID(source: source.id, item: $0.id), item: $0) }
        }.filter { seen.insert($0.id).inserted }

        // 动作层保持展开：收起会让回车落到默认动作上，那不是用户选的那个（HST-04）。
        if let index = actionIndex { action?.index = index }
        guard let selection else { self.selection = rows.first?.id; return }
        guard !rows.contains(where: { $0.id == selection }),
              let index = previous.firstIndex(where: { $0.id == selection }) else { return }
        // 选中的对象不见了：留在原位并禁用，不能让回车落到顶上来的另一个对象（HST-04）。
        var lost = previous[index]
        lost.unavailable = phases[selection.source] == .loading ? "正在重新确认" : "已失效，请重新选择"
        rows.insert(lost, at: min(index, rows.count))
    }

    // MARK: 键盘

    func move(_ step: Int) {
        if let action {
            guard let actions = selected?.item.actions, !actions.isEmpty else { return }
            // 失效的动作已不占位置，它后面的一个正好顶到原位。
            let target = actionIndex.map { $0 + step } ?? (step > 0 ? action.index + step - 1 : action.index + step)
            let index = min(max(target, 0), actions.count - 1)
            self.action = (actions[index].id, index)
        } else if let index = rows.firstIndex(where: { $0.id == selection }) {
            select(rows[min(max(index + step, 0), rows.count - 1)].id)
        }
    }
    func select(_ id: RowID) {
        guard id != selection, rows.contains(where: { $0.id == id }) else { return }
        selection = id; action = nil
        rebuild()   // 离开失效的那一行后，它就不必再留着
    }
    func selectAction(_ id: String) { action = (id, selected?.item.actions.firstIndex { $0.id == id } ?? 0) }
    func toggleActions() {
        guard action == nil, let selected, selected.unavailable == nil, let first = selected.item.actions.first else { action = nil; return }
        action = (first.id, 0)
    }
    /// 返回上一层；已在最外层时返回 false，由面板收起。
    func back() -> Bool {
        guard action != nil else { return false }
        action = nil
        return true
    }
    /// 回车会执行的动作。没有选中，或对象、动作已失效时为 nil。
    var pending: SearchItem.Action? {
        guard let selected, unavailable == nil else { return nil }
        return actionIndex.map { selected.item.actions[$0] } ?? selected.item.actions.first
    }
}
