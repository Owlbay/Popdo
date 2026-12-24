import AppKit
import Contracts
import Observation

/// 宿主自己的搜索来源（命令、功能、交入）。组件的来源写在清单 `sources` 里，由面板经命令中心问，不走这里。
@MainActor protocol SearchSource: AnyObject {
    var descriptor: SearchSourceDescriptor { get }
    /// `update` 可以当场调用，也可以稍后、分批调用，每次给出这个来源目前的全部结果。空输入也会问。
    /// 返回值供面板收起或换词时取消；已经发出的迟到结果由 `SearchModel` 丢弃。
    /// - Parameter target: 面板打开前的前台窗口，给 `usesTarget` 的动作带上。
    func search(_ request: SearchRequest, target: ScreenTarget?, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>?
}

/// 目标窗口所属的应用，显示在输入行右侧。
struct TargetApp { let name: String, icon: NSImage? }

/// 搜索面板的全部状态与规则，不涉及窗口（HST-02 至 HST-05）。
@MainActor @Observable final class SearchModel {
    struct RowID: Hashable { let source: String, item: String }
    struct Row: Identifiable {
        let id: RowID, item: SearchResult
        /// 非 nil 时回车不执行，并显示这句原因。
        var unavailable: String?
        /// 列表里有同名的，要写出归属才分得清。
        var isAmbiguous = false
        /// 图标和灰色都不会念，名称以外的都在这里。
        var spokenDetail: String {
            let accessories = item.accessories.map { switch $0 { case .text(let text), .symbol(_, let text), .button(let text), .tag(let text): text } }
            return ([unavailable, item.subtitle, "来源 \(item.origin)"].compactMap(\.self) + item.details.map { "\($0.label) \($0.value)" } + accessories).joined(separator: "，")
        }
    }
    enum Phase: Equatable { case loading, finished, failed(ActionError) }
    /// 列表末尾的一条提示：来源查失败了，或来源自己要说的话。
    struct Strip: Identifiable {
        enum Button { case retry, action(SearchResult.Action) }
        let id: String, source: SearchSourceDescriptor, symbol: String
        /// 失败时是 nil，由界面按原因写。
        let text: String?, error: ActionError?, button: Button?
    }

    private(set) var query = ""
    private(set) var tokens: [SearchToken] = []
    private(set) var rows: [Row] = []
    private(set) var selection: RowID?
    /// ⌘K 展开的动作层里选中的动作；nil 即没有展开。`index` 是它最近所在的位置，动作失效后从这里继续移动。
    private var action: (id: String, index: Int)?
    private(set) var phases: [String: Phase] = [:]
    /// 宿主来源加已开启组件的来源，按 `order` 排好。
    private(set) var sources: [SearchSourceDescriptor] = []
    /// 各来源最近一批的全部内容。
    private var batches: [String: SearchBatch] = [:]
    /// 选中时从结果里不见、因而留在原位的行。只要没确定失效，移开后也留着，↑ ↓ 才回得去；换词时清空。
    @ObservationIgnored private var kept: Set<RowID> = []
    private var isPreviewing = false
    private var app: TargetApp?

    /// 结果、选中行或动作层变了。面板当场据此改高，等 SwiftUI 通知会慢一帧。
    @ObservationIgnored var onChange: () -> Void = {}
    /// 可见行的图标与选中行的缩略图，收起时清空。
    let images: SearchImages
    private let center: any CommandCenter, host: [any SearchSource]
    @ObservationIgnored private var session: UUID?
    @ObservationIgnored private var target: ScreenTarget?
    /// 每问一次换一个编号；与来源名下记着的不同的结果一律不收。
    @ObservationIgnored private var lastAsk = 0
    @ObservationIgnored private var asks: [String: Int] = [:]
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    /// 正在挨个问来源：当场答的先攒着，问完一起排、一起改高。首次创建实例会当场发一次 `center.changes`，也记到问完再理。
    @ObservationIgnored private var isAsking = false
    @ObservationIgnored private var isOutdated = false

    init(center: any CommandCenter, sources: [any SearchSource], images: SearchImages = SearchImages()) {
        self.center = center; host = sources; self.images = images
        self.sources = listed()
    }

    /// 比任何匹配都靠后，留给刚粘贴的文字能做的事：普通结果在前，它们垫底。
    static let lastLevel = 5

    // MARK: 给界面看的

