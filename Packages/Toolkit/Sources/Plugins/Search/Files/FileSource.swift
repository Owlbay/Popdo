import Contracts
import Foundation
import SearchCommon

/// 对一次请求的全部答复：几路结果各自到达，每到一批就合起来整份交给面板。
@MainActor final class FileSearch {
    enum Mode: Equatable {
        case files
        /// 写了目录线索还没写文件名：列出目录本身（FIL-03）。
        case folders
        /// 正在「换个目录…」；带着原来的文字。
        case choosing(String)
    }
    enum Step { case index, names, contents, itself }

    let request: SearchRequest, query: FileQuery, mode: Mode
    let settings: FilesSettings
    /// 各目录的状态。撤权没有通知，可能查到一半才发现，所以收到索引的答复时换成那时的。
    private(set) var places: FilePlaces, roots: [RootStatus]
    let hasIndex: Bool
    /// 限定的确切目录现在在哪里；所在的盘不在线时没有。
    let place: String?
    private let update: @MainActor (SearchBatch) -> Void

    private(set) var found = FileMerge(), answer = IndexAnswer()
    private(set) var pending: Set<Step> = []
    /// 范围里有系统索引的目录；没问过是 nil。
    var indexed: [String]?
    var contentsFailed = false
    private(set) var failure: ActionError?
    private(set) var gone: Set<String> = []

    init(_ request: SearchRequest, settings: FilesSettings, roots: [RootStatus]?, update: @escaping @MainActor (SearchBatch) -> Void) {
        self.request = request; self.settings = settings; self.update = update
        hasIndex = roots != nil; self.roots = roots ?? []
        places = FilePlaces(settings, roots)

        var query = FileQuery(request)
        let choosing = request.tokens.lazy.compactMap(FileToken.init).compactMap { if case .choosing(let text) = $0 { text } else { nil } }.first
        if let choosing { mode = .choosing(choosing) } else { mode = query.words.isEmpty && query.extensions.isEmpty && (!query.folders.isEmpty || query.place != nil) ? .folders : .files }
        if mode != .files {
            query.onlyFolders = true
            if query.words.isEmpty, let last = query.folders.popLast() { query.words = [last] }
        }
        self.query = query
        if let wanted = query.place {
            if let root = wanted.root { place = places.root(root).map { wanted.path.isEmpty ? $0.path : ($0.path as NSString).appendingPathComponent(wanted.path) } } else { place = wanted.path }
        } else { place = nil }
    }

    // MARK: 问哪几路

    /// 限定的目录还没有写别的条件，就列它自己。
    private var wantsItself: Bool { mode == .folders && query.words.isEmpty }
    /// 系统搜索要查的目录。限定的目录不在线时是空的。
    var scopes: [String] { query.place == nil ? places.scopes : place.map { [$0] } ?? [] }
    /// 单个字母在系统索引里的命中多到没有意义；独立索引照答。
    private var isTooShort: Bool { query.extensions.isEmpty && query.words.allSatisfy { $0.count == 1 && $0.allSatisfy(\.isASCII) } }
    /// 这个范围里有独立索引可问。
    private var asksIndex: Bool { hasIndex && !roots.isEmpty && query.place.map { $0.root != nil } ?? true }
    /// 这个范围完全没有系统索引。
    private var isSystemOff: Bool { indexed?.isEmpty == true }
    /// 没有限定目录，个人目录却哪一路都没查到：没有系统索引，也不在已添加的目录里。
    private var missesHome: Bool { query.place == nil && indexed?.contains(FilePlaces.home) == false && places.root(of: FilePlaces.home) == nil }
    var searchesContents: Bool { settings.searchesContent && mode == .files }

    func plan() -> Set<Step> {
        if wantsItself { pending = place == nil ? [] : [.itself]; return pending }
        guard query.isSearchable else { return [] }
        if asksIndex { pending.insert(.index) }
        if !scopes.isEmpty, !isTooShort { pending.insert(.names); if searchesContents, !query.words.isEmpty { pending.insert(.contents) } }
        return pending
    }

