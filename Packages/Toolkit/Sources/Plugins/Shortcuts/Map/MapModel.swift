import Contracts
import Foundation
import KeyDirectory
import Observation
import Words

/// 面板的状态：读到了什么、怎么分栏、在查什么、选中哪一行、滚到哪一栏。一次打开一份，收起就丢。
@MainActor @Observable final class MapModel {
    /// 齐了才画整表。读得慢时先出一小块「正在读取」，只换这一次。
    enum Stage { case waiting, reading, sheet }
    /// 底栏左边，一次只写一样。
    enum Status: Equatable { case held, listening, finding(String), reading(String), unfinished(String), reason(String), conflicts(Int), hint }
    /// `menu` 带的是读多久，不给用目录平常的上限。
    private enum Step: Equatable { case system, menu(Duration?) }
    typealias Sleep = @Sendable (Duration) async throws -> Void

    /// 等这么久还没读完才说正在读取：一闪而过的转圈也是打扰。
    nonisolated static let patience = Duration.milliseconds(300)
    /// 重试给得久一些：再给同样的上限，结果不会变。
    nonisolated static let retryBudget = Duration.seconds(5)

    private(set) var stage = Stage.waiting
    private(set) var list: MapList?
    private(set) var layout = SheetLayout.plan(front: [], rest: [], in: .zero)
    private(set) var selection: MapRow.ID?
    private(set) var query = ""
    /// 「按键查找」收到的键。有它就没有字，查的是它。
    private(set) var key: Keystroke?
    /// 输入框里看得见的字，包括输入法还没上屏的。空着时输入框看不见。
    private(set) var draft = ""
    /// 查到的几行，nil 即没在查。
    private(set) var hits: Set<MapRow.ID>?
    /// 查到了什么，写在底栏。
    private(set) var result = ""
    /// 正在等按键。
    private(set) var isListening = false
    /// 最左边是第几栏，说明占的也算。
    private(set) var first = 0
    /// 手指正拖着，离整栏差多少。
    private(set) var drag: CGFloat = 0
    private(set) var snapshot: KeySnapshot?
    let front: FrontApp?
    /// 按住显示的：不收键盘，只能看和滚动，松开就收起。
    let isHeld: Bool

    @ObservationIgnored var onGo: (Destination) -> Void = { _ in }
    /// 有东西可以画了，只叫一次。
    @ObservationIgnored var onReady: () -> Void = {}
    /// 开始等按键之前。面板在这里确认自己拿着键盘，没有就不开始。
    @ObservationIgnored var willListen: () -> Bool = { true }
    /// 0.3 秒怎么等，测试里换掉。
    @ObservationIgnored var sleep: Sleep = { try await Task.sleep(for: $0) }
    /// Popdo 的全局键撤着的凭据，放掉就恢复。
    @ObservationIgnored private var pause: Subscription?
    @ObservationIgnored private var watch: Subscription?
    private let directory: any KeyDirectoryService, gate: (any PermissionGate)?, shortcuts: (any Shortcuts)?, canReveal: Bool
    private var rows: [MapRow.ID: MapRow] = [:]
    /// 表最大能放多大，不含内边距与底栏。
    private var area = CGSize.zero
    private var needsPermission = false
    /// 排着队要读的，头一个正在读。目录的几步不能同时进行。
    private var steps: [Step] = []
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var wait: Task<Void, Never>?

    init(directory: any KeyDirectoryService, front: FrontApp?, gate: (any PermissionGate)?, shortcuts: (any Shortcuts)?, canReveal: Bool, isHeld: Bool = false) {
        self.isHeld = isHeld
        self.directory = directory; self.front = front; self.gate = gate; self.shortcuts = shortcuts; self.canReveal = canReveal
    }

    // MARK: 打开与读取