    /// 画板 BaseSearchEmpty：组件的来源在前，宿主的在后。没有名字的来源不提。
    var placeholder: String {
        let own = Set(host.map(\.descriptor.id)), titles = (sources.filter { !own.contains($0.id) } + sources.filter { own.contains($0.id) }).map(\.title).filter { !$0.isEmpty }
        return titles.isEmpty ? "搜索" : titles.joined(separator: "、")
    }
    var selected: Row? { rows.first { $0.id == selection } }
    var isActionsOpen: Bool { action != nil }
    /// 选中的动作现在排第几。没有展开，或刷新后已没有这个动作时为 nil。
    var actionIndex: Int? { action.flatMap { action in selected?.item.actions.firstIndex { $0.id == action.id } } }
    /// 回车不可用的原因，显示在底栏。
    var unavailable: String? { selected.flatMap { $0.unavailable ?? (isActionsOpen && actionIndex == nil ? "这个动作已失效，请重新选择" : nil) } }
    var isLoading: Bool { phases.values.contains(.loading) }
    /// 第一批结果还没到，此时没有东西可显示。
    var isWaiting: Bool { rows.isEmpty && strips.isEmpty && isLoading }
    /// 底栏左侧：失效原因，来源自己给的状态，或还在查的来源。
    var status: String? {
        if let unavailable { return unavailable }
        if isWaiting { return nil }
        let loading = sources.filter { phases[$0.id] == .loading && batches[$0.id]?.status == nil }.map(\.title)
        let texts = sources.compactMap { batches[$0.id]?.status } + (loading.isEmpty ? [] : ["正在查\(loading.joined(separator: "、"))"])
        return texts.isEmpty ? nil : texts.joined(separator: "，")
    }
    var hasMoreActions: Bool { selected.map { $0.unavailable == nil && $0.item.actions.count > 1 } ?? false }
    /// 全部来源都查完、没有失败，也没有来源要说明什么，才能说「没有结果」。
    var isEmptyResult: Bool { rows.isEmpty && strips.isEmpty && !phases.isEmpty && phases.values.allSatisfy { $0 == .finished } }
    /// 没有结果时的按钮。空的就由界面给「清除输入」。
    var emptyActions: [SearchResult.Action] { sources.lazy.compactMap { self.batches[$0.id]?.emptyActions }.first { !$0.isEmpty } ?? [] }
    var strips: [Strip] {
        sources.flatMap { source -> [Strip] in
            let failure: [Strip] = if case .failed(let error) = phases[source.id] { [Strip(id: source.id, source: source, symbol: "exclamationmark.triangle", text: nil, error: error, button: .retry)] } else { [] }
            return failure + (batches[source.id]?.notices ?? []).map {
                Strip(id: "\(source.id)/\($0.id)", source: source, symbol: $0.symbol, text: $0.text, error: nil, button: $0.button.map(Strip.Button.action))
            }
        }
    }
    /// 输入行右侧的开关，连同它属于哪个来源。
    var controls: [(source: String, control: SearchControl)] { sources.flatMap { source in (batches[source.id]?.controls ?? []).map { (source.id, $0) } } }
    /// 回车会作用到哪个应用的窗口。选中的命令用不到目标时不显示。
    var targetApp: TargetApp? {
        guard let app, let selection, selection.source == CommandSource.id, center.catalog.action(ActionID(rawValue: selection.item))?.usesTarget == true else { return nil }
        return app
    }
    /// Quick Look 正在看的文件，跟着选中行走。
    var quickLook: URL? { isPreviewing ? selected?.item.quickLook : nil }

    // MARK: 查询