    // MARK: 收结果

    func add(_ hits: [FileHit]) { found.add(hits.filter { !places.isHidden($0.path) }) }
    /// - Parameter now: 答复之后各目录的状态。没有命中的目录撤了权，答复里不会单独说。
    func accept(_ answer: IndexAnswer, roots now: [RootStatus]) {
        self.answer = answer
        roots = now.map { root in
            var root = root
            root.display = answer.hidden[root.id] ?? root.display
            return root
        }
        places = FilePlaces(settings, roots)
        found.remove { places.isHidden($0) }
        // 刚改过的「不查找」当场生效，不等索引对完账。隐藏标志它自己记着。
        let excludes = ExcludeFilter(settings.excludes, off: settings.offCacheGroups)
        found.add(answer.hits.filter { hit in excludes.allows(hit.path, under: places.base(of: hit.path, in: place), isFolder: hit.kind == .folder) { _ in false } })
    }
    func fail(_ error: ActionError) { failure = failure ?? error }
    func finish(_ steps: Step...) { pending.subtract(steps) }
    func markGone(_ path: String) { gone.insert(path) }

    /// - Parameter actions: 这一行的动作。
    func publish(_ actions: Actions) {
        let isDone = pending.isEmpty
        var items = found.sorted().map { hit in FileRows.row(hit, in: places, isGone: gone.contains(hit.path), actions: actions.row(hit)) }
        if case .choosing = mode { items = chosenRoots(actions) + items.filter { item in !places.isRoot(item.id) } }
        let isEmpty = isDone && items.isEmpty
        update(SearchBatch(items: items, unlisted: found.paths.subtracting(gone).subtracting(items.map(\.id)), isFinal: isDone, notices: notices(actions, isEmpty: isEmpty), controls: controls(actions, isEmpty: isEmpty),
                           status: status, emptyActions: isEmpty ? emptyActions(actions) : [], failure: isDone ? failure : nil))
    }
    @MainActor struct Actions {
        var row: (FileHit) -> [SearchResult.Action]
        var setContents: @MainActor @Sendable (Bool) -> Void
        var openFolders: SearchResult.Action, addFolder: SearchResult.Action
        var resume: (RootStatus) -> SearchResult.Action
    }