    /// - Parameter area: 屏幕上能用多大一块。
    func open(in area: CGSize) {
        resize(to: area)
        snapshot = directory.ownSnapshot()
        steps = [.system]
        wantMenu(nil)
        watch = gate?.changes.observe { [weak self] in self?.permissionChanged() }
        wait = Task { [weak self, sleep] in
            try? await sleep(Self.patience)
            if !Task.isCancelled { self?.showReading() }
        }
        work()
    }
    /// 返回还没退出的读取，已经取消。
    func close() -> Task<Void, Never>? {
        defer { job = nil }
        job?.cancel()
        wait?.cancel(); wait = nil
        watch = nil
        stopListening()
        steps = []; snapshot = nil; list = nil; rows = [:]; selection = nil; query = ""; key = nil; draft = ""; hits = nil; result = ""; needsPermission = false
        layout = .plan(front: [], rest: [], in: .zero)
        return job
    }
    var isReading: Bool { steps.contains { $0 != .system } }
    private func wantMenu(_ budget: Duration?) {
        guard front != nil, !isReading else { return }
        needsPermission = gate?.isGranted(.accessibility) == false
        if !needsPermission { steps.append(.menu(budget)) }
    }
    private func work() {
        guard job == nil, !steps.isEmpty else { return }
        job = Task { [weak self, directory, front] in
            while !Task.isCancelled, let step = self?.steps.first, let snapshot = self?.snapshot {
                var fresh = snapshot
                switch (step, front) {
                case (.system, _): fresh = await directory.addingSystem(to: snapshot)
                case (.menu(let budget?), let front?): fresh = await directory.adding(app: front.pid, named: front.name, to: snapshot, within: budget)
                case (.menu(nil), let front?): fresh = await directory.adding(app: front.pid, named: front.name, to: snapshot)
                case (.menu, nil): break
                }
                if Task.isCancelled { return }
                self?.merge(fresh)
            }
            self?.job = nil
        }
    }
    /// 齐了再排：分栏取决于全部内容，边读边排每一栏都在跳。
    private func merge(_ fresh: KeySnapshot) {
        steps.removeFirst()
        snapshot = fresh
        if steps.isEmpty { arrange() }
    }
    private func showReading() {
        guard stage == .waiting, snapshot != nil else { return }
        stage = .reading
        onReady()
    }
    private func arrange() {
        guard let snapshot else { return }
        wait?.cancel(); wait = nil
        let list = MapList(snapshot, appName: front?.name, needsPermission: needsPermission)
        self.list = list
        rows = Dictionary((list.front + list.rest).flatMap(\.rows).map { ($0.id, $0) }) { first, _ in first }
        if let id = selection, rows[id] == nil { selection = nil }
        plan()
        find()
        let isFirst = stage == .waiting
        stage = .sheet
        if isFirst { onReady() }
    }
    private func plan() {
        guard let list else { return }
        layout = .plan(front: list.front.map(\.sheet), rest: list.rest.map(\.sheet), in: area, reserved: list.notice == nil ? 0 : 2)
        drag = 0
        first = min(first, furthest)
        showSelection()
    }
    /// 换了屏幕或分辨率。
    func resize(to area: CGSize) {
        guard area != self.area else { return }
        self.area = area
        plan()
    }
    /// 没读完或读不了时再读一次。
    func retry() {
        guard canRetry else { return }
        wantMenu(Self.retryBudget)
        if isReading { work() } else { arrange() }   // 权限刚被收回：不去读，换成说明
    }
    private func permissionChanged() {
        guard needsPermission || snapshot?.app == .needsPermission, gate?.isGranted(.accessibility) == true else { return }
        wantMenu(nil)
        work()
    }
    var canRetry: Bool { if isReading { false } else { switch snapshot?.app { case .loaded(_, partial: true), .unreadable: true; default: false } } }
    var canAllow: Bool { gate != nil && !isHeld }
    func allow() { if canAllow { onGo(.allow) } }

    // MARK: 查找。次序、分栏、大小都不变，只改明暗。