    /// - Parameter target: 面板打开前的前台窗口。
    func open(target: ScreenTarget? = nil, app: TargetApp? = nil) {
        session = UUID(); self.target = target; self.app = app
        sources = listed()   // 收起期间不听变化，清单可能已经旧了
        search("", [])
    }
    /// - Parameter isComposing: 输入法还在组词。组着的字照常查，但不从里面提条件。
    func type(_ text: String, isComposing: Bool = false) {
        if !isComposing, let lifted = lift(text) { search(lifted.rest, tokens + lifted.tokens) } else if text != query { search(text, tokens) }
    }
    private func lift(_ text: String) -> (tokens: [SearchToken], rest: String)? {
        var found: [SearchToken] = [], rest = text
        for source in sources where source.understandsTokens {
            if let lifted = center.liftSearch(source.id, rest), !lifted.tokens.isEmpty { found += lifted.tokens; rest = lifted.rest }
        }
        return found.isEmpty ? nil : (found, rest)
    }
    func remove(_ token: SearchToken) { search(query, tokens.filter { $0.id != token.id }) }
    /// 光标在最前面时退格：去掉末位的标签。没有标签时返回 false。
    func removeLastToken() -> Bool {
        guard let last = tokens.last else { return false }
        remove(last)
        return true
    }
    /// 清除输入，连同标签。
    func clear() { search("", []) }
    /// 照条目动作给的改写。原样写回来的（「重试」）只是重查，选中的对象不换。
    func rewrite(_ text: String, _ tokens: [SearchToken]) {
        guard text == query, tokens == self.tokens else { return search(text, tokens) }
        action = nil
        ask(sources)
    }
    /// 可用动作或来源变了：宿主的来源原词重查，已选中的对象不换。组件的来源只管多了少了，不因为别处的变化重问。
    func refresh() {
        guard !isAsking else { isOutdated = true; return }
        let old = Set(sources.map(\.id)), own = Set(host.map(\.descriptor.id))
        sources = listed()
        old.subtracting(sources.map(\.id)).forEach(forget)
        ask(sources.filter { own.contains($0.id) || !old.contains($0.id) })
    }
    /// 不收起面板的动作做完了：重查。选中的那一行因此没有了（「去开启」由命令接手），就从头选，不停在失效的行上。
    func settle() {
        guard session != nil else { return }
        action = nil
        refresh()
        if let selected, selected.unavailable != nil, selected.item.unavailable == nil { search(query, tokens) }
    }
    func close() {
        asks.keys.forEach(forget)
        query = ""; tokens = []; rows = []; batches = [:]; kept = []; phases = [:]; selection = nil; action = nil; isPreviewing = false
        app = nil; target = nil
        images.clear()
        if let session { center.searchEnded(session) }
        session = nil
    }
    private func search(_ text: String, _ tokens: [SearchToken]) {
        query = text; self.tokens = tokens; batches = [:]; kept = []; rows = []; selection = nil; action = nil; isPreviewing = false
        ask(sources)
    }
    private func listed() -> [SearchSourceDescriptor] {
        let own = host.map(\.descriptor), ids = Set(own.map(\.id))
        let all = own + center.searchSources.map(\.source).filter { !ids.contains($0.id) }
        return all.enumerated().sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }.map(\.element)
    }
    private func forget(_ source: String) {
        tasks.removeValue(forKey: source)?.cancel()
        asks[source] = nil; phases[source] = nil; batches[source] = nil
    }

    private func ask(_ asked: [SearchSourceDescriptor]) {
        isAsking = true
        asked.forEach { phases[$0.id] = .loading }
        asked.forEach(ask)
        isAsking = false
        rebuild()
        if isOutdated { isOutdated = false; refresh() }
    }
    private func ask(_ source: SearchSourceDescriptor) {
        lastAsk += 1
        let id = source.id, ask = lastAsk, own = host.first { $0.descriptor.id == id }
        tasks.removeValue(forKey: id)?.cancel()
        asks[id] = ask
        // 不认标签的来源答不了带标签的问题，留着它的结果就是上一个范围的残留（FIL-03）。
        let isOutOfScope = !tokens.isEmpty && !source.understandsTokens
        // 空输入只列宿主的，不为它创建组件（APP-03）。
        let isBlank = own == nil && tokens.isEmpty && query.allSatisfy(\.isWhitespace)
        if isOutOfScope || isBlank { return accept(SearchBatch(items: [], isFinal: true), from: id) }
        let request = SearchRequest(session: session ?? UUID(), text: query, tokens: tokens)
        let update: @MainActor (SearchBatch) -> Void = { [weak self] batch in if let self, asks[id] == ask { accept(batch, from: id) } }
        let task = if let own { own.search(request, target: target, update: update) } else { center.search(id, request, update: update) }
        if asks[id] == ask { tasks[id] = task } else { task?.cancel() }
    }
    /// 只重查这一个来源，其他来源的结果不动。
    private func askAgain(_ id: String) { ask(sources.filter { $0.id == id }) }
    func retry(_ id: String) { if case .failed = phases[id] { askAgain(id) } }
    /// 来源改完自己的状态，原词重查它。
    func toggle(_ control: SearchControl, of source: String) { control.toggle(); askAgain(source) }

    private func accept(_ batch: SearchBatch, from source: String) {
        var batch = batch
        // 失败的那一批可能什么也没带（实例没建起来），已经到手的结果留着。
        if batch.failure != nil, batch.items.isEmpty, let old = batches[source] { batch.items = old.items; batch.unlisted = old.unlisted }
        batches[source] = batch
        phases[source] = batch.failure.map(Phase.failed) ?? (batch.isFinal ? .finished : .loading)
        if !isAsking { rebuild() }
    }