    private var status: String? {
        if pending.contains(.contents) { return "正在查正文" }
        return mode == .folders ? "接着输入文件名" : nil
    }
    /// 正在选目录时没输入字就列全部已添加的，输入了就从里面挑。
    private func chosenRoots(_ actions: Actions) -> [SearchResult] {
        let matcher = FileMatcher(query)
        return roots.filter { !$0.display.hidesResults && (query.words.isEmpty || matcher.level(Names.key($0.title)) != nil && query.folders.isEmpty) }.compactMap { root in
            guard let path = root.path else { return nil }
            var row = FileRows.row(FileHit(path: path, kind: .folder, level: matcher.level(Names.key(root.title)) ?? 3), in: places, isGone: false, actions: actions.row(FileHit(path: path, kind: .folder, level: 3)))
            row.title = root.title
            row.subtitle = places.location(of: path)
            return row
        }
    }
    private func controls(_ actions: Actions, isEmpty: Bool) -> [SearchControl] {
        if case .choosing = mode { return [] }
        let isOn = settings.searchesContent
        // 关着时只在没有结果、打开它可能有用时才出现。
        guard isOn || isEmpty && mode == .files && !query.words.isEmpty else { return [] }
        return [SearchControl(id: "contents", title: "正文", isOn: isOn) { actions.setContents(!isOn) }]
    }
    private func notices(_ actions: Actions, isEmpty: Bool) -> [SearchNotice] {
        var notices: [SearchNotice] = []
        if isSystemOff, !asksIndex {
            notices.append(hasIndex ? SearchNotice(id: "system", text: "系统搜索没开，添加目录后可按文件名查找", button: actions.addFolder) : SearchNotice(id: "system", text: "系统搜索没开"))
        } else if missesHome, isEmpty {
            // 有结果时不说，免得每次都冒出来；没有结果时不能说成没有这个文件（HST-05）。
            notices.append(SearchNotice(id: "system", text: "系统搜索没开，只找了已添加的目录", button: hasIndex ? actions.addFolder : nil))
        } else if searchesContents, isSystemOff || contentsFailed {
            // 改写成原样就会重查，查之前会再问一次有没有系统索引。
            notices.append(SearchNotice(id: "contents", text: "现在查不了正文，文件名仍可搜索",
                                        button: SearchResult.Action(id: "retry", title: "重试", symbol: "arrow.clockwise", effect: .rewrite(text: request.text, tokens: request.tokens))))
        }
        for root in roots {
            // 限定在一个查不了的目录里时，不管它有没有命中都要说。
            let hidden = answer.hidden[root.id] ?? (query.place?.root == root.id && root.display.hidesResults ? root.display : nil)
            switch hidden {
            case .offline: notices.append(SearchNotice(id: "root.\(root.id)", text: "\(root.title)未连接", symbol: "externaldrive", button: actions.openFolders))
            case .missing: notices.append(SearchNotice(id: "root.\(root.id)", text: "\(root.title)不见了", button: actions.openFolders))
            case .some: notices.append(SearchNotice(id: "root.\(root.id)", text: "\(root.title)无权访问", button: actions.openFolders))
            case nil:
                if answer.stopped.contains(root.id) { notices.append(SearchNotice(id: "root.\(root.id)", text: "\(root.title)的索引停了，结果可能不全", button: actions.openFolders)) }
                else if answer.stale.contains(root.id) { notices.append(SearchNotice(id: "root.\(root.id)", text: "\(root.title)已暂停，结果可能过期", button: actions.resume(root))) }
                else if answer.incomplete.contains(root.id) { notices.append(SearchNotice(id: "root.\(root.id)", text: "\(root.title)还没扫描完，结果可能不全")) }
            }
        }
        return notices
    }
    private func emptyActions(_ actions: Actions) -> [SearchResult.Action] {
        if case .choosing = mode { return roots.isEmpty && hasIndex ? [actions.addFolder] : [] }
        // `query` 里目录线索可能已经当成要找的词，所以看原来写的。
        let written = FileQuery(request)
        if written.isPlain { return [] }
        let text = (written.words + written.excluded.map { "-\($0)" } + written.extensions.map { "ext:\($0)" }).joined(separator: " ")
        return [SearchResult.Action(id: "clear", title: "清除筛选", symbol: "xmark", effect: .rewrite(text: written.words.joined(separator: " "), tokens: [])),
                SearchResult.Action(id: "choose", title: "换个目录…", symbol: "folder", effect: .rewrite(text: "", tokens: [FileToken.choosing(text: text).token]))]
    }

    /// 只在这个目录里接着找：把目录标签换成确切的这一个，后缀与排除词留着；正在换目录时放回原来的文字。
    func narrowed(to path: String) -> SearchResult.Action.Effect {
        let root = places.root(of: path)
        let place = FileQuery.Place(root: root?.id, path: root.map { String(path.dropFirst($0.path.count).drop { $0 == "/" }) } ?? path)
        let token = FileToken.place(place).token(title: path == root?.path ? root?.title : nil)
        if case .choosing(let text) = mode {
            let lifted = FileQuery.lift(text + " ") ?? ([], text)
            return .rewrite(text: lifted.rest.trimmingCharacters(in: .whitespaces), tokens: [token] + lifted.tokens)
        }
        let kept = request.tokens.filter { if case .suffix? = FileToken($0) { true } else { false } }
        return .rewrite(text: FileQuery(request).excluded.map { "-\($0)" }.joined(separator: " "), tokens: [token] + kept)
    }
}