    /// 打的字。键块在的时候打字，键块就没了；传空的即清掉。
    func type(_ text: String) {
        compose(text)
        look(for: text, nil)
    }
    /// 输入框里现在看得见什么，还没上屏的也算。
    func compose(_ text: String) { if draft != text { draft = text } }
    private func look(for text: String, _ stroke: Keystroke?) {
        guard text != query || stroke != key else { return }
        query = text; key = stroke
        find()
        if let hits, let selection, !hits.contains(selection) { self.selection = nil }
        // 命中的都不在眼前时，滚到第一个。
        let places = stops
        if hits != nil, let near = places.first, !places.contains(where: { isInView($0.column) }) { show(near.column) }
    }
    private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func find() {
        guard let snapshot, key != nil || !needle.isEmpty else { hits = nil; result = ""; return }
        if let stroke = key ?? KeyQuery(needle).stroke { return (hits, result) = owners(of: stroke, in: snapshot) }
        let keys = KeyQuery(needle), needle = needle
        let found = snapshot.entries.filter { entry in
            // 与快捷键页同一套名称查找，拼音首字母、另一种语言的名称也认。
            var action = ActionDescriptor(id: "", title: entry.title, aliases: entry.aliases + [entry.detail] + entry.path.dropFirst())
            action.searchNames = entry.searchNames
            return !CommandSearch.rank([action], query: needle).isEmpty || entry.keys.contains(where: keys.matches)
        }
        hits = Set(found.map(\.id))
        result = found.isEmpty ? tr("没有结果") : tr("\(found.count) 项")
    }
    /// 一个键的全部归属，谁先收到听目录的。
    private func owners(of stroke: Keystroke, in snapshot: KeySnapshot) -> (Set<MapRow.ID>, String) {
        let owners = snapshot.owners(of: stroke), named = owners.filter { $0.entry.source != .reserved }, count = named.count, hits = Set(named.map(\.entry.id))
        if owners.isEmpty { return (hits, tr("没查到，其他应用的全局快捷键查不到")) }
        if named.count < owners.count { return (hits, count == 0 ? tr("系统保留") : MapList.spoken([tr("\(count) 项"), tr("系统保留")])) }
        // 没有谁被盖住就没有先后：固定按键各在自己的窗口里，同名同键的是一件事。
        guard named.contains(where: \.isCovered), let first = named.first(where: { !$0.isCovered && !$0.entry.isAsleep }) else { return (hits, tr("\(count) 项")) }
        return (hits, tr("\(count) 项，「\(first.entry.title)」先收到"))
    }

    // MARK: 按键查找

    var canListen: Bool { shortcuts != nil && !isHeld }
    /// 撤下 Popdo 自己的全局键，等一个键。原来查的先留着，取消了还在。
    func listen() {
        guard canListen, let shortcuts, !isListening, willListen() else { return }
        pause = shortcuts.pauseGlobalKeys()
        isListening = true
    }
    /// 收到了，当场反查。全局键要等松手才放回（`stopListening`）：此刻就注册的话，手还没离开，这一下会触发那个动作。
    func hear(_ stroke: Keystroke) {
        guard isListening else { return }
        isListening = false
        compose("")
        look(for: "", stroke)
    }
    func stopListening() {
        if isListening { isListening = false }
        pause?.cancel(); pause = nil
    }

    // MARK: 底栏

    var status: Status {
        if isHeld { return .held }
        if isListening { return .listening }
        if key != nil || !draft.isEmpty { return .finding(result) }
        if isReading, list?.notice == nil, let front { return .reading(front.name) }
        if !isReading, case .loaded(let name, partial: true) = snapshot?.app { return .unfinished(name) }
        if let reason = selected?.reason { return .reason(reason) }
        if let count = list?.conflicts, count > 0 { return .conflicts(count) }
        return .hint
    }
    /// 右边还没看到的几组，全看到了为 nil。
    var more: String? {
        let groups = Dictionary(((list?.front ?? []) + (list?.rest ?? [])).map { ($0.id, $0.short ?? $0.title ?? "") }) { first, _ in first }
        var seen: Set<String> = [], names: [String] = []
        for column in layout.columns.dropFirst(max(0, first + shown - layout.reserved)) {
            for case .title(let id, _) in column.items.map(\.kind) where seen.insert(id).inserted { names.append(groups[id] ?? "") }
        }
        if names.isEmpty { return nil }
        return names.count > 2 ? tr("\(names[0])、\(names[1])等 \(names.count) 组") : Words.list(names)
    }

    // MARK: 选中

