import AppKit
import AppWords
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

extension SearchCategory {
    /// 组名。
    var title: String { switch self { case .commands: tr("命令"); case .apps: tr("应用"); case .folders: tr("文件夹"); case .files: tr("文件") } }
    fileprivate var allTitle: String { switch self { case .commands: tr("全部命令"); case .apps: tr("全部应用"); case .folders: tr("全部文件夹"); case .files: tr("全部文件") } }
}

/// 旁白一口气念的几样，如「标题，来源，日期」。中文一直是逗号到底，系统的列表会写成「甲、乙和丙」。
func spoken(_ parts: [String], locale: Locale = Words.locale) -> String {
    guard Language(identifier: locale.identifier) != .zhHans else { return parts.joined(separator: "，") }   // 不译：只在中文里用
    // 有的一项是整句，英文带句号，后面不能再跟逗号。
    let parts = parts.enumerated().map { index, part in index + 1 < parts.count && part.hasSuffix(".") ? String(part.dropLast()) : part }
    return parts.formatted(.list(type: .and, width: .narrow).locale(locale))
}

/// 搜索面板的全部状态与规则，不涉及窗口（HST-02 至 HST-05）。
@MainActor @Observable final class SearchModel {
    struct RowID: Hashable { let source: String, item: String }
    struct Row: Identifiable {
        let id: RowID
        fileprivate(set) var item: SearchResult
        /// 归哪一组；nil 不归类，排在最后。
        let category: SearchCategory?
        /// 非 nil 时是组末的「全部文件 200+」，执行它就只看那一类。
        var total: SearchCount?
        /// 结果里没有它了，只是留着位置。
        fileprivate var isHeld = false
        /// 非 nil 时回车不执行，并显示这句原因。
        var unavailable: String?
        /// 回车在它上面有事可做。
        fileprivate var canRun: Bool { unavailable == nil && (total != nil || !item.actions.isEmpty) }
        /// 刚在这里处理过（移走、改名），不能再执行。
        fileprivate(set) var isDone = false
        /// 盖上「变灰原因」「已处理」之前来源给的那份，撤销时换回去。
        fileprivate var original: SearchResult?
        /// 复核时发现它不在了。
        fileprivate var isGone = false
        /// 不在了的固定的，仍能取消固定。
        var leftover: [SearchResult.Action] { isGone && item.pinnedAt != nil ? item.actions.filter { $0.id == SearchModel.unpin } : [] }
        /// 更多动作里能做的。
        var offered: [SearchResult.Action] { unavailable == nil ? total == nil ? item.actions : [] : leftover }
        /// 看图标认得出是文件夹，看组名知道是猜的，念的时候要说。
        var kind: String? { item.isGuess ? tr(key: .init("guess.one", defaultValue: "可能是", comment: "旁白：这一条是猜的，不是正好对上的")) : category == .folders && total == nil ? tr(key: .init("kind.folder", defaultValue: "文件夹", comment: "旁白：这一条是文件夹")) : nil }
        /// 对应磁盘上的哪一个。悬停时写出完整路径。
        var file: URL? { item.dragFile ?? item.quickLook ?? { if case .file(let file) = item.icon { file } else { nil } }() }
        /// 算式的结果：放在最前面，画得比别的行大。
        var isAnswer: Bool { id.source == MathSource.id }
        /// 「打开网址」那一行：排在应用与命令后面。
        var isSite: Bool { id.source == WebSource.id }
        /// 来源说了要排在文件夹与文件前面的，自成一组，不写组名。
        fileprivate(set) var leadsFiles = false
        /// 列表里有同名的，要写出归属才分得清。
        var isAmbiguous = false
        /// 图标和灰色都不会念，名称以外的都在这里。
        var spokenDetail: String {
            if total != nil { return item.origin }
            let accessories = item.accessories.map { switch $0 { case .text(let text), .symbol(_, let text), .button(let text), .tag(let text): text } }
            // 「固定」一组里不画图钉。画了的看图标认：那句话是来源写的，字可能不一样。
            let isDrawn = item.accessories.contains { if case .symbol("pin.fill", _) = $0 { true } else { false } }
            let pinned = item.pinnedAt != nil && !isDrawn ? [tr("已固定")] : []
            return spoken([isDone ? nil : unavailable, kind, item.subtitle, tr("来源 \(item.origin)")].compactMap(\.self) + item.details.map { "\($0.label) \($0.value)" } + accessories + pinned + (item.isRemote ? [tr("还在云端")] : []))
        }
    }
    /// 动作层里的一页：最底下是选中行的动作，或「筛选」里的几项；往里是「打开方式」、改名、确认。
    struct Page {
        struct Ask { let text: String, isDestructive: Bool, run: () -> Void }
        enum Content {
            case actions, submenu([SearchResult.Action]), edit(SearchEdit, SearchResult.Action), ask(Ask)
            /// 输入行右侧的「筛选」展开的，记着是哪个来源的哪一个。
            case menu(source: String, control: String, [SearchResult.Action])
        }
        let title: String
        fileprivate(set) var content: Content
        /// 每展开一页换一个，面板据此知道换了一页、该把键盘放到哪里。
        fileprivate(set) var id = 0
        /// 筛选动作的字；改名时是新名称。
        fileprivate(set) var text = ""
        /// 新名称不能用的原因。改一个字就撤下。
        fileprivate(set) var problem: String?
        /// 选中的动作。`index` 是它最近所在的位置，动作失效后从这里继续移动。
        fileprivate var chosen: (id: String, index: Int)?
        /// 列着动作的那几页，能筛选、能上下选。
        var isMenu: Bool { switch content { case .actions, .submenu, .menu: true; case .edit, .ask: false } }
        fileprivate init(_ title: String = "", _ content: Content = .actions, text: String = "", first: SearchResult.Action? = nil) {
            self.title = title.withoutEllipsis; self.content = content; self.text = text; chosen = first.map { ($0.id, 0) }
        }
    }
    enum Phase: Equatable { case loading, finished, failed(ActionError) }
    /// 一条提示：来源查失败了，或来源自己要说的话。
    struct Strip: Identifiable {
        enum Button { case retry, action(SearchResult.Action) }
        let id: String, source: SearchSourceDescriptor, symbol: String
        /// 失败时是 nil，由界面按原因写。
        let text: String?, error: ActionError?, button: Button?
        /// 放在哪一组；nil 在列表末尾。
        var category: SearchCategory?
        var options: [SearchControl] = [], moreButtons: [SearchResult.Action] = []
        /// 只是一行小字（`missNotice`）：不算结果，回车也不会自己落到它的按钮上。
        var isQuiet = false
        /// 画成一张卡，不是一条。
        var isCard: Bool { !options.isEmpty || !moreButtons.isEmpty }
        /// 卡里的按钮从左到右：`button` 在最右，其余依次往左；多于一个时最后那个单独靠左。
        var ordered: (left: SearchResult.Action?, right: [SearchResult.Action]) {
            let left = moreButtons.count > 1 ? moreButtons.last : nil, main: [SearchResult.Action] = if case .action(let action) = button { [action] } else { [] }
            return (left, moreButtons.prefix(left == nil ? 1 : moreButtons.count - 1).reversed() + main)
        }
        /// 没有别的可选时回车按的那个：`button`，没有才是后面的第一个。
        var main: Stop? { switch button { case .retry: .button(id, ""); case .action(let action): .button(id, action.id); case nil: moreButtons.first.map { .button(id, $0.id) } } }
        var stops: [Stop] {
            guard isCard else { return main.map { [$0] } ?? [] }
            return options.map { .option(id, $0.id) } + ([ordered.left].compactMap(\.self) + ordered.right).map { .button(id, $0.id) }
        }
    }
    /// ↑ ↓ 停得住的一处。按钮前一个参数是哪一条提示，nil 是「没有结果」下面的；编号空着的是「重试」「清除输入」。
    enum Stop: Hashable {
        case row(RowID), option(String, String), button(String?, String)
        var strip: String? { switch self { case .row: nil; case .option(let strip, _): strip; case .button(let strip, _): strip } }
    }
    enum Button {
        case retry(SearchSourceDescriptor), clear, action(SearchResult.Action)
        var title: String { switch self { case .retry(let source): tr("重试\(source.title)"); case .clear: tr("清除输入"); case .action(let action): action.title } }
    }
    /// 换到别的范围之前的搜索，Esc 原样回到这里。`tag` 是换上的那个目录标签，如「选目录」；进了文件夹的没有。
    private struct Origin { let query: String, tokens: [SearchToken], mode: SearchMode, zoom: Zoom?, selection: RowID?; var tag: SearchToken? }
    /// 从「全部文件 200+」进来、没有对应的模式可换时，临时只看这一类。其余是进来之前的搜索，Esc 回到那里。
    struct Zoom: Equatable { let category: SearchCategory; fileprivate let query: String, tokens: [SearchToken], selection: RowID? }
    /// 首个模式刚打开时，同一个来源要问两次：先照「全部」问要固定的与选目录卡，再问它自己那几类的空白内容。
    private enum Part { case greeting, own }
    /// 退回来以后该选中谁。
    private enum Wanted {
        /// `file` 按这一层里的名称认：固定的行号不是路径，进到它那一层以后行号换了；盘换了挂载点，路径也换了。
        case row(RowID), folder(SearchToken), file(source: String, name: String)
        var source: String { switch self { case .row(let id): id.source; case .folder(let place): place.source; case .file(let source, _): source } }
        func matches(_ row: Row) -> Bool {
            switch self {
            case .row(let id): row.id == id
            case .folder(let place): row.item.enter?.isSamePlace(as: place) == true
            case .file(let source, let name): row.id.source == source && !row.item.isDeeper && row.item.quickLook?.lastPathComponent == name
            }
        }
    }
    /// 面板自己写在行上的。与结果分开记，每次重排都盖上去：下一批可能还照旧列着它，也可能已经没有了。换词才清。
    private enum Mark { case gone(String), done }
    /// 正在改动磁盘。
    private struct Work { let id: Int, title: String, task: Task<Void, Never>; var isShown = false, isCancelled = false }
    /// 改动的结果，写在底栏，下次输入时撤下。
    private struct Outcome { let text: String; var row: RowID?, undo: (@MainActor @Sendable () async throws(ActionError) -> Void)? }
    private struct Group { let category: SearchCategory?; var rows: [Row] = [], strips: [Strip] = [], total: SearchCount?, isLead = false, isPinned = false, isGuess = false, leadsFiles = false }
    /// 列表从上到下的每一块。面板按它算高度，视图照它画，两边因此一致。
    struct Block: Identifiable {
        enum Content { case row(Row), strip(Strip) }
        enum ID: Hashable { case row(RowID), strip(String) }
        let content: Content
        /// 画在它上面的组名，与它是一块：滚到一组的第一行时组名也露出来。
        var title: SearchCategory?
        /// 是「固定」一组的第一行。
        var isFirstPinned = false
        /// 是「可能是」一组的第一行。
        var isFirstGuess = false
        /// 画出来的组名。
        var heading: String? { isFirstPinned ? tr(key: .init("group.pinned", defaultValue: "固定", comment: "搜索面板刚打开时，固定的那一组的组名")) : isFirstGuess ? tr("可能是") : title?.title }
        /// 它上面是这一层，从它开始是更深处的，中间一道分界。
        var isFirstDeeper = false
        /// 刚打开时放在最上面的卡，下面隔开一点才是别的。
        var isLead = false
        var id: ID { switch content { case .row(let row): .row(row.id); case .strip(let strip): .strip(strip.id) } }
    }