    private func rebuild() {
        defer {
            let counts = Dictionary(grouping: rows, by: \.item.title).mapValues(\.count)
            for index in rows.indices { rows[index].isAmbiguous = counts[rows[index].item.title]! > 1 }
            if quickLook == nil { isPreviewing = false }
            onChange()
        }
        let previous = rows
        var seen: Set<RowID> = []
        let found = sources.flatMap { source in
            (batches[source.id]?.items ?? []).map { Row(id: RowID(source: source.id, item: $0.id), item: $0, unavailable: $0.unavailable) }
        }.filter { seen.insert($0.id).inserted }
        // 先按级别；同级按来源的次序，再按来源自己给的次序，两样都已经排在 `found` 里。
        rows = found.enumerated().sorted { ($0.element.item.level, $0.offset) < ($1.element.item.level, $1.offset) }.map(\.element)

        // 动作层保持展开：收起会让回车落到默认动作上，那不是用户选的那个（HST-04）。
        if let index = actionIndex { action?.index = index }
        // 默认选中只定这一次。之后更靠前的结果晚到，也不抢（APP-03）。
        // 垫底的几行要等都查完才轮得到：普通结果随后就到，回车不能先落到「作为原文翻译」上。
        guard let selection else { self.selection = (rows.first { $0.item.level < Self.lastLevel } ?? (isLoading ? nil : rows.first))?.id; return }
        var dropped = 0
        for (index, var lost) in previous.enumerated() where !seen.contains(lost.id) {
            let id = lost.id, isLoading = phases[id.source] == .loading
            // 只是被晚到的挤到后面、没列出来的不算不见，回车照样执行它（APP-03）。
            let isUnlisted = batches[id.source]?.unlisted.contains(id.item) == true
            if id == selection { kept.insert(id) }
            guard id == selection || kept.contains(id) && (isUnlisted || isLoading) else {
                if kept.remove(id) != nil { dropped += 1 }   // 撤掉的不再占位置，后面的跟着上移
                continue
            }
            // 选中的对象不见了：留在原位并禁用，不能让回车落到顶上来的另一个对象（HST-04）。
            lost.unavailable = isUnlisted ? lost.item.unavailable : isLoading ? "正在重新确认" : "已失效，请重新选择"
            rows.insert(lost, at: min(index - dropped, rows.count))
        }
    }

    // MARK: 键盘

    func move(_ step: Int) {
        if let action {
            guard let actions = selected?.item.actions, !actions.isEmpty else { return }
            // 失效的动作已不占位置，它后面的一个正好顶到原位。
            let target = actionIndex.map { $0 + step } ?? (step > 0 ? action.index + step - 1 : action.index + step)
            let index = min(max(target, 0), actions.count - 1)
            self.action = (actions[index].id, index)
            onChange()   // 离开失效的动作后，底栏的原因就没有了
        } else if let index = rows.firstIndex(where: { $0.id == selection }) {
            select(rows[min(max(index + step, 0), rows.count - 1)].id)
        // 只有垫底的几行、别的还在查：不替用户选，但他自己可以选。
        } else if selection == nil, let row = step > 0 ? rows.first : rows.last { select(row.id) }
    }
    func select(_ id: RowID) {
        guard rows.contains(where: { $0.id == id }) else { return }
        guard id != selection else { closeActions(); return }   // 点已选中的那行也收起动作层
        selection = id; action = nil
        rebuild()   // 离开已失效的那一行后，它就不必再留着
    }
    func selectAction(_ id: String) {
        action = (id, selected?.item.actions.firstIndex { $0.id == id } ?? 0)
        onChange()
    }
    func toggleActions() {
        defer { onChange() }
        guard action == nil, let selected, selected.unavailable == nil, let first = selected.item.actions.first else { action = nil; return }
        action = (first.id, 0)
    }
    func closeActions() {
        guard action != nil else { return }
        action = nil
        onChange()
    }
    /// 开关 Quick Look。选中的没有可看的文件时返回 false。
    @discardableResult func togglePreview() -> Bool {
        guard selected?.item.quickLook != nil else { return false }
        isPreviewing.toggle()
        onChange()
        return true
    }
    /// 返回上一层：先收 Quick Look，再收动作层。已在最外层时返回 false，由面板收起。
    func back() -> Bool {
        if isPreviewing { return togglePreview() }
        guard isActionsOpen else { return false }
        closeActions()
        return true
    }
    /// 回车会执行的动作。没有选中，或对象、动作已失效时为 nil。
    var pending: SearchResult.Action? {
        guard let selected, unavailable == nil else { return nil }
        return actionIndex.map { selected.item.actions[$0] } ?? selected.item.actions.first
    }
    /// 选中的条目上，这个按键对应的动作。不带 ⌘⌥⌃ 的键平时是在打字，只有动作层展开时才算（规格 9：空格）。
    func action(for key: KeyCombo) -> SearchResult.Action? {
        guard isActionsOpen || !key.modifiers.isDisjoint(with: [.command, .option, .control]), !Self.ownKeys.contains(key), let selected, selected.unavailable == nil else { return nil }
        return selected.item.actions.first { $0.key == key }
    }
    /// 执行、返回、上下选择由面板自己用，条目写了也不算。
    private static let ownKeys: Set<KeyCombo> = [KeyCombo(36), KeyCombo(53), KeyCombo(125), KeyCombo(126)]
}