    func row(id: MapRow.ID) -> MapRow? { rows[id] }
    var selected: MapRow? { selection.flatMap { rows[$0] } }
    /// 选中行的去处。没领到对应能力时没有。
    var destination: Destination? {
        guard let destination = selected?.destination else { return nil }
        switch destination {
        case .bind, .edit, .enable: return canReveal ? destination : nil
        case .allow: return canAllow ? destination : nil
        case .systemSettings: return destination
        }
    }
    func go() { if let destination { onGo(destination) } }
    func select(_ id: MapRow.ID) { if !isHeld, rows[id]?.isSelectable == true { selection = id } }
    /// 底栏「没生效」点了：到第一条。
    func selectConflict() {
        guard let row = list?.front.first(where: { $0.kind == .conflict })?.rows.first else { return }
        selection = row.id
        showSelection()
    }

    /// 键盘能停的一行。`column` 连说明占的一起数。
    private struct Stop { var id: MapRow.ID, column: Int, middle: CGFloat }
    /// 从上到下、从左到右。查找时只有命中的。
    private var stops: [Stop] {
        layout.columns.enumerated().flatMap { index, column in
            column.items.compactMap { item in
                guard case .row(let id) = item.kind, rows[id]?.isSelectable == true, hits?.contains(id) != false else { return nil }
                return Stop(id: id, column: index + layout.reserved, middle: item.y + item.height / 2)
            }
        }
    }
    /// ↑↓：一栏到头接相邻的一栏。
    func move(_ step: Int) {
        let stops = stops
        guard let index = stops.firstIndex(where: { $0.id == selection }) else { return selectFirst(of: stops) }
        selection = stops[min(max(index + step, 0), stops.count - 1)].id
        showSelection()
    }
    /// ←→：旁边一栏同样高的地方。旁边没有能停的就再过去一栏。
    func moveAcross(_ step: Int) {
        let stops = stops
        guard let now = stops.first(where: { $0.id == selection }) else { return selectFirst(of: stops) }
        let beyond = stops.filter { step > 0 ? $0.column > now.column : $0.column < now.column }
        guard let column = step > 0 ? beyond.first?.column : beyond.last?.column else { return }
        selection = beyond.filter { $0.column == column }.min { abs($0.middle - now.middle) < abs($1.middle - now.middle) }?.id
        showSelection()
    }
    /// 还没选中时从眼前的第一行开始。
    private func selectFirst(of stops: [Stop]) {
        selection = (stops.first { isInView($0.column) } ?? stops.first)?.id
        showSelection()
    }
    private func showSelection() { if let stop = stops.first(where: { $0.id == selection }) { show(stop.column) } }

    // MARK: 大小与滚动。停下来时总在整栏上。

    /// 一屏看得到几栏，连说明占的。
    private var shown: Int { layout.reserved + layout.visibleColumns }
    private var furthest: Int { layout.columns.count - layout.visibleColumns }
    var tableWidth: CGFloat { CGFloat(shown) * layout.tier.columnWidth }
    var size: CGSize {
        stage == .sheet ? CGSize(width: tableWidth + SheetLayout.padding * 2, height: layout.height + SheetLayout.padding * 2 + SheetLayout.footer) : CGSize(width: 420, height: 150)
    }
    /// 表往左挪了多远。
    var offset: CGFloat { min(max(0, CGFloat(first) * layout.tier.columnWidth + drag), CGFloat(furthest) * layout.tier.columnWidth) }

    private func isInView(_ column: Int) -> Bool { column >= first && column < first + shown }
    private func show(_ column: Int) {
        if column < first { first = column } else if column >= first + shown { first = column - shown + 1 }
    }
    func scroll(by columns: Int) { drag = 0; first = min(max(0, first + columns), furthest) }
    func showMore() { scroll(by: shown) }
    func pull(by distance: CGFloat) { drag = offset + distance - CGFloat(first) * layout.tier.columnWidth }
    /// 松手：照惯性还会走多远，停到最近的整栏。
    func settle(carrying distance: CGFloat = 0) {
        let target = ((offset + distance) / layout.tier.columnWidth).rounded()
        scroll(by: Int(target) - first)
    }
}

extension KeyEntry {
    /// 没在生效的 Popdo 全局键，按了到不了它。
    fileprivate var isAsleep: Bool {
        guard case .own = source else { return false }
        return trouble != nil && trouble != .maybeSystem
    }
}