    private(set) var query = ""
    private(set) var tokens: [SearchToken] = []
    /// 停在哪个模式。换词不丢，进文件夹时记着，收起才回到首个模式。
    private(set) var mode: SearchMode
    private(set) var zoom: Zoom?
    /// 打开面板时读的那一份，开着时不变。
    private var choice: SearchModeChoice
    private var groups: [Group] = []
    /// 各组的行首尾相接，↑ ↓ 照它走。
    private(set) var rows: [Row] = []
    private(set) var selection: RowID? { didSet { if selection != oldValue { couldRun = false }; if let selection { visited.insert(selection); wanted = nil; stop = nil } } }
    /// 选中的这一行，选中期间有过能执行的时候。
    @ObservationIgnored private var couldRun = false
    /// 停在按钮或勾选项上，这时没有选中的行。`index` 是它最近所在的位置，撤下以后从这里继续移动；`press`：按过了，撤下是应该的。
    private var stop: (id: Stop, index: Int, press: Press?)?
    /// 按下的动作还在做，或已经做完、等来源再答一次。
    private enum Press { case running, done }
    /// 进文件夹、换上「选目录」这类标签之前的搜索。往里走几层都不变；在文件夹里「换个目录…」时才有两处。
    @ObservationIgnored private var origins: [Origin] = []
    /// 从外面交来、只看它一个的标签，收起才清。来源自己写的，这里只比是不是同一个。
    private var named: [SearchToken] = []
    /// 面板是为交来的文件才打开的，没有原来的搜索可回。打开那一刻记下。
    @ObservationIgnored private var isBrief = false
    /// 那一行一到就展开动作列表。展开过，或用户先动了手，就不再等。
    @ObservationIgnored private var isExpecting = false
    /// 等它的来源答完还没有这一行，才照常选第一项。
    @ObservationIgnored private var wanted: Wanted?
    /// 现在这个位置换成真实路径以前的标签。来源在那之前给的动作带的还是它们。
    @ObservationIgnored private var aliases: [SearchToken] = []
    /// 现在这个文件夹列出过，或读失败过。
    @ObservationIgnored private var hasListed = false
    /// 按住 ⌘ 时各行的数字，按下那一刻定的，松开前不变。
    private var numbers: [RowID: Int] = [:]
    @ObservationIgnored private var isNumbering = false
    /// ⌘K 展开的动作层，最后一页在最上面；空的即没有展开。
    private var pages: [Page] = []
    @ObservationIgnored private var marks: [RowID: Mark] = [:]
    /// 动手前在等的一件事：复核、取下一层、查新名称。`isPreview`：只是预览要看，真要执行时让开。
    @ObservationIgnored private var waiting: (id: Int, isPreview: Bool, task: Task<Void, Never>)?
    /// 等得久了，要转圈。
    private(set) var isSlow = false
    private var work: Work?
    private var outcome: Outcome?
    @ObservationIgnored private var lastID = 0
    /// 每换一次词、模式或位置加一。
    @ObservationIgnored private(set) var round = 0
    private(set) var phases: [String: Phase] = [:]
    /// 宿主来源加已开启组件的来源，按 `order` 排好。
    private(set) var sources: [SearchSourceDescriptor] = []
    /// 各来源最近一批的全部内容；问了两次的，两次的合在一起。
    private var batches: [String: SearchBatch] = [:]
    /// 合起来之前的，与现在问的是哪一次。
    @ObservationIgnored private var parts: [String: [Part: SearchBatch]] = [:]
    @ObservationIgnored private var asked: [String: Part] = [:]
    /// 选中过的行。只要没确定失效，被更像的挤到后面、挤出结果也一直列着，↑ ↓ 才回得去；换词、换模式时清空。
    @ObservationIgnored private var visited: Set<RowID> = []
    /// 分成几组画：组名、每组的上限都看它。
    private var isSplit = false
    /// 「全部固定」执行过，收起面板才恢复。
    @ObservationIgnored private var showsAllPinned = false
    /// 这一问全部来源都答完过。只有一组时，答完才去掉组名、展开；之后重查不再收回去。
    @ObservationIgnored private var isSettled = false
    /// Quick Look 正在看的那个，复核过才写在这里。换到别的行后，新的复核完之前仍是它。
    private var previewed: URL?
    private var app: TargetApp?

    /// 结果、选中行或动作层变了。面板当场据此改高，等 SwiftUI 通知会慢一帧。
    @ObservationIgnored var onChange: () -> Void = {}
    /// 改动做完时面板已经收起，换个办法说。为真的是没做成。
    @ObservationIgnored var tell: (SearchOutcome, Bool) -> Void = { _, _ in }
    /// 旁白念一句。
    @ObservationIgnored var say: (String) -> Void = { _ in }
    /// 可见行的图标与选中行的缩略图，收起时清空。
    let images: SearchImages
    private let center: any CommandCenter, host: [any SearchSource], settings: SearchModes
    @ObservationIgnored private var session: UUID?
    @ObservationIgnored private var target: ScreenTarget?
    /// 每问一次换一个编号；与来源名下记着的不同的结果一律不收。
    @ObservationIgnored private var lastAsk = 0
    @ObservationIgnored private var asks: [String: Int] = [:]
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    /// 正在挨个问来源：当场答的先攒着，问完一起排、一起改高。首次创建实例会当场发一次 `center.changes`，也记到问完再理。
    @ObservationIgnored private var isAsking = false
    @ObservationIgnored private var isOutdated = false

    init(center: any CommandCenter, sources: [any SearchSource], modes: SearchModes, images: SearchImages = SearchImages()) {
        self.center = center; self.images = images; settings = modes
        choice = modes.choice; mode = .all
        // 算数要复制，与交入用同一个剪贴板；没有交入的不加，不在这里另取用户真的那个。
        host = (sources.lazy.compactMap { $0 as? IntakeSource }.first?.model).map { intake in [MathSource { intake.board }] + sources } ?? sources
        self.sources = listed()
        mode = home
    }

    /// 比任何匹配都靠后，留给刚粘贴的文字能做的事：普通结果在前，它们垫底。
    static let lastLevel = 5
    /// 「全部」里每组至多几条。
    private static let limit = 4
    fileprivate nonisolated static let unpin = "unpin"
    /// 文件来源「添加目录…」的编号。
    private static let addFolder = "add"

    // MARK: 给界面看的

