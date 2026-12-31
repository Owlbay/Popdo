import AppWords
import Dispatch
import Contracts
import Observation

/// 侧栏里的一行。
struct SidebarRow: Identifiable {
    enum ID: Hashable { case page(String), hit(page: String, mark: AnyHashable) }
    let id: ID, title: String, entry: SidebarEntry
}

/// 侧栏的状态：停在哪一页、查找词、筛选。页面由外面给，每次现取，取的时候读到的状态一变侧栏就跟着变。
@MainActor @Observable final class SidebarModel {
    enum Filter: String, CaseIterable {
        case all, enabled, running, attention
        var title: String { switch self { case .all: tr("全部"); case .enabled: tr("已开启"); case .running: tr("运行中"); case .attention: tr("需要处理") } }
        func matches(_ entry: SidebarEntry) -> Bool {
            switch self { case .all: true; case .enabled: !entry.isDimmed; case .running: entry.isRunning; case .attention: entry.needsAttention }
        }
    }

    var query = "" { didSet { pending = nil; dropMissingHit() } }
    var filter = Filter.all { didSet { pending = nil; dropMissingHit() } }
    /// 窗口关掉后只是藏起来，页面要自己拆掉：否则它会一直跟着状态变化刷新、读占用（A30）。
    private(set) var isPresented = false
    /// 变大一次，查找框就取得焦点。
    private(set) var findRequests = 0
    /// 同上，列表取得焦点。
    private(set) var listRequests = 0
    private var page: String?
    private var pending: SidebarRow.ID?
    /// 在查找结果里选中的组件或动作。
    private var hit: AnyHashable?
    /// 这次开窗后看过的页：不再常驻了也留到关窗，免得正看着的「功能」总页在恢复正常的那一刻消失。
    private var visited: Set<String> = []
    @ObservationIgnored private let source: () -> [SidebarEntry]

    init(entries: @escaping () -> [SidebarEntry]) { source = entries }

    /// 换页只改选中项，不重建每个插件的动作与搜索别名。开关、权限等实际依赖改变时失效。
    @ObservationIgnored private var cachedPages: [SidebarEntry]?
    private var pages: [SidebarEntry] {
        guard isPresented else { return source() }
        access(keyPath: \.pages)
        if let cachedPages { return cachedPages }
        let result = withObservationTracking { source() } onChange: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.withMutation(keyPath: \.pages) { self.cachedPages = nil }
            }
        }
        cachedPages = result
        return result
    }

    /// 上段在前，下段在后，各段内按给的次序。
    var entries: [SidebarEntry] {
        let shown = pages.filter { $0.isListed || visited.contains($0.id) }
        return shown.filter { $0.section == .general } + shown.filter { $0.section == .feature }
    }
    /// 正显示的页。它可以不在侧栏里，例如筛选把它藏起来了。
    var current: SidebarEntry? { let all = entries; return all.first { $0.id == page } ?? all.first }
    var isSearching: Bool { query.contains { !$0.isWhitespace } }

    /// 侧栏现在列出的行。查找时每一页下面接着它命中的组件、再是命中的动作。
    var rows: [SidebarRow] {
        entries.filter { filter == .all || $0.section == .feature && filter.matches($0) }.flatMap { entry -> [SidebarRow] in
            let row = SidebarRow(id: .page(entry.id), title: entry.title, entry: entry)
            guard isSearching else { return [row] }
            let hits = hits(in: entry)
            return hits.isEmpty && !matches([entry.title], entry.searchNames) ? [] : [row] + hits
        }
    }
    private func hits(in entry: SidebarEntry) -> [SidebarRow] {
        func row(_ title: String, _ mark: AnyHashable) -> SidebarRow { SidebarRow(id: .hit(page: entry.id, mark: mark), title: title, entry: entry) }
        // 组件没有自己的别名：旧叫法只记在动作上，命中时组件也要能找到。
        return entry.components.filter {
            $0.isListed && matches([$0.title] + $0.aliases + $0.actions.flatMap(\.aliases), $0.searchNames.adding(aliasesOf: $0.actions.map(\.searchNames)))
        }.map { row($0.title, $0.mark) }
            + entry.components.flatMap(\.actions).filter { matches([$0.title] + $0.aliases, $0.searchNames) }.map { row($0.title, $0.mark) }
    }
    private func matches(_ names: [String], _ searchNames: SearchNames) -> Bool {
        var one = ActionDescriptor(id: "", title: names[0], aliases: Array(names.dropFirst()))
        one.searchNames = searchNames
        return !CommandSearch.rank([one], query: query).isEmpty
    }

    /// 筛选项旁边的数，按功能计。
    func count(_ filter: Filter) -> Int { entries.count { $0.section == .feature && filter.matches($0) } }

    var selection: SidebarRow.ID? { selection(in: rows) }
    func selection(in rows: [SidebarRow]) -> SidebarRow.ID? {
        if let pending, rows.contains(where: { $0.id == pending }) { return pending }
        guard let current else { return nil }
        let selected = hit.map { .hit(page: current.id, mark: $0) } ?? SidebarRow.ID.page(current.id)
        return rows.contains { $0.id == selected } ? selected : nil
    }
    /// 列表的鼠标事件只更新高亮。等事件返回再装右页，连按方向键时只装最后选中的页。
    func selectFromList(_ id: SidebarRow.ID) {
        guard pending != id else { return }
        pending = id
        DispatchQueue.main.async { [weak self] in
            guard let self, pending == id else { return }
            select(id)
        }
    }
    func select(_ id: SidebarRow.ID) {
        pending = nil
        switch id {
        case .page(let page): go(to: page); hit = nil
        case .hit(let page, let mark): go(to: page); hit = mark
        }
    }
    private func go(to page: String) {
        self.page = page
        if isPresented, !visited.contains(page) { visited.insert(page) }
    }
    /// 要在当前页里标出的那一块。只因组件或动作命中才列出来的页，选中页本身时标第一个命中的（画板 BaseFilterFind）。
    var mark: AnyHashable? {
        guard isSearching, let current else { return nil }
        if let hit { return hit }
        guard case .hit(_, let first)? = hits(in: current).first?.id, !matches([current.title], current.searchNames) else { return nil }
        return first
    }
    private func dropMissingHit() { if hit != nil, selection == nil { hit = nil } }

    func find() { findRequests += 1 }
    func focusList() { listRequests += 1 }
    /// 没有可清的时再按 Esc：关窗，由窗口接上。
    @ObservationIgnored var leave: () -> Void = {}
    /// Esc：先清查找词，再清筛选。
    /// - Returns: 没有可清的就是 false。
    func clearStep() -> Bool {
        if !query.isEmpty { query = "" } else if filter != .all { filter = .all } else { return false }
        return true
    }
    func clear() { query = ""; filter = .all }

    /// - Parameter page: nil 保持上次停留的页。
    func open(_ page: String?) {
        pending = nil
        isPresented = true
        if let current { go(to: current.id) }   // 没选过页时停在第一页；记下来，开着的时候前面多出一页也不会跳走
        guard let page, pages.contains(where: { $0.id == page }) else { return }
        clear()   // 免得要去的那一页被筛掉，侧栏里看不见
        select(.page(page))
    }
    func close() { isPresented = false; cachedPages = nil; visited = []; clear() }
}