    var placeholder: String { isBrowsing ? "" : mode.placeholder }
    var selected: Row? { rows.first { $0.id == selection } }
    var isActionsOpen: Bool { !pages.isEmpty }
    /// 动作层现在的这一页。
    var page: Page? { pages.last }
    /// 展开着的是「筛选」：里面的动作改的是输入行，与选中哪一行无关。
    var openControl: (source: String, id: String)? { if case .menu(let source, let id, _)? = pages.first?.content { (source, id) } else { nil } }
    /// 这一页的全部动作，不看筛选。
    var allActions: [SearchResult.Action] {
        switch page?.content { case .actions: selected.map { $0.leftover.isEmpty ? $0.item.actions : $0.leftover } ?? []; case .submenu(let actions), .menu(_, _, let actions): actions; case .edit, .ask, nil: [] }
    }
    /// 这一页列着的动作：打了字就只列名称对得上的，次序不变。
    var actions: [SearchResult.Action] {
        guard isFiltering, let page else { return allActions }
        return allActions.filter { !CommandSearch.ranked([ActionDescriptor(id: "action", title: $0.title)], query: page.text).isEmpty }
    }
    var isFiltering: Bool { page.map { $0.isMenu && !$0.text.isEmpty } ?? false }
    /// 选中的动作现在排第几。没有展开，或刷新后已没有这个动作时为 nil。
    var actionIndex: Int? { page?.chosen.flatMap { chosen in actions.firstIndex { $0.id == chosen.id } } }
    /// 回车不可用的原因，显示在底栏。
    var unavailable: String? {
        if openControl != nil { return !isFiltering && actionIndex == nil ? Self.lostAction : nil }
        if let stop { return stop.press != nil || isLoading || stops.contains(stop.id) ? nil : Self.lostAction }
        return selected.flatMap { $0.unavailable ?? (page?.isMenu == true && !isFiltering && actionIndex == nil ? Self.lostAction : nil) }
    }
    private static let lostAction = tr("这个动作已失效，请重新选择")
    var isLoading: Bool { !loading.isEmpty }
    /// 刚打开时，组件的来源只是在后台看要不要请用户先做什么，不是在找东西：不转圈，也不写「正在查…」。
    /// 它自己的空白内容先照存着的列出来、再在后台核对的也不算；一样还没有的才算。
    private var loading: [SearchSourceDescriptor] { sources.filter { phases[$0.id] == .loading && !(isStart && $0.answersBlank && (asked[$0.id] == .greeting || parts[$0.id]?[.own] != nil)) } }
    /// 第一批结果还没到，此时没有东西可显示。
    var isWaiting: Bool { rows.isEmpty && strips.isEmpty && isLoading }
    /// 底栏左侧：正在做的改动，失效原因，改动的结果，来源自己给的状态，或还在查的来源。
    var status: String? {
        if let work, work.isShown { return work.title }
        if let unavailable, selected?.isDone != true || outcome == nil { return unavailable }
        if let outcome { return outcome.text }
        if isWaiting { return nil }
        let loading = loading.filter { batches[$0.id]?.status == nil }.map(\.title)
        let texts = sources.compactMap { batches[$0.id]?.status } + (loading.isEmpty ? [] : [tr("正在查\(Words.list(loading))")])
        return texts.isEmpty ? nil : texts.joined(separator: Words.language == .zhHans ? "，" : " · ")   // 不译：英文里每段是一句，逗号连不起来
    }
    /// 底栏那句话后面的按钮。
    enum StatusButton {
        case undo, cancel
        var title: String { switch self { case .undo: tr("撤销"); case .cancel: tr("取消") } }
    }
    var statusButton: StatusButton? {
        if let work, work.isShown { return .cancel }
        return outcome?.undo != nil && status == outcome?.text ? .undo : nil
    }
    var hasMoreActions: Bool { selected.map { $0.offered.count > 1 || !$0.leftover.isEmpty } ?? false }
    /// 选中的这一行，动作层里的能不能按。
    var canAct: Bool { selected.map { $0.unavailable == nil || !$0.leftover.isEmpty } ?? false }
    /// 底栏右侧写的按键。
    enum Hint { case enter, up, actions }
    /// 此刻用得上的几个，从左到右。动作层展开时 Tab 不起作用，不写。
    var hints: [Hint] {
        let step: Hint? = isActionsOpen ? nil : selected.flatMap { entrance(of: $0) != nil ? .enter : place?.trail?.isEmpty == false ? .up : nil }
        return [step, hasMoreActions ? .actions : nil].compactMap(\.self)
    }
    /// 列出来可以换的模式：开着、有来源答得了的，照用户的次序。一个也没有时只剩「全部」，它总有命令可答。
    var modes: [SearchMode] { modes(with: tokens) }
    private func modes(with tokens: [SearchToken]) -> [SearchMode] {
        let usable = choice.listed.filter { mode in choice.categories(of: mode).map { $0.contains { category in sources.contains { answers($0, category, tokens) } } } ?? true }
        return usable.isEmpty ? [.all] : usable
    }
    /// 首个模式：打开停在它，收起回到它。固定的、选目录卡、算式、网址、「搜网页」与交入的几行只在它这里有。
    private var home: SearchMode { modes(with: [])[0] }
    private var isHome: Bool { zoom == nil && mode == home }
    /// 临时只看的那一类还有来源答得了。
    private var canZoom: Bool { zoom.map { zoom in sources.contains { answers($0, zoom.category, tokens) } } ?? true }
    /// 没有位置可进的（选目录、筛选），换到排在最前、列文件或文件夹的模式。
    private func fileMode(with tokens: [SearchToken]) -> SearchMode { modes(with: tokens).first { $0 == .files || $0 == .folders } ?? .all }
    /// 带着标签时只有认标签的来源答得了。它们的应用是文件夹里的 `.app`，不在文件夹里就没有：那是应用来源的事。
    private func answers(_ source: SearchSourceDescriptor, _ category: SearchCategory, _ tokens: [SearchToken]) -> Bool {
        guard source.categories.contains(category), tokens.isEmpty || source.understandsTokens else { return false }
        return category != .apps || !source.understandsTokens || tokens.contains { $0.trail != nil }
    }
    /// 只有一个能用时没有可换的，在文件夹里、只看一个文件时也不能换，不画。
    var showsModes: Bool { !isBrowsing && !isNamed && modes.count > 1 }
    /// 现在列哪几类；nil 是四类都列：「全部」里，进了文件夹，或只看一个文件。正挑目录时列的是文件夹，「文件」没并进文件夹也要列出来。
    private var scope: Set<SearchCategory>? {
        if isBrowsing || isNamed { return nil }
        if let zoom { return [zoom.category] }
        return isChoosing && mode == .files ? [.folders, .files] : choice.categories(of: mode)
    }
    /// 换上了「选目录」这样的标签。
    private var isChoosing: Bool { origins.last?.tag.map { tag in tokens.contains(where: tag.isSamePlace) } ?? false }
    /// 正只看着从外面交来的一个文件。
    private var isNamed: Bool { tokens.contains(where: isNamed) }
    private func isNamed(_ token: SearchToken) -> Bool { named.contains(where: token.isSamePlace) }
    /// 不分组时那一组记在哪一类名下：文件夹并进「文件」的都算文件。
    private var lead: SearchCategory? { scope.flatMap { $0.count == 1 ? $0.first : .files } }
    private var isBlank: Bool { tokens.isEmpty && query.allSatisfy(\.isWhitespace) }
    /// 刚打开的样子：首个模式里还没写字。
    private var isStart: Bool { isBlank && isHome }
    /// 进了某个文件夹：列的是它里面的，不设上限。
    private var isBrowsing: Bool { place != nil }
    /// 所在的文件夹。总在标签的最前面。
    var place: SearchToken? { tokens.first { $0.trail != nil } }
    /// 位置以外的标签。
    var conditions: [SearchToken] { tokens.filter { $0.trail == nil } }
    /// 正在等这个文件夹第一次列出。系统可能正弹着授权窗，面板这时失去键盘不是用户走开了。
    var isListing: Bool { !hasListed && place.map { phases[$0.source] == .loading } ?? false }
    var blocks: [Block] {
        groups.flatMap { group -> [Block] in
            var blocks = group.rows.enumerated().map { index, row in
                Block(content: .row(row), isFirstDeeper: index > 0 && row.item.isDeeper && !group.rows[index - 1].item.isDeeper)
            } + group.strips.map { Block(content: .strip($0), isLead: group.isLead) }
            if isSplit, !blocks.isEmpty { blocks[0].title = group.category; blocks[0].isFirstPinned = group.isPinned }
            if group.isGuess { blocks[0].isFirstGuess = true }   // 只有这一组也要写，免得看成找到了
            return blocks
        }
    }
    /// ↑ ↓ 走过的每一处，照画面从上到下、从左到右。
    var stops: [Stop] {
        if isEmptyResult {
            let given = emptyActions.map { Stop.button(nil, $0.id) }, buttons = given.isEmpty && canClear ? [.button(nil, "")] : given
            guard let web = webButton else { return buttons }
            // 「搜网页」总在最后：回车归第一个，轮不到它。前面只留一个：个人文件夹没查时来源给了「添加目录…」，
            // 规格要它在，留它；否则留来源的第一个，没给就是「清除输入」。
            let add = Stop.button(nil, Self.addFolder)
            return [buttons.contains(add) ? add : buttons.first, .button(nil, web.id)].compactMap(\.self)
        }
        return blocks.flatMap { block -> [Stop] in switch block.content { case .row(let row): [.row(row.id)]; case .strip(let strip): strip.stops } }
    }
    /// 回车、空格归哪个按钮或勾选项；停在结果行上时没有。
    var focus: Stop? { openControl == nil ? stop?.id ?? fallback : nil }
    /// 是用户自己走到的，不是没有别的可选才轮到它。
    var isFocusChosen: Bool { stop != nil }
    /// 没有能执行的行，回车就归第一个按钮。都查完才算：结果随后就到时，不能先按下「开始」。
    /// 选中的行后来才失效的不算，回车不能落到用户没选的东西上（HST-04）。
    private var fallback: Stop? {
        guard !isLoading, !isActionsOpen, !couldRun, selected.map({ $0.item.unavailable != nil }) ?? true, !rows.contains(where: \.canRun) else { return nil }
        return isEmptyResult ? stops.first : blocks.lazy.compactMap { if case .strip(let strip) = $0.content, !strip.isQuiet { strip.main } else { nil } }.first
    }
    /// 这一处的按钮。撤下了的、是勾选项的为 nil。
    func button(at stop: Stop) -> Button? {
        guard case .button(let id, let action) = stop, stops.contains(stop) else { return nil }
        guard let id else { return (emptyActions + [webButton].compactMap(\.self)).first { $0.id == action }.map(Button.action) ?? .clear }
        guard let strip = strips.first(where: { $0.id == id }) else { return nil }
        if case .retry? = strip.button { return .retry(strip.source) }
        return (strip.ordered.right + [strip.ordered.left].compactMap(\.self)).first { $0.id == action }.map(Button.action)
    }
    /// 停着的勾选项，连同它属于哪个来源。
    var option: (source: String, control: SearchControl)? {
        guard case .option(let id, let option)? = focus, let strip = strips.first(where: { $0.id == id }) else { return nil }
        return strip.options.first { $0.id == option }.map { (strip.source.id, $0) }
    }
    /// 选中的是组末的「全部文件」：执行它就只看这一类。
    var opening: SearchCategory? { selected.flatMap { $0.total == nil ? nil : $0.category } }
    /// 行尾的 ⌘ 数字。动作层里它们不起作用，也就不画。
    func number(of row: RowID) -> Int? { isActionsOpen ? nil : numbers[row] }
    /// 全部来源都查完、没有失败，也没有来源要说明什么，才能说「没有结果」。
    var isEmptyResult: Bool { rows.isEmpty && strips.isEmpty && !phases.isEmpty && phases.values.allSatisfy { $0 == .finished } }
    /// 没有结果时写什么。第一行是标题，换行之后是小字。
    var emptyText: String { sources.lazy.compactMap { self.batches[$0.id]?.emptyText }.first ?? tr("没有结果") }
    /// 写了什么，「清除输入」才有用。
    var canClear: Bool { !query.isEmpty || !tokens.isEmpty }
    /// 没有结果时的按钮。空的就由界面给「清除输入」。
    var emptyActions: [SearchResult.Action] { sources.lazy.compactMap { self.batches[$0.id]?.emptyActions }.first { !$0.isEmpty } ?? [] }
    /// 「搜网页」：只在首个模式里、没有标签、全部答完、什么也没找到时给。
    private var webButton: SearchResult.Action? {
        guard isHome, tokens.isEmpty, isEmptyResult else { return nil }
        return host.lazy.compactMap { $0 as? WebSource }.first?.searchButton(for: query)
    }
    var strips: [Strip] {
        sources.flatMap { source -> [Strip] in
            let failure: [Strip] = if case .failed(let error) = phases[source.id] { [Strip(id: source.id, source: source, symbol: "exclamationmark.triangle", text: nil, error: error, button: .retry)] } else { [] }
            return failure + miss(source) + (batches[source.id]?.notices ?? []).map {
                Strip(id: "\(source.id)/\($0.id)", source: source, symbol: $0.symbol, text: $0.text, error: nil, button: $0.button.map(Strip.Button.action),
                      category: $0.category, options: $0.options, moreButtons: $0.moreButtons)
            }
        }
    }
    /// 它自己一条也没有、别的来源有，才画的那行小字。猜的、算出来的、网址都不算有：写这些不是在找文件。
    private func miss(_ source: SearchSourceDescriptor) -> [Strip] {
        guard let batch = batches[source.id], batch.items.isEmpty, let notice = batch.missNotice, batches.contains(where: { ![source.id, MathSource.id, WebSource.id].contains($0.key) && $0.value.items.contains { !$0.isGuess } }) else { return [] }
        return [Strip(id: "\(source.id)/\(notice.id)", source: source, symbol: notice.symbol, text: notice.text, error: nil, button: notice.button.map(Strip.Button.action), category: notice.category, isQuiet: true)]
    }
    /// 输入行右侧的开关，连同它属于哪个来源。
    var controls: [(source: String, control: SearchControl)] { sources.flatMap { source in (batches[source.id]?.controls ?? []).map { (source.id, $0) } } }
    /// 回车会作用到哪个应用的窗口。选中的命令用不到目标时不显示。
    var targetApp: TargetApp? {
        guard let app, let selection, selection.source == CommandSource.id, center.catalog.action(ActionID(rawValue: selection.item))?.usesTarget == true else { return nil }
        return app
    }
    /// Quick Look 正在看的文件，跟着选中行走。
    var quickLook: URL? { previewed }
    /// 选中的在哪一组；只有一组时不分，也就没有。
    var group: SearchCategory? { isSplit && !groups.contains { ($0.isPinned || $0.isGuess) && $0.rows.contains { $0.id == selection } } ? group(of: selected?.category) ?? groups.first { group in group.strips.contains { $0.id == focus?.strip } }?.category : nil }
    /// 结果到齐后旁白念的：「应用 2 项，文件夹 3 项，文件 200 多项」。
    var summary: String {
        if isStart { return "" }   // 还没找什么
        if isNamed, let row = rows.first { return spoken([row.item.title, row.unavailable].compactMap(\.self)) }   // 就它一个，不念有几条
        if isEmptyResult { return emptyText.split(separator: "\n").first.map(String.init) ?? "" }
        return spoken(groups.compactMap { group in group.rows.first.map { $0.isAnswer || $0.isSite } == true ? group.rows[0].item.title : group.isGuess ? tr("可能是 \(group.rows.count) 项") : group.category.flatMap { category in group.total.map { tr("\(category.title) \(Self.count($0))") } } })
    }

    // MARK: 查询

    /// - Parameter target: 面板打开前的前台窗口。
    func open(target: ScreenTarget? = nil, app: TargetApp? = nil) {
        session = UUID(); self.target = target; self.app = app
        sources = listed()   // 收起期间不听变化，清单可能已经旧了
        choice = settings.choice; mode = home
        search("", [])
    }
    /// - Parameter isComposing: 输入法还在组词。组着的字照常查，但不从里面提条件。
    func type(_ text: String, isComposing: Bool = false) {
        if isNamed, text != query { tokens.removeAll(where: isNamed) }   // 只看一个文件时又打字，就是一次普通搜索
        // 整串是算式的，斜杠是除号；正在浏览时仍是往下走。
        if !isComposing, place != nil || !WholeInput.isWhole(text), let lifted = lift(text) {
            let tokens = joined(lifted.tokens)
            // 单独一个「/」只是被吃掉，不用重查，但输入框里的要去掉。
            if lifted.rest == query, tokens == self.tokens { return onChange() }
            remember("", [], leavingFor: tokens)   // 写路径进去的，写的是路径不是要找的词，回来时是空的
            search(lifted.rest, tokens)
        } else if text != query { search(text, tokens) }
    }
    private func lift(_ text: String) -> (tokens: [SearchToken], rest: String)? {
        var found: [SearchToken] = [], rest = text, place = place
        for source in sources where source.understandsTokens {
            guard let lifted = center.liftSearch(source.id, rest, at: place), !lifted.tokens.isEmpty else { continue }
            found += lifted.tokens; rest = lifted.rest; place = lifted.tokens.last { $0.trail != nil } ?? place
        }
        return found.isEmpty ? nil : (found, rest)
    }
    /// 加上新提出来的。新位置替换旧的；有位置时只留筛选，「上级名称像合同」不再限制里面的东西。
    private func joined(_ lifted: [SearchToken]) -> [SearchToken] {
        guard let place = lifted.last(where: { $0.trail != nil }) ?? place else { return tokens + lifted }
        return settled([place] + (tokens + lifted).filter { $0.isFilter && $0.trail == nil })
    }
    /// 位置排在最前；与现在是同一处的（含换成真实路径以前的）一律写成现在这个。
    private func settled(_ tokens: [SearchToken]) -> [SearchToken] {
        guard let given = tokens.last(where: { $0.trail != nil }) else { return tokens }
        let isHere = place.map { ([$0] + aliases).contains(where: given.isSamePlace) } ?? false
        return [isHere ? place! : given] + tokens.filter { $0.trail == nil }
    }
    /// 点标签上的 ×。换上来的那个目录标签去掉后回到原处。
    func remove(_ token: SearchToken) {
        guard origins.last?.tag?.isSamePlace(as: token) == true else { return drop(token) }
        zoom = nil
        leave()
    }
    private func drop(_ token: SearchToken) { search(query, tokens.filter { $0.id != token.id }) }
    /// 光标在最前面时退格：去掉末位的标签。位置不算，没有别的标签时返回 false。
    func removeLastToken() -> Bool {
        guard let last = conditions.last else { return false }
        drop(last)
        return true
    }
    /// 清除输入，连同标签。
    func clear() { search("", []) }
    /// 换到这个模式，词不变。来源各类的名额不同，要重新问。
    func choose(_ mode: SearchMode) {
        guard mode != self.mode || zoom != nil else { return }
        self.mode = mode; zoom = nil
        search(query, tokens)
    }
    /// Tab、⇧Tab：照次序换到下一个、上一个，到头接着从另一头来。在文件夹里、没有别的可换时返回 false。
    func step(_ step: Int) -> Bool {
        let modes = modes
        guard showsModes else { return false }
        choose(modes[((modes.firstIndex(of: mode) ?? 0) + step + modes.count) % modes.count])
        return true
    }
    /// 组末的「全部文件」：换到列这一类的模式；没有开着的就临时只看这一类，仍在「全部」里。
    func open(_ category: SearchCategory) {
        if let mode = modes.first(where: { choice.categories(of: $0)?.contains(category) == true }) { return choose(mode) }
        zoom = Zoom(category: category, query: query, tokens: tokens, selection: selection)
        search(query, tokens)
    }
    /// 照条目动作给的改写。原样写回来的（「重试」）只是重查，选中的对象不换；换了范围、又没有位置可进的，换到列文件的模式。
    /// 只加上、换掉、去掉了筛选的不算换范围：还在原来的模式，也没有可退的一层。
    func rewrite(_ text: String, _ tokens: [SearchToken]) {
        let tokens = settled(tokens)
        guard text == query, tokens == self.tokens else {
            if !tokens.filter({ !$0.isFilter }).elementsEqual(self.tokens.filter { !$0.isFilter }, by: { $0.isSamePlace(as: $1) }) {
                remember(query, self.tokens, selection, leavingFor: tokens, tag: tokens.first { token in !token.isFilter && token.trail == nil && !self.tokens.contains(where: token.isSamePlace) })
                zoom = nil
                if !tokens.contains(where: { $0.trail != nil }) { mode = fileMode(with: tokens) }
            }
            // 换到选中行所在的文件夹（「看所在的文件夹」）：进去以后还选中它。本来就在那一层的（加、换筛选）不算。
            let chosen: Wanted? = selected.flatMap { row in
                guard let container = row.item.container, place.map(container.isSamePlace) != true, let file = row.item.quickLook, tokens.contains(where: container.isSamePlace) else { return nil }
                return .file(source: row.id.source, name: file.lastPathComponent)
            }
            return search(text, tokens, selecting: chosen ?? tokens.first { $0.trail != nil }.flatMap(below))
        }
        stopWaiting(); pages = []
        ask(sources)
    }
    /// 从外面交来一个文件：只看它，那一行一到就展开动作列表。原来的搜索连同模式记下，Esc 回到那里；换到哪个模式与 `rewrite` 相同。
    /// - Parameter isNew: 面板是为它打开的，没有原来的可回。
    func look(at file: SearchToken, isNew: Bool) {
        if !isNamed {
            isBrief = isNew
            if !isNew { origins.append(Origin(query: query, tokens: tokens, mode: mode, zoom: zoom, selection: selection, tag: file)) }
        } else if !origins.isEmpty { origins[origins.count - 1].tag = file }   // 又交来一个：要回的还是看上一个之前
        named.append(file); zoom = nil; mode = fileMode(with: [file])
        search("", [file])
        isExpecting = true
        expandArrived()
    }
    /// 用户先动了手，动作列表就不自己展开了。
    func stopExpecting() { isExpecting = false }
    private func expandArrived() {
        guard isExpecting, isNamed, let row = selected else { return }
        isExpecting = false
        if let first = row.offered.first { push(Page(first: first)) }   // 整行不能用的没有动作，只看原因
    }
    /// 为交来的文件才打开的面板，动作列表开着、没打字，也没有别的要先退：Esc 直接收起。
    var endsHere: Bool {
        guard isBrief, isNamed, waiting == nil, previewed == nil, pages.count == 1, let page, case .actions = page.content else { return false }
        return page.text.isEmpty
    }
    /// 可用动作或来源变了：宿主的来源原词重查，已选中的对象不换。组件的来源只管多了少了，不因为别处的变化重问。
    func refresh() {
        guard !isAsking else { isOutdated = true; return }
        let old = Set(sources.map(\.id)), own = Set(host.map(\.descriptor.id))
        let oldHome = home
        sources = listed()
        old.subtracting(sources.map(\.id)).forEach(forget)
        if !isBrowsing, !canZoom || !modes.contains(mode) { return search(query, tokens) }   // 列着的这一类来源关掉了
        // 首个模式换了人：固定的、算式这些跟着它走，都要重问。
        ask(home != oldHome ? sources : sources.filter { own.contains($0.id) || !old.contains($0.id) })
    }
    /// 不收起面板的动作做完了：重查。选中的那一行因此没有了（「去开启」由命令接手），就从头选，不停在失效的行上。
    /// - Parameter isFailed: 没做成或取消了，来源不会再答。按钮还在的话，和没按过一样。
    /// - Parameter source: 「筛选」里的动作做完了，它的来源也重查：改的是它自己的偏好，它不会自己来说。
    func settle(isFailed: Bool = false, of source: String? = nil) {
        guard session != nil else { return }
        stopWaiting(); pages = []
        if let old = stop, old.press != nil { stop?.press = isFailed && stops.contains(old.id) ? nil : .done }
        refresh()
        // 固定、取消固定、选好了目录：来源只会自己更新最近那一问，另一问要面板再问。
        if isStart { sources.filter { !isOwn($0) && parts[$0.id]?[.greeting] != nil && parts[$0.id]?[.own] != nil }.forEach { askAgain($0.id) } }
        if let source { return askAgain(source) }
        if let selected, selected.unavailable != nil, selected.item.unavailable == nil { search(query, tokens) }
    }
    func close() {
        stopWaiting()
        asks.keys.forEach(forget)
        query = ""; tokens = []; mode = home; zoom = nil; groups = []; rows = []; batches = [:]; parts = [:]; visited = []; phases = [:]; selection = nil; stop = nil; pages = []; numbers = [:]; isNumbering = false; previewed = nil
        marks = [:]; outcome = nil; work = nil   // 正在做的照常做完，结果由 `tell` 说
        showsAllPinned = false
        origins = []; wanted = nil; aliases = []; hasListed = false
        named = []; isBrief = false; isExpecting = false
        app = nil; target = nil
        images.clear()
        if let session { center.searchEnded(session) }
        session = nil
    }

    // MARK: 逐层浏览

    /// 进入选中的文件夹。不能进入时返回 false。
    @discardableResult func enter() -> Bool {
        guard let place = selected.flatMap(entrance) else { return false }
        go(to: place)
        return true
    }
    private func entrance(of row: Row) -> SearchToken? { row.unavailable == nil ? row.item.enter : nil }
    /// 回上一级。没在浏览，或已在最外层时返回 false。
    @discardableResult func leaveFolder() -> Bool {
        guard let count = place?.trail?.count, count > 0 else { return false }
        climb(to: count - 1)
        return true
    }
    /// 回到路径里的第几段。
    func climb(to index: Int) {
        guard let trail = place?.trail, trail.indices.contains(index) else { return }
        var target = trail[index]; target.trail = Array(trail[..<index])
        go(to: target)
    }
    /// 回到进入文件夹、换上「选目录」之前的搜索。没有换过时返回 false。不放进 `back()`：交入内容时会反复调用它直到退不动，位置就丢了。
    @discardableResult func leave() -> Bool {
        if let old = zoom {
            zoom = nil
            search(old.query, old.tokens, selecting: old.selection.map(Wanted.row))
            return true
        }
        guard let origin = origins.popLast() else { return false }
        mode = modes(with: origin.tokens).contains(origin.mode) ? origin.mode : home; zoom = origin.zoom
        search(origin.query, origin.tokens, selecting: origin.selection.map(Wanted.row))
        return true
    }
    /// 换到另一个文件夹：文字清掉，写完整的筛选留着，末尾没打空格的也算。
    private func go(to place: SearchToken) {
        let filters = conditions.filter(\.isFilter) + (lift(query + " ")?.tokens ?? []).filter { $0.isFilter && $0.trail == nil }
        remember(query, tokens, selection, leavingFor: [place]); zoom = nil
        search("", settled([place] + filters), selecting: below(place))
    }
    /// 换范围之前记下。Esc 一次回到最初，所以进了文件夹只留最早的一处；自己写出来的「合同/」不是换了地方，不记。
    /// - Parameter tag: 动作换上的目录标签。已经换上过一个的，原处不变。
    private func remember(_ query: String, _ tokens: [SearchToken], _ selection: RowID? = nil, leavingFor new: [SearchToken], tag: SearchToken? = nil) {
        let isEntering = new.contains { $0.trail != nil }
        guard isEntering || tag != nil else { return }
        if isEntering { origins = Array(origins.prefix(1)) }
        if isEntering ? origins.isEmpty : origins.last?.tag == nil { origins.append(Origin(query: query, tokens: tokens, mode: mode, zoom: zoom, selection: selection)) }
        origins[origins.count - 1].tag = isEntering ? nil : tag
    }
    /// 往上退到 `place` 时，刚才是从它里面的哪一个出来的。
    private func below(_ place: SearchToken) -> Wanted? {
        guard let old = self.place, let trail = old.trail, let index = trail.firstIndex(where: place.isSamePlace) else { return nil }
        return .folder(index + 1 < trail.count ? trail[index + 1] : old)
    }

    private func search(_ text: String, _ tokens: [SearchToken], selecting wanted: Wanted? = nil) {
        let old = place
        stopWaiting(); round += 1
        if text != query || tokens != self.tokens { marks = [:]; outcome = nil; isExpecting = false }
        query = text; self.tokens = tokens
        if isBrowsing { zoom = nil } else {
            // 写出来的标签让现在的模式没有来源答得了，或者来源关掉了。
            if !canZoom { zoom = nil }
            if !modes.contains(mode) { mode = tokens.isEmpty ? home : fileMode(with: tokens) }
        }
        batches = [:]; parts = [:]; visited = []; groups = []; rows = []; selection = nil; stop = nil; pages = []; numbers = [:]; previewed = nil; isSettled = false
        self.wanted = wanted
        if case .row(let id) = wanted { visited = [id] }   // 原来在四条之外的也列出来
        if place == nil, origins.last?.tag.map({ tag in tokens.contains(where: tag.isSamePlace) }) != true { origins = [] }
        if place.flatMap({ old?.isSamePlace(as: $0) }) != true { aliases = []; hasListed = false }
        ask(sources)
    }
    private func listed() -> [SearchSourceDescriptor] {
        let own = host.map(\.descriptor), ids = Set(own.map(\.id))
        let all = own + center.searchSources.map(\.source).filter { !ids.contains($0.id) }
        return all.enumerated().sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }.map(\.element)
    }
    private func forget(_ source: String) {
        tasks.removeValue(forKey: source)?.cancel()
        asks[source] = nil; phases[source] = nil; batches[source] = nil; parts[source] = nil; asked[source] = nil
    }

    private func ask(_ list: [SearchSourceDescriptor]) {
        together {
            list.forEach { phases[$0.id] = .loading }
            list.forEach(ask)
        }
    }
    /// 其间当场答的先攒着，做完一起排。
    private func together(_ body: () -> Void) {
        if isAsking { return body() }
        isAsking = true; body(); isAsking = false
        rebuild()
        if isOutdated { isOutdated = false; refresh() }
    }
    private func ask(_ source: SearchSourceDescriptor) {
        let isGreeted = request(.greeting, for: source) != nil, hasOwn = request(.own, for: source) != nil
        if !isGreeted { parts[source.id]?[.greeting] = nil }
        if !hasOwn { parts[source.id]?[.own] = nil }
        ask(source, isGreeted ? .greeting : .own, then: isGreeted && hasOwn)
    }
    /// - Parameter goesOn: 它答完以后接着问它自己那几类。同一个来源只认最近一问，不能一起问。
    private func ask(_ source: SearchSourceDescriptor, _ part: Part, then goesOn: Bool = false) {
        lastAsk += 1
        let id = source.id, ask = lastAsk, own = host.first { $0.descriptor.id == id }
        tasks.removeValue(forKey: id)?.cancel()
        asks[id] = ask; asked[id] = part
        guard let request = request(part, for: source) else { return accept(SearchBatch(items: [], isFinal: true), from: id, part) }
        let update: @MainActor (SearchBatch) -> Void = { [weak self] batch in
            guard let self, asks[id] == ask else { return }
            if place?.source == id { arrive(batch) }
            guard goesOn, batch.isFinal, batch.failure == nil else { return accept(batch, from: id, part) }
            together { accept(batch, from: id, part); phases[id] = .loading; self.ask(source, .own) }
        }
        let task = if let own { own.search(request, target: target, update: update) } else { center.search(id, request, update: update) }
        if asks[id] == ask { tasks[id] = task } else { task?.cancel() }
    }
    /// 该怎么问它；不用问的是 nil。
    private func request(_ part: Part, for source: SearchSourceDescriptor) -> SearchRequest? {
        func make(_ scope: Set<SearchCategory>? = nil) -> SearchRequest {
            // 只看文件时也写成一组：空白时要照「文件」模式给选目录卡。
            let single = scope.flatMap { $0.count == 1 && (zoom != nil || $0 != [.files]) ? $0.first : nil }
            return SearchRequest(session: session ?? UUID(), text: query, tokens: tokens, category: single, scope: single == nil ? scope : nil)
        }
        // 不认标签的来源答不了带标签的问题，留着它的结果就是上一个范围的残留（FIL-03）。
        if !tokens.isEmpty, !source.understandsTokens { return nil }
        // 不为空输入去创建别的组件：只问说了只看偏好就能当场答的（APP-03）。
        if part == .greeting { return isStart && source.answersBlank ? make() : nil }
        if isBrowsing { return make() }
        if source.categories.isEmpty { return isHome && (!isBlank || isOwn(source)) ? make() : nil }   // 算式、网址、交入
        guard let scope else { return !isBlank || isOwn(source) && !source.answersBlank ? make() : nil }   // 「全部」里空输入只列命令
        return scope.contains { answers(source, $0, tokens) } ? make(scope) : nil
    }
    private func isOwn(_ source: SearchSourceDescriptor) -> Bool { host.contains { $0.descriptor.id == source.id } }
    /// 位置换成真实路径，不重问；更深处的先到不算列出过。
    private func arrive(_ batch: SearchBatch) {
        if batch.isFinal || batch.failure != nil || batch.items.contains(where: { !$0.isDeeper }) { hasListed = true }
        guard let found = batch.place, found.trail != nil, let index = tokens.firstIndex(where: { $0.trail != nil }), tokens[index] != found else { return }
        if !tokens[index].isSamePlace(as: found) { aliases.append(tokens[index]) }
        tokens[index] = found
    }
    /// 只重查这一个来源，其他来源的结果不动。
    private func askAgain(_ id: String) { ask(sources.filter { $0.id == id }) }
    func retry(_ id: String) { if case .failed = phases[id] { askAgain(id) } }
    /// 来源改完自己的状态，原词重查它。
    func toggle(_ control: SearchControl, of source: String) { control.toggle(); askAgain(source) }
    /// 只再问一次固定的与选目录卡，它自己的空白内容留着。来源只跟着最近一问更新固定的：换了位置、改了名称，要让这一问是最近的。
    private func greetAgain(_ source: SearchSourceDescriptor) {
        guard isStart, asked[source.id] == .own, parts[source.id]?[.greeting] != nil, phases[source.id] == .finished else { return }
        together { ask(source, .greeting) }
    }

    private func accept(_ batch: SearchBatch, from source: String, _ part: Part) {
        // 只有按钮的一批是结果没到时先画的。原词重查时旧的还列着，不拿它盖掉（换词、换模式时已经清空）。
        if !batch.isFinal, batch.failure == nil, !batch.controls.isEmpty, batch.items.isEmpty, batch.unlisted.isEmpty, batch.counts.isEmpty, batch.notices.isEmpty, batch.status == nil, parts[source]?[part] != nil { return }
        var batch = batch
        // 失败的那一批可能什么也没带（实例没建起来），已经到手的结果留着。
        if batch.failure != nil, batch.items.isEmpty, let old = parts[source]?[part] { batch.items = old.items; batch.unlisted = old.unlisted }
        parts[source, default: [:]][part] = batch
        batches[source] = joined(parts[source]!)
        phases[source] = batch.failure.map(Phase.failed) ?? (batch.isFinal ? .finished : .loading)
        // 做完又答过了，按钮还在：以后再撤下就不是按出来的，回车不能落到别处（HST-04）。
        if let old = stop, old.press == .done, phases[source] != .loading, strips.contains(where: { $0.source.id == source && $0.stops.contains(old.id) }) { stop?.press = nil }
        // 「筛选」展开着时跟着换成新的；按钮撤了，它也收起。
        if let open = openControl, open.source == source {
            if let menu = batch.controls.first(where: { $0.id == open.id })?.menu { pages[0].content = .menu(source: source, control: open.id, menu()) } else { stopWaiting(); pages = [] }
        }
        if !isAsking { rebuild() }
    }

    /// 两次的答案合成一批：固定的与选目录卡在前，同一条只列一次。
    private func joined(_ parts: [Part: SearchBatch]) -> SearchBatch {
        guard var all = parts[.own] else { return parts[.greeting]! }
        guard let greeting = parts[.greeting] else { return all }
        let rows = Set(greeting.items.map(\.id)), notices = Set(greeting.notices.map(\.id))
        // 固定没固定以前一次的为准：刚取消的，自己那一次还没跟上。
        all.items = greeting.items + all.items.filter { !rows.contains($0.id) }.map { var item = $0; item.pinnedAt = nil; return item }
        all.notices = greeting.notices + all.notices.filter { !notices.contains($0.id) }
        return all
    }

    private func rebuild() {
        defer {
            if selected?.item.quickLook == nil { previewed = nil }
            onChange()
        }
        if !isLoading { isSettled = true }
        var seen: Set<RowID> = []
        var found = sources.flatMap { source in
            (batches[source.id]?.items ?? []).map {
                let category = $0.category ?? (source.categories.count == 1 ? source.categories.first : nil)
                return Row(id: RowID(source: source.id, item: $0.id), item: $0, category: category, unavailable: $0.unavailable, leadsFiles: source.leadsFiles && category == nil)
            }
        }.filter { isListed($0) && seen.insert($0.id).inserted }
        // 固定的与它自己那几类里，同一个文件的行号可能不一样：「固定」一组里有的，下面不再列。
        if isStart {
            let pinned = Set(found.lazy.filter { $0.item.pinnedAt != nil }.compactMap(\.file?.path))
            found.removeAll { row in row.item.pinnedAt == nil && row.file.map { pinned.contains($0.path) } == true && seen.remove(row.id) != nil }
            // 选中的刚固定、刚取消固定，换了行号：还选着它。
            if let old = selected, marks[old.id] == nil, !seen.contains(old.id), let file = old.file?.path, let new = found.first(where: { $0.id.source == old.id.source && $0.file?.path == file }) {
                visited.remove(old.id); selection = new.id
            }
        }
        // 猜的另放一组。命令与应用找到了就不画，但选中过的留着：命令晚到，也不能让选中的没了（HST-04）。
        let isFound = found.contains { !$0.item.isGuess && ($0.category == .commands || $0.category == .apps) }
        let guesses = guessGroup(found.filter { $0.item.isGuess && (!isFound || visited.contains($0.id)) }, seen: seen)
        let answers = found.filter(\.isAnswer), sites = found.filter(\.isSite)
        found.removeAll { $0.item.isGuess || $0.isAnswer || $0.isSite }
        // 先这一层再更深处，然后按级别；同级按来源的次序，再按来源自己给的次序，两样都已经排在 `found` 里。
        func ranked(_ rows: [Row]) -> [Row] {
            rows.enumerated().sorted { ($0.element.item.isDeeper ? 1 : 0, $0.element.item.level, $0.offset) < ($1.element.item.isDeeper ? 1 : 0, $1.element.item.level, $1.offset) }.map(\.element)
        }
        // 刚打开时固定的自成一组，几个来源的混在一起照固定的先后排。
        let pinned = isStart ? pinnedGroup(found.filter { $0.item.pinnedAt != nil }, seen: seen) : nil
        if pinned != nil { found.removeAll { $0.item.pinnedAt != nil } }
        let leading = kept(ranked(found.filter(\.leadsFiles)), in: \.leadsFiles, seen: seen)
        found.removeAll(where: \.leadsFiles)
        let listed = Dictionary(grouping: found, by: { group(of: $0.category) }).mapValues(ranked)
        let lost = lost(from: groups.filter { !$0.isPinned && !$0.isGuess && !$0.leadsFiles }, seen: seen)
        // 刚打开时要先做选择的卡放在最上面，不算哪一组；选中的仍是下面第一条。
        let cards = isStart ? strips.filter(\.isCard) : []
        var strips = Dictionary(grouping: cards.isEmpty ? strips : strips.filter { !$0.isCard }) { strip in strip.category.map { lead ?? $0 } }
        // 选中的若是组末一行，它那一组就一直在。
        let present = Set(listed.keys).union(lost.keys).union(strips.keys).union(opening.map { [$0] } ?? [])
        // 「全部」与文件夹里照旧分组；别的模式只有一组，有固定的才要写组名分开。
        isSplit = pinned != nil || scope == nil && (present.count { $0 != nil } > 1 || !isSettled || guesses != nil || !sites.isEmpty || !leading.isEmpty)

        let built = present.map { category -> Group in
            let all = listed[category] ?? [], isCapped = isSplit && !isBrowsing && pinned == nil && category != nil   // 只因为有固定的才写组名的，命令照旧全列
            var rows = isCapped ? all.enumerated().filter { $0.offset < Self.limit || visited.contains($0.element.id) }.map(\.element) : all
            let count = rows.count
            for (index, row) in lost[category] ?? [] {
                let deeper = rows.firstIndex(where: \.item.isDeeper) ?? rows.count   // 不越过分界
                rows.insert(row, at: row.item.isDeeper ? min(max(index, deeper), rows.count) : min(index, deeper))
            }
            var sum: SearchCount?
            if let category {
                let id = RowID(source: "", item: "all.\(category.rawValue)"), total = total(of: category, in: all)
                if !all.isEmpty { sum = total }
                if isCapped && total.value > count || selection == id { rows.append(Row(id: id, item: Self.all(category, total), category: category, total: total)) }
            }
            return Group(category: category, rows: rows, strips: strips.removeValue(forKey: category) ?? [], total: sum)
        }
        // 命令与应用看谁有更像的；文件夹、文件晚到，固定在后面，看见的行才不往下跳。
        func place(_ group: Group) -> (Int, Int, Int) {
            switch group.category {
            case .commands: (0, group.rows.map(\.item.level).min() ?? .max, 0)
            case .apps: (0, group.rows.map(\.item.level).min() ?? .max, 1)
            case .folders: (1, 0, 0)
            case .files: (2, 0, 0)
            case nil: (3, 0, 0)
            }
        }
        // `leadsFiles` 的与打开网址排在命令与应用后面、文件夹与文件前面：它们晚到时，这几行不用挪。
        let sorted = built.sorted { place($0) < place($1) }, named = Array(sorted.prefix { $0.category == .commands || $0.category == .apps })
        // 只有它与输入完全相同时放到最前，回车才可靠。
        func isExact(_ rows: [Row]) -> Bool { rows.contains { $0.item.level == 0 } }
        let leads = leading.isEmpty ? [] : [Group(category: nil, rows: leading, leadsFiles: true)], comesFirst = isExact(leading) && !isExact(named.flatMap(\.rows))
        groups = (cards.isEmpty ? [] : [Group(category: nil, strips: cards, isLead: true)]) + (answers.isEmpty ? [] : [Group(category: nil, rows: answers)]) + (pinned.map { [$0] } ?? [])
            + (comesFirst ? leads + named : named + leads) + (sites.isEmpty ? [] : [Group(category: nil, rows: sites)]) + sorted.dropFirst(named.count) + (guesses.map { [$0] } ?? [])
        let titles = Dictionary(grouping: groups.flatMap(\.rows), by: \.item.title).mapValues(\.count)
        for group in groups.indices { for index in groups[group].rows.indices { groups[group].rows[index].isAmbiguous = titles[groups[group].rows[index].item.title]! > 1; mark(&groups[group].rows[index]) } }
        rows = groups.flatMap(\.rows)

        // 动作层保持展开：收起会让回车落到默认动作上，那不是用户选的那个（HST-04）。
        if let index = actionIndex { pages[pages.count - 1].chosen?.index = index }
        // 停着的按钮撤下了：按过的回到默认的选中；没按过的还占着，回车不能落到别的上面。
        if let old = stop { if let index = stops.firstIndex(of: old.id) { stop?.index = index } else if old.press != nil, !isLoading { stop = nil } }
        // 默认选中只定这一次。之后更靠前的结果晚到，也不抢（APP-03）。
        // 垫底的几行与猜的要等都查完才轮得到：普通结果随后就到，回车不能先落到「作为原文翻译」或猜的应用上。
        if selection == nil, stop == nil, let wanted, let row = rows.first(where: wanted.matches) { selection = row.id }
        if selection == nil, stop == nil, wanted.map({ $0.source.isEmpty ? !isLoading : phases[$0.source] != .loading }) ?? true {
            // 只看几类的模式里，不归类的那几行（打开图片）排在最后，也算垫底：应用清单晚到，不能先选中它们。
            let isTail = { (row: Row) in row.item.level >= Self.lastLevel || row.item.isGuess || self.scope != nil && row.category == nil && row.item.pinnedAt == nil && row.total == nil && !row.isAnswer && !row.isSite && !row.leadsFiles }
            selection = (rows.first { !isTail($0) } ?? ((scope == nil ? isLoading : phases.values.contains(.loading)) ? nil : rows.first))?.id
        }
        if selected?.canRun == true { couldRun = true }
        if isNumbering { number(true) }   // 按着 ⌘ 粘贴、换模式：给新的列表编号
        expandArrived()
    }
    /// 现在的模式里该不该有这一行。
    private func isListed(_ row: Row) -> Bool {
        guard let scope else { return true }
        if isStart, row.item.pinnedAt != nil { return true }   // 固定的不分种类都列
        return row.category.map(scope.contains) ?? isHome
    }
    private func group(of category: SearchCategory?) -> SearchCategory? { category.map { lead ?? $0 } }
    private func guessGroup(_ found: [Row], seen: Set<RowID>) -> Group? {
        let rows = kept(found, in: \.isGuess, seen: seen)
        return rows.isEmpty ? nil : Group(category: nil, rows: rows, isGuess: true)
    }
    /// 不归类、自成一组的：这次有的，加上没有了但要留在原位的。
    private func kept(_ found: [Row], in kind: (Group) -> Bool, seen: Set<RowID>) -> [Row] {
        var rows = found
        for (index, row) in lost(from: groups.filter(kind), seen: seen)[nil] ?? [] { rows.insert(row, at: min(index, rows.count)) }
        return rows
    }
    private func pinnedGroup(_ found: [Row], seen: Set<RowID>) -> Group? {
        let all = found.sorted { $0.item.pinnedAt! < $1.item.pinnedAt! }
        var rows = showsAllPinned ? all : all.enumerated().filter { $0.offset < Self.limit || visited.contains($0.element.id) }.map(\.element)
        let count = rows.count
        for (index, row) in lost(from: groups.filter(\.isPinned), seen: seen)[nil] ?? [] { rows.insert(row, at: min(index, rows.count)) }
        if rows.isEmpty { return nil }
        if count < all.count {
            let total = SearchCount(value: all.count, isExact: true)
            let open = SearchResult.Action(id: "all", title: tr("全部固定"), symbol: "pin", staysOpen: true, effect: .run { [weak self] in self?.showAllPinned() })
            rows.append(Row(id: Self.allPinned, item: SearchResult(id: "pinned", title: tr("全部固定"), icon: .symbol(""), origin: Self.count(total), level: .max, actions: [open]), category: nil, total: total))
        }
        return Group(category: nil, rows: rows, isPinned: true)
    }
    private static let allPinned = RowID(source: "", item: "all.pinned")
    /// 就地展开，接着选中刚露出来的第一个。
    private func showAllPinned() {
        guard session != nil, let group = groups.first(where: \.isPinned) else { return }
        let shown = Set(group.rows.map(\.id)), isHere = selection == Self.allPinned
        showsAllPinned = true
        rebuild()
        if isHere, let row = groups.first(where: \.isPinned)?.rows.first(where: { !shown.contains($0.id) }) { select(row.id) }
    }
    private func mark(_ row: inout Row) {
        guard let mark = marks[row.id] else { return }
        row.original = row.item
        // 文件已经不在那里，缩略图、预览、拖出都不给了。
        row.item.preview = nil; row.item.quickLook = nil; row.item.dragFile = nil
        switch mark {
        case .gone(let reason): row.unavailable = reason; row.isGone = true
        case .done:
            let done = tr(key: .init("row.done", defaultValue: "已处理", comment: "搜索结果行尾：刚在这里移走、改名过，不能再执行"))
            row.unavailable = done; row.isDone = true; row.item.accessories = [.tag(done)]
        }
    }
    /// 上一次列着、这次结果里没有了，但要留在原位的行，连同在那一组里排第几。
    private func lost(from groups: [Group], seen: Set<RowID>) -> [SearchCategory?: [(index: Int, row: Row)]] {
        var lost: [SearchCategory?: [(index: Int, row: Row)]] = [:]
        for group in groups {
            var dropped = 0
            for (index, var row) in group.rows.enumerated() where row.total == nil && !seen.contains(row.id) {
                let isLoading = phases[row.id.source] == .loading
                // 只是被晚到的挤到后面、没列出来的不算不见，回车照样执行它（APP-03）。
                let isUnlisted = batches[row.id.source]?.unlisted.contains(row.id.item) == true
                guard row.id == selection || marks[row.id] != nil || visited.contains(row.id) && (isUnlisted || isLoading) else {
                    if row.isHeld { dropped += 1 }   // 撤掉的不再占位置，后面的跟着上移
                    continue
                }
                // 选中的对象不见了：留在原位并禁用，不能让回车落到顶上来的另一个对象（HST-04）。
                // 几路里先答完的那一路可能没有它。动手前会复核的，不等答完也能用：这时禁用，按下的键就白按了。
                let isUsable = isUnlisted || isLoading && row.item.verify != nil
                row.unavailable = isUsable ? row.item.unavailable : isLoading ? tr("正在重新确认") : tr("已失效，请重新选择")
                row.isHeld = true; row.isDone = false; row.isGone = false
                if let original = row.original { row.item = original; row.original = nil }
                lost[group.category, default: []].append((index - dropped, row))
            }
        }
        return lost
    }
    /// 来源没给条数的，只知道列出来的这些。宿主的来源有几条给几条，答完就数得准；组件的可能截断了没说，列出来的只能算「至少这么多」。
    private func total(of category: SearchCategory, in listed: [Row]) -> SearchCount {
        let counts = Dictionary(grouping: listed, by: \.id.source).mapValues(\.count), own = Set(host.map(\.descriptor.id))
        // 「文件」并进了文件夹的，两类加在一起。
        let categories = lead == category ? scope! : [category]
        return sources.filter { source in counts[source.id] != nil || categories.contains { answers(source, $0, tokens) } }.reduce(SearchCount(value: 0, isExact: true)) { sum, source in
            let count = counts[source.id] ?? 0, batch = batches[source.id], told = categories.compactMap { batch?.counts[$0] }
            let given = !told.isEmpty ? told.reduce(SearchCount(value: 0, isExact: true)) { SearchCount(value: $0.value + $1.value, isExact: $0.isExact && $1.isExact) } : SearchCount(value: count, isExact: phases[source.id] == .finished && batch?.unlisted.isEmpty != false && (count == 0 || own.contains(source.id)))
            return SearchCount(value: sum.value + max(given.value, count), isExact: sum.isExact && given.isExact)
        }
    }
    /// 级别垫底：它不算这一组的结果，不能把整组带到前面。
    private static func all(_ category: SearchCategory, _ total: SearchCount) -> SearchResult {
        SearchResult(id: category.rawValue, title: category.allTitle, icon: .symbol(""), origin: count(total), level: .max, actions: [])
    }
    /// 「多」只能跟在整十后面。
    private static func count(_ count: SearchCount) -> String {
        count.isExact ? tr("\(count.value) 项") : count.value.isMultiple(of: 10) ? tr("\(count.value) 多项") : tr("至少 \(count.value) 项")
    }

    // MARK: 键盘

    func move(_ step: Int) {
        if let page {
            let actions = actions
            guard page.isMenu, !actions.isEmpty else { return }
            stopWaiting()
            // 失效的动作已不占位置，它后面的一个正好顶到原位。
            let last = page.chosen?.index ?? 0, target = actionIndex.map { $0 + step } ?? (step > 0 ? last + step - 1 : last + step)
            let index = min(max(target, 0), actions.count - 1)
            pages[pages.count - 1].chosen = (actions[index].id, index)
            onChange()   // 离开失效的动作后，底栏的原因就没有了
        } else {
            let stops = stops, current = stop?.id ?? selection.map(Stop.row) ?? fallback
            guard !stops.isEmpty else { return }
            // 撤下的按钮已不占位置，后面的一个正好顶到原位。按过才撤下的，列表是新的，从头走。
            // 只有垫底的几行、别的还在查：不替用户选，但他自己可以选。
            let target = if let index = current.flatMap(stops.firstIndex) { index + step } else if let stop, stop.press == nil { stop.index + (step > 0 ? step - 1 : step) } else { step > 0 ? 0 : stops.count - 1 }
            stay(at: stops[min(max(target, 0), stops.count - 1)])
        }
    }
    private func stay(at new: Stop) {
        if case .row(let id) = new { return select(id) }
        guard new != stop?.id else { return }
        stopWaiting()
        stop = (new, 0, nil); selection = nil; wanted = nil; pages = []; previewed = nil
        rebuild()
    }
    /// 按下一个按钮，鼠标点的也走这里。它随后撤下时，选中照常从头定。已经撤下的返回 false。
    @discardableResult func press(_ button: Stop, run: (SearchResult.Action) -> Void) -> Bool {
        guard let found = self.button(at: button) else { return false }
        // 只有 `.run` 做完会来 `settle`，别的当场就算做完。
        if stop?.id == button { stop?.press = if case .action(let action) = found, case .run = action.effect { .running } else { .done } }
        switch found { case .retry(let source): retry(source.id); case .clear: clear(); case .action(let action): run(action) }
        return true
    }
    /// ⌥↑ ⌥↓：到上一组、下一组的第一行。到头就不动。
    func jump(_ step: Int) {
        let filled = groups.filter { group in !group.rows.isEmpty || group.strips.contains { $0.id == stop?.id.strip } }
        guard !isActionsOpen, let index = filled.firstIndex(where: { group in group.rows.contains { $0.id == selection } || group.strips.contains { $0.id == stop?.id.strip } }),
              filled.indices.contains(index + step), let row = filled[index + step].rows.first else { return }
        select(row.id)
    }
    /// 按下 ⌘ 时给前九行编号，松开时撤掉。其间不重排：来了新结果，数字对应的还是那一行。
    func number(_ isHeld: Bool) {
        isNumbering = isHeld
        if !isHeld { numbers = [:] } else if numbers.isEmpty { numbers = Dictionary(uniqueKeysWithValues: zip(rows.lazy.filter { $0.total == nil }.map(\.id), 1...9)) }
    }
    /// 选中这个数字的那一行。那一行没了，数字就不起作用。
    func pick(_ number: Int) -> Bool {
        self.number(true)   // 面板打开前就按着 ⌘ 的，这时才编号
        guard let row = rows.first(where: { self.number(of: $0.id) == number }), row.unavailable == nil else { return false }
        select(row.id)
        return true
    }
    func select(_ id: RowID) {
        guard rows.contains(where: { $0.id == id }) else { return }
        guard id != selection else { closeActions(); return }   // 点已选中的那行也收起动作层
        stopWaiting()
        selection = id; pages = []
        if previewed != nil { if let item = selected?.item, item.quickLook != nil, !item.isRemote { look() } else { previewed = nil } }
        rebuild()   // 离开已失效的那一行后，它就不必再留着
    }
    func selectAction(_ id: String) {
        guard page?.isMenu == true, let index = actions.firstIndex(where: { $0.id == id }) else { return }
        if page?.chosen?.id != id { stopWaiting() }
        pages[pages.count - 1].chosen = (id, index)
        onChange()
    }
    /// 改名、确认时不算：写了一半的名称不能丢。展开着「筛选」的，换成它。
    func toggleActions() {
        if isActionsOpen, openControl == nil { if page?.isMenu == true { closeActions() }; return }
        if let first = selected?.offered.first { stopWaiting(); pages = []; push(Page(first: first)) }
    }
    /// ⌘F、点「筛选」：展开它，已经展开就收起。展开着更多动作的，换成它；改名、确认时同上。没有这个按钮时返回 false。
    @discardableResult func toggleMenu(_ id: String? = nil) -> Bool {
        guard let (source, control) = controls.first(where: { $0.control.menu != nil && (id == nil || $0.control.id == id) }), let menu = control.menu else { return false }
        if openControl?.id == control.id { closeActions() } else if page?.isMenu != false, case let actions = menu(), let first = actions.first {
            stopWaiting(); pages = []
            push(Page(control.title, .menu(source: source, control: control.id, actions), first: first))
        }
        return true
    }
    /// 整层收起。
    func closeActions() {
        guard isActionsOpen else { return }
        stopWaiting(); pages = []
        onChange()
    }
    private func push(_ page: Page) {
        lastID += 1
        pages.append(page); pages[pages.count - 1].id = lastID
        onChange()
    }
    /// 退回上一页；只有一页时就是收起。
    func closePage() {
        guard isActionsOpen else { return }
        stopWaiting(); pages.removeLast()
        onChange()
    }
    /// 在动作层里打字：筛选动作，或写新名称。
    func write(_ text: String) {
        guard let page, text != page.text else { return }
        stopWaiting()
        pages[pages.count - 1].text = text; pages[pages.count - 1].problem = nil
        if page.isMenu { pages[pages.count - 1].chosen = actions.first.map { ($0.id, 0) } }
        onChange()
    }
    /// 在动作层里再确认一次。
    func ask(_ title: String, _ text: String, isDestructive: Bool = false, run: @escaping () -> Void) {
        let page = Page(title, .ask(.init(text: text, isDestructive: isDestructive, run: run)))
        push(page)
        say(spoken([page.title, text]))   // 焦点离开了输入框，旁白自己不会念
    }
    func edit(_ edit: SearchEdit, _ action: SearchResult.Action) { push(Page(action.title, .edit(edit, action), text: edit.text)) }
    /// 展开下一层。
    func expand(_ action: SearchResult.Action, _ load: @escaping @MainActor @Sendable () async throws(ActionError) -> [SearchResult.Action]) {
        wait { [weak self] in
            do throws(ActionError) {
                let actions = try await load()
                return { if let first = actions.first { self?.push(Page(action.title, .submenu(actions), first: first)) } }
            } catch { return { self?.report(error, action.failureTitle) } }
        }
    }
    /// 新名称能不能用。不能就写在输入框下面。
    func validate(_ edit: SearchEdit, _ text: String, then: @escaping () -> Void) {
        wait { [weak self] in
            let problem = await edit.validate(text)
            return { [weak self] in
                guard let self, let problem, !pages.isEmpty else { return then() }
                pages[pages.count - 1].problem = problem
                say(problem); onChange()
            }
        }
    }
    /// 开关 Quick Look。选中的没有可看的文件时返回 false。
    @discardableResult func togglePreview() -> Bool {
        guard let item = selected?.item, item.quickLook != nil else { return false }
        if previewed != nil { previewed = nil; onChange() }
        else if item.isRemote { ask(tr("预览"), tr("文件还在云端，预览会先下载。")) { [weak self] in self?.look() } } else { look() }
        return true
    }
    private func look() { confirm(isPreview: true) { [weak self] in self?.previewed = self?.selected?.item.quickLook; self?.onChange() } }
    /// 返回上一层：先作废在等的，再收 Quick Look，再一页页收动作层。已在最外层时返回 false，由面板收起。
    func back() -> Bool {
        isExpecting = false
        let wasWaiting = stopWaiting()
        if previewed != nil { previewed = nil; onChange(); return true }
        if wasWaiting { return true }
        guard isActionsOpen else { return false }
        closePage()
        return true
    }

    // MARK: 执行之前

    /// 正在等着执行，再按回车不算。预览在等的不算：真要执行时让开。
    var isAboutToRun: Bool { waiting?.isPreview == false }
    /// 动手之前先看选中的还是不是原来那一个。没有可复核的当场接着做；不通过就变灰、写原因，面板与词都不动。
    func confirm(isPreview: Bool = false, _ then: @escaping () -> Void) {
        guard !isAboutToRun else { return }
        if let old = selected, old.item.pinnedAt != nil, let source = sources.first(where: { $0.id == old.id.source }) { greetAgain(source) }
        guard let row = selected else { return }
        if !row.leftover.isEmpty { stopWaiting(); return then() }   // 只剩「取消固定」，它在不在都行
        guard row.unavailable == nil else { return }
        guard let verify = row.item.verify else { stopWaiting(); return then() }
        wait(isPreview: isPreview) { [weak self] in
            let reason = await verify()
            return { [weak self] in
                guard let self, selected?.id == row.id, selected?.unavailable == nil else { return }
                if let reason { reject(row.id, reason) } else { then() }
            }
        }
    }
    /// 复核没有通过。
    func reject(_ row: RowID, _ reason: String) {
        // 正要取消固定的，动作层留着，再按一次就行。
        let isUnpinning = isActionsOpen && pending?.id == Self.unpin
        marks[row] = .gone(reason)
        if row == selection { stopWaiting(); if !isUnpinning { pages = [] }; say(reason) }
        rebuild()
    }
    /// 作废了的不再回来：读网络盘可能停在系统里，取消了也不返回。
    private func wait(isPreview: Bool = false, _ body: @escaping @MainActor () async -> (@MainActor () -> Void)) {
        stopWaiting(); lastID += 1
        let id = lastID
        waiting = (id, isPreview, Task { [weak self] in
            let next = await body()
            guard let self, waiting?.id == id else { return }
            stopWaiting(); next()
        })
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            if let self, waiting?.id == id { isSlow = true }
        }
    }
    @discardableResult private func stopWaiting() -> Bool {
        guard let waiting else { return false }
        waiting.task.cancel(); self.waiting = nil
        if isSlow { isSlow = false }
        return true
    }

    // MARK: 改动磁盘

    var isWorking: Bool { work != nil }
    /// 做完留在面板里：底栏写结果与「撤销」，那一行写成已处理，除非结果说它还能用。
    /// 一次只做一件：正在做别的时返回 false，什么也不动。
    /// - Parameter isQuiet: 先不写「正在…」，等 `showWork()`：文件夹还没选好。
    @discardableResult func change(_ action: SearchResult.Action, of row: RowID?, isQuiet: Bool = false, _ body: @escaping @MainActor () async throws(ActionError) -> SearchOutcome) -> Bool {
        guard !isWorking else { return false }
        pages = []
        start(action.progressTitle ?? tr("正在处理"), isQuiet: isQuiet) { [weak self] in
            do throws(ActionError) {
                let done = try await body()
                return { [weak self] isHere in
                    guard let self else { return }
                    guard isHere else { return tell(done, false) }
                    if let row, !done.keepsRow { marks[row] = .done }
                    outcome = Outcome(text: done.text, row: row, undo: done.undo)
                    say(done.text); rebuild()
                    sources.forEach(greetAgain)   // 移走、改名的可能是固定的，或固定的在它里面
                }
            } catch { return { self?.report(error, action.failureTitle ?? tr("没有完成"), isHere: $0) } }
        }
        onChange()
        return true
    }
    func undo() {
        guard work == nil, let outcome, let undo = outcome.undo else { return }
        start(tr("正在撤销")) { [weak self] in
            do throws(ActionError) {
                try await undo()
                return { [weak self] isHere in
                    guard let self, isHere else { return }
                    if let row = outcome.row, case .done = marks[row] { marks[row] = nil }   // 复制后原件又不见了的，还是灰的
                    self.outcome = nil
                    say(tr("已撤销")); rebuild()
                    if let row = outcome.row { askAgain(row.source) }   // 来源可能已经把它撤下了
                }
            } catch { return { self?.report(error, nil, isHere: $0) } }   // 它现在在哪，原因里说了
        }
    }
    /// 要说给用户听的原因。自己取消的、组件已经交代过的为 nil。
    static func reason(for error: ActionError, in catalog: Catalog) -> String? {
        if error == .cancelled { return nil }
        if case .failed(.told, _) = error { return nil }
        return FailureNotice.text(for: error, in: catalog)
    }
    /// 没做成的原因写在底栏：弹窗会让面板失去键盘而收起。
    func report(_ error: ActionError, _ title: String?, isHere: Bool = true) {
        guard let reason = Self.reason(for: error, in: center.catalog) else { return onChange() }
        let text = title.map { tr("\($0)：\(reason)") } ?? reason
        guard isHere else { return tell(SearchOutcome(text: text), true) }
        outcome = Outcome(text: text)
        say(text); onChange()
    }
    private func start(_ title: String, isQuiet: Bool = false, _ body: @escaping @MainActor () async -> (@MainActor (_ isHere: Bool) -> Void)) {
        lastID += 1
        let id = lastID
        work = Work(id: id, title: title, task: Task { [weak self] in
            let finish = await body()
            let isHere = self?.work?.id == id   // 收起后又打开的不算
            if isHere { self?.work = nil }
            finish(isHere)
        })
        if isQuiet { return }
        // 一下就做完的不闪。
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            if self?.work?.id == id { self?.showWork() }
        }
    }
    func showWork() { if work?.isShown == false { work?.isShown = true; onChange() } }
    /// 取消正在做的。没有在做，或已经取消过、还没停下来时返回 false。
    @discardableResult func cancelWork() -> Bool {
        guard let work, !work.isCancelled else { return false }
        self.work?.isCancelled = true
        work.task.cancel()
        return true
    }

    /// 回车会执行的动作。没有选中，或对象、动作已失效时为 nil。
    var pending: SearchResult.Action? {
        if openControl != nil { return actionIndex.map { actions[$0] } }
        guard let selected, unavailable == nil || isActionsOpen && !selected.leftover.isEmpty else { return nil }
        guard isActionsOpen else { return selected.item.actions.first }
        return actionIndex.map { actions[$0] }
    }
    /// 选中的条目上，这个按键对应的动作（规格第 4 节「按键在哪里有效」）。不带 ⌘⌥⌃ 的键平时是在打字，只有动作层展开、还没打字时才算。
    func action(for key: KeyCombo) -> SearchResult.Action? {
        guard !Self.ownKeys.contains(key), let selected, selected.unavailable == nil else { return nil }
        guard isActionsOpen else { return key == Self.enterKey ? nil : Self.listed(key, on: selected) }
        return Self.isTyping(key) && isFiltering ? nil : allActions.first { $0.key == key }
    }
    /// 右键菜单里这个动作后面写的键：动作层收着时，在这一行上按它真的会做这件事才有。
    func menuKey(of action: SearchResult.Action, on row: Row) -> KeyCombo? {
        guard let key = action.key, Self.listed(key, on: row)?.id == action.id, key != Self.enterKey || entrance(of: row) != nil else { return nil }
        return key
    }
    /// 动作层收着时，这个键归这一行的哪个动作。
    private static func listed(_ key: KeyCombo, on row: Row) -> SearchResult.Action? {
        guard !ownKeys.contains(key), !isTyping(key), row.unavailable == nil else { return nil }
        return row.item.actions.first { $0.key == key && !$0.needsLayer }
    }
    private static func isTyping(_ key: KeyCombo) -> Bool { key.modifiers.isDisjoint(with: [.command, .option, .control]) || key == deleteLine }
    /// ⌘⌫ 在输入框里是删到行首。
    private static let deleteLine = KeyCombo(51, .command)
    /// 动作层收着时进文件夹由面板自己做：会念去了哪里，按住不放接着往里走。
    private static let enterKey = KeyCombo(125, .command)
    /// 执行、返回、上下选择、换模式由面板自己用，条目写了也不算。
    private static let ownKeys: Set<KeyCombo> = [KeyCombo(36), KeyCombo(53), KeyCombo(125), KeyCombo(126), KeyCombo(48), KeyCombo(48, .shift)]
}
