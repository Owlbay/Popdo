import Contracts
import Foundation
import SearchCommon
import Words

/// 对一次请求的全部答复：几路结果各自到达，每到一批就合起来整份交给面板。
@MainActor final class FileSearch {
    enum Mode: Equatable {
        case files
        /// 写了目录线索还没写文件名：列出目录本身（FIL-03）。
        case folders
        /// 在一个确切的文件夹里：列它里面的东西。
        case browsing
        /// 正在「换个目录…」；带着原来的文字。
        case choosing(String)
        /// 只看用户点名的这一个：不问索引与系统搜索，不看它所在的文件夹，「不查找」与内置规则都不套。
        case only(String)
        /// 什么都没写：「文件夹」列几个去处，「文件」与两类都要的列最近打开的。
        case spots, blank
        /// 刚打开，「全部」里还没写字：只看要不要请用户选几个文件夹。
        case start
        /// 问的是「应用」，又不在文件夹里：那是应用来源的事，答空。要的几类里没有本来源的也是。
        case idle
    }
    /// `places`：别的都没找到，去问还有哪些地方没查。
    enum Step { case index, names, contents, level, walk, skipped, spots, opened, aliases, places, only }

    let request: SearchRequest, query: FileQuery, mode: Mode
    let settings: FilesSettings
    /// 这次查询开始时的打开次数。
    let opens: OpenRanks
    /// 固定的。在这次查询里固定、取消了就换成新的，再发布一次。
    var pins: [PinnedFile] { didSet { found.pinned = Set(pins.map(\.place.path)) } }
    /// 要找的字靠别名对得上的文件夹，各是第几级。
    let named: [(alias: FolderAlias, level: Int)]
    /// 其中找到了的，路径对别名：行尾画它。别名改了、清了就去掉。
    private var aliases: [String: String] = [:]
    /// 各目录的状态。撤权没有通知，可能查到一半才发现，所以收到索引的答复时换成那时的。
    private(set) var places: FilePlaces, roots: [RootStatus]
    let hasIndex: Bool
    /// 正在浏览的文件夹。读到以前是用户写的那个，读到以后是真实路径；所在的盘不在线时没有。
    private(set) var place: String?
    let update: @MainActor (SearchBatch) -> Void

    private(set) var level: FolderLevel?
    /// 这一层里符合条件的，已经排好。
    private var here: [String] = []
    /// 这一层里上一次查询列着过的名称：「看所在的文件夹」进来的，排在上限以外也要选得到它。
    var keeping: Set<String> = []
    /// 这一层没列全。
    private var isCut = false
    private var unreadable: FolderLook?
    private(set) var found: FileMerge, answer = IndexAnswer()
    private var hasAnswer = false
    private(set) var pending: Set<Step> = []
    /// 范围里有系统索引的目录；没问过是 nil。
    var indexed: [String]?
    var contentsFailed = false
    /// 系统搜索里这几类没给全。
    private var cut: Set<SearchCategory> = []
    /// 当场往下找，没找完。
    private var isPartial = false, hasWalked = false
    private var skipped: [FileHit] = []
    /// 系统搜索给了、却被内置规则略过的。
    var skippedBySystem: [FileHit] = []
    /// 只因为内置规则才找不到的文件夹，可以单独添加成搜索目录。
    var cached: Set<String> = []
    /// 系统搜索给了、名称却写在用户的「不查找」里的。索引里没有它们。
    var blocked: [FileHit] = []
    /// 这次查询里刚加进目录清单的，状态还没跟上。
    var added: [String] = []
    /// 点过「列出来」。
    private var listsSkipped = false
    var showsFragments = false, expandsScope = false
    private var fragments: Set<String> = []
    /// 插着的盘、iCloud 云盘、网盘。去处与没有结果时才问，没问到以前是空的。
    var ready = ReadyPlaces()
    private var volumes: [String] { ready.volumes }
    private var hasCloud: Bool { ready.hasCloud }
    private(set) var failure: ActionError?
    /// 点名的那一个哪里不对。没看到它的，整行不能用；看到了却读不了的，只写在行尾，动作照列。
    var trouble: String?

    init(_ request: SearchRequest, settings: FilesSettings, roots: [RootStatus]?, update: @escaping @MainActor (SearchBatch) -> Void) {
        self.request = request; self.settings = settings; self.update = update
        opens = settings.opens.ranks()
        hasIndex = roots != nil; self.roots = roots ?? []
        places = FilePlaces(settings, Self.isStart(request) ? nil : roots)   // 刚打开时没问过索引，照设置里记的位置

        var query = FileQuery(request)
        let choosing = request.tokens.lazy.compactMap(FileToken.init).compactMap { if case .choosing(let text) = $0 { text } else { nil } }.first
        if let path = Self.only(request) {
            mode = .only(path); query = FileQuery()   // 问的是哪一类都答它
        } else if Self.isElsewhere(request) { mode = .idle } else if let choosing {
            mode = .choosing(choosing)
            // 筛选是留给选好以后用的，不拿来挑文件夹。
            query.extensions = []; query.types = []; query.periods = []; query.sizes = []; query.place = nil
        } else if query.place != nil {
            mode = .browsing
            if request.category == .apps { query.category = .apps }   // 只有这里的应用归本来源
            // 两类都要的在这里不另筛，应用也列：进了文件夹看的是里面的全部东西。
        } else if Self.isStart(request) { mode = .start } else if request.category == .apps || Self.isScope(of: request, outside: [.folders, .files]) { mode = .idle }
        else if request.tokens.isEmpty, request.text.allSatisfy(\.isWhitespace), query.category != nil || request.scope != nil { mode = query.category == .folders ? .spots : .blank }
        else { mode = query.words.isEmpty && !query.hasFilters && !query.folders.isEmpty && query.category != .files ? .folders : .files }
        if mode == .folders || choosing != nil {
            query.onlyFolders = true
            if query.words.isEmpty, let last = query.folders.popLast() { query.words = [last] }
        }
        if settings.hidesGenerated, mode == .files, query.place == nil { query.hideGeneratedFiles() }
        self.query = query
        let scoped = settings.source == .indexOnly && mode != .browsing
        let locations = places
        func allowed(_ path: String) -> Bool { !scoped || locations.includes(path) }
        pins = settings.pins.filter { allowed($0.place.path) }
        named = Self.named(settings.aliases.filter { allowed($0.place.path) }, query)
        found = FileMerge(pinned: Set(pins.map(\.place.path)), opens: opens, isByTime: query.isByTime, relevance: FileRelevance(query, in: places))
        guard let wanted = query.place else { return }
        guard let id = wanted.root else { place = wanted.path; return }
        if let root = places.root(id) { place = wanted.path.isEmpty ? root.path : (root.path as NSString).appendingPathComponent(wanted.path) } else {
            unreadable = switch self.roots.first(where: { $0.id == id })?.display { case .offline: .offline; case .denied: .denied; default: .missing }
        }
    }

    /// 只看哪一个；先过一遍 `settled`。
    static func only(_ request: SearchRequest) -> String? { request.tokens.lazy.compactMap(FileToken.init).compactMap { if case .only(let path) = $0 { path } else { nil } }.first }
    /// 只看一个文件时又写了字、又有别的条件：当作没有那个标签，就是一次普通搜索。
    static func settled(_ request: SearchRequest) -> SearchRequest {
        let others = request.tokens.filter { if case .only? = FileToken($0) { false } else { true } }
        if others.count == request.tokens.count || others.isEmpty && request.text.allSatisfy(\.isWhitespace) { return request }
        return SearchRequest(session: request.session, text: request.text, tokens: others, category: request.category, scope: request.scope)
    }
    static func isStart(_ request: SearchRequest) -> Bool { request.isAll && request.tokens.isEmpty && request.text.allSatisfy(\.isWhitespace) }
    /// 要的几类里没有一类是本来源的：当场答零条，索引也不必建。
    static func isElsewhere(_ request: SearchRequest) -> Bool { isScope(of: request, outside: [.apps, .folders, .files]) }
    private static func isScope(of request: SearchRequest, outside own: Set<SearchCategory>) -> Bool { request.category == nil && request.scope?.isDisjoint(with: own) == true }

    // MARK: 问哪几路

    /// 系统搜索要查的目录。
    var scopes: [String] { mode == .browsing ? place.map { [$0] } ?? [] : places.scopes }
    /// 单个字母在系统索引里的命中多到没有意义；独立索引照答。
    var isTooShort: Bool { !query.hasFilters && query.words.allSatisfy { $0.count == 1 && $0.allSatisfy(\.isASCII) } }
    /// 要找的、要排除的都没写。
    private var hasNoText: Bool { query.words.isEmpty && query.excluded.isEmpty }
    /// 没有写字也没有筛选：全都要。
    private var isBare: Bool { hasNoText && !query.hasFilters }
    /// 以点开头写的，是找这一层的隐藏项。
    private var wantsHidden: Bool { request.text.hasPrefix(".") }
    /// 浏览时连更深的一起找。只写了排除词不算，那等于列出全部文件。
    private var goesDeeper: Bool { !settings.staysOnLevel && !wantsHidden && (!query.words.isEmpty || query.hasFilters) }
    /// 这个范围里有独立索引可问。
    private var asksIndex: Bool { hasIndex && !roots.isEmpty && query.category != .apps && /* 索引不收应用 */ (mode != .browsing || indexPlace != nil) }
    private var indexPlace: FileQuery.Place? {
        place.flatMap { place in places.root(of: place).map { .init(root: $0.id, path: String(place.dropFirst($0.path.count).drop { $0 == "/" })) } }
    }
    /// 索引只认已添加的目录加相对路径。
    var indexQuery: FileQuery { var query = query; if mode == .browsing { query.place = indexPlace }; return query }
    /// 这个范围完全没有系统索引。
    private var isSystemOff: Bool { indexed?.isEmpty == true }
    /// 没有限定目录，个人目录却哪一路都没查到：没有系统索引，也不在已添加的目录里。
    private var missesHome: Bool { mode != .browsing && indexed?.contains(FilePlaces.home) == false && places.root(of: FilePlaces.home) == nil }
    var usesSystem: Bool { settings.source != .indexOnly }
    /// 只看已经通过排除规则、权限和类别检查的独立索引命中，最近使用记录不算。
    var hasEnoughLocalNames: Bool {
        guard settings.source == .indexFirst else { return false }
        return answer.hits.lazy.filter { self.found[$0.path] != nil && !self.found.isFragment($0) }.prefix(3).count == 3
    }
    var searchesContents: Bool { usesSystem && settings.searchesContent && (mode == .files || mode == .browsing) && mayHaveContents && !query.words.isEmpty }
    /// 文件夹与应用没有正文可查。
    private var mayHaveContents: Bool { query.category == nil || query.category == .files }
    /// 从没选过目录、系统搜索又没开，要请用户选几个。
    var needsFolders: Bool { mayNeedFolders && isSystemOff }
    /// 只差系统搜索开没开。看的都是偏好。
    var mayNeedFolders: Bool { usesSystem && mode != .browsing && hasIndex && roots.isEmpty && settings.roots.isEmpty && (!request.isAll || !settings.hasDeclinedFolders) }
    /// 要几类的、还没写字：一个最近打开过的也没有时，就请用户选目录。
    var offersFolders: Bool { mode == .blank && request.scope != nil && mayNeedFolders }
    /// 打开过的真的都看过了，不是等得太久先算答完。没看完就说不准有没有，不出卡，免得一闪又撤掉。
    var hasSeenOpened = false

    func plan() -> Set<Step> {
        switch mode {
        case .idle: return []
        case .only: pending = [.only]; return pending
        case .start: if mayNeedFolders, indexed == nil { pending = [.names] }; return pending
        case .blank: if offersFolders { pending = [.names] }   // 太短，只看系统搜索开没开，不真去查
        case .spots: if usesSystem { pending = [.spots] }
        case .browsing: if unreadable == nil { pending = goesDeeper ? [.level, .index, .names, .walk] : [.level] }
        case .files, .folders, .choosing:
            guard query.isSearchable else { return [] }
            if asksIndex { pending.insert(.index) }
            // 太短的不查，但一个目录都没有时仍要知道系统搜索开没开。
            if !isTooShort || roots.isEmpty { pending.insert(.names) }
            if asksSkipped { pending.insert(.skipped) }
            if usesSystem, !isChoosing, !isTooShort { pending.insert(.places) }
        }
        if !usesSystem { pending.remove(.names); pending.remove(.walk) }
        if !known.isEmpty, mode != .browsing || goesDeeper && unreadable == nil { pending.insert(.opened) }
        if pending.contains(.names), !isTooShort, searchesContents { pending.insert(.contents) }
        if !named.isEmpty, mode != .browsing || goesDeeper && unreadable == nil { pending.insert(.aliases) }
        return pending
    }
    /// 比法与应用的别名一样：几个词都要命中，级别取最差的一个；整句另比一次。名称自己就对得上、不比别名差的，不算靠别名。
    private static func named(_ aliases: [FolderAlias], _ query: FileQuery) -> [(alias: FolderAlias, level: Int)] {
        let needles = query.words.map(query.needle), whole = needles.joined(separator: " ")
        if aliases.isEmpty || needles.isEmpty || query.category == .files || query.category == .apps { return [] }
        let matcher = FileMatcher(query)
        return aliases.compactMap { alias in
            let own = Names.key(alias.alias)
            if !needles.contains(where: { Names.level(own, $0) != nil }) { return nil }
            let name = Names.key((alias.place.path as NSString).lastPathComponent), each = needles.map { needle in [own, name].compactMap { Names.level($0, needle) }.min() }
            let level = [Names.level(own, whole), each.contains(nil) ? nil : each.compactMap(\.self).max()].compactMap(\.self).min()
            return level.flatMap { $0 < matcher.level(name) ?? .max && matcher.accepts(name) ? (alias, $0) : nil }
        }
    }
    /// 收下靠别名找到的一个。用户自己点名要的，不套「不查找」与内置规则；别的条件照看。
    /// - Returns: 列不列它。
    func add(_ hit: FileHit, alias: String) -> Bool {
        let path = hit.path, folder = level?.contents.path, matcher = FileMatcher(query)
        guard hit.category == .folders, allowsSuggestion(path), folder.map({ path != $0 && FilePlaces.contains(path, in: $0) }) ?? true,
              matcher.passes(hit.name, hit.kind, modified: hit.modified, size: hit.size), query.folders.isEmpty || matcher.accepts(ancestors: places.ancestors(of: path, from: folder).map { $0.map(Names.key) }) else { return false }
        aliases[path] = alias
        found.add([hit])
        return true
    }
    /// 正显示着的时候改了别名。这一行留着，等重查才走。
    func forgetAlias(of path: String) { aliases[path] = nil }
    /// 刚在这里放回、改名、移动到的位置，索引与系统搜索可能还不知道。`placedByText` 是其中原来只有正文对得上的。
    var placed: Set<String> = [], placedByText: Set<String> = []
    private func allowsSuggestion(_ path: String) -> Bool {
        if usesSystem || mode == .browsing { return !places.isHidden(path) }
        return places.includes(path)
    }
    /// 自己去看一眼的：打开过的、固定的与刚放好的。`id` 见 `FileHit.openID`，nil 是只认位置。
    var known: [(path: String, id: String?)] {
        if mode == .spots { return [] }
        let recent = opens.recent.filter { allowsSuggestion($0.path) }.map { (path: $0.path, id: $0.id ?? "") }
        if mode == .blank { return recent }
        // 只写条件时不看打开过的与固定的。
        let moved = placed.filter { allowsSuggestion($0) }
        let own = query.words.isEmpty ? moved : moved.union(pins.map(\.place.path))
        return own.map { (path: $0, id: nil) } + (query.words.isEmpty ? [] : recent.filter { !own.contains($0.path) })
    }
    /// 读到了这一层以后，哪几路还问得成。
    var asksIndexNow: Bool { pending.contains(.index) && asksIndex }
    /// 系统搜索里没有这个文件夹，可以当场往下找。
    var canWalk: Bool {
        guard pending.contains(.walk), !hasEnoughLocalNames, !isTooShort, let level else { return false }
        // 点开头的文件夹里面，系统搜索多半不收，却不会说。
        return indexed?.isEmpty != false || level.contents.path.contains("/.")
    }
    /// 索引答得再肯定也不含应用。没有系统搜索时，要另外往下找一遍；筛选只要别的，就不必找。
    var missesApps: Bool { query.category == nil && query.types.isEmpty && query.sizes.isEmpty && (query.extensions.isEmpty || query.extensions.contains { $0.lowercased() == "app" }) }
    /// 索引答得上来。这个文件夹本身被规则略过了的，它答的「没有」不算数，见 `FilesComponent.goDeeper`。
    var isAnswered: Bool { hasAnswer && (!answer.hits.isEmpty || !answer.counts.isEmpty && answer.counts.values.allSatisfy(\.isExact)) }
    /// 还没扫完，过一会儿再问能多出来。
    var isIncomplete: Bool { hasAnswer && !answer.incomplete.isEmpty && !pending.contains(.index) }

    // MARK: 收结果

    /// 打开了要浏览的文件夹。
    /// - Parameter leading: 见 `FolderLevel.leading`。
    func open(_ look: FolderLook, hits: [FileHit], isCut: Bool = false, leading: Set<String> = []) {
        switch look {
        case .found(let contents):
            place = contents.path; level = FolderLevel(contents); level?.leading = leading
            here = hits.map(\.path); found.add(hits)
            self.isCut = isCut || contents.isCut && isBare
        case .remote(let path): place = path; unreadable = look
        case .missing, .denied, .offline: unreadable = look
        }
        placeToken = place.map { FileToken.place(.init(root: nil, path: $0)).token }
        if unreadable != nil { pending = [] }
    }
    /// 才知道这一层里哪些链接指向文件夹：重新归类。
    func relist(_ hits: [FileHit], isCut: Bool, leading: Set<String>) {
        level?.leading = leading
        let gone = Set(here).subtracting(hits.map(\.path))
        found.remove(gone.contains)
        here = hits.map(\.path); found.add(hits)
        self.isCut = isCut || level?.contents.isCut == true && isBare
    }
    /// 这一层里哪些文件夹被规则略过。
    func mark(_ skipped: Set<String>) { level?.skipped = skipped }
    func hits(in level: FolderLevel, _ keys: NameKeys) -> @Sendable () -> (shown: [FileHit], isCut: Bool) {
        let query = query, isBare = isBare, showsHidden = wantsHidden, byTime = sortsByTime(level.contents.path), keeping = keeping
        return { level.hits(query, isBare: isBare, showsHidden: showsHidden, byTime: byTime, keeping: keeping, keys) }
    }
    private func sortsByTime(_ folder: String) -> Bool { hasNoText && settings.sortsByTime(folder) }

    /// - Parameter leading: 其中指向文件夹的链接，绝对路径。晚一步才知道时再来一次。
    func add(_ hits: [FileHit], cut: Set<SearchCategory> = [], leading: Set<String> = []) {
        found.add(hits.filter { isNamed || allowsSuggestion($0.path) && fits($0) }.map { hit in
            var hit = hit
            hit.leadsToFolder = hit.leadsToFolder || leading.contains(hit.path)
            return hit
        }); self.cut.formUnion(cut)
        // 先到的那一路可能不知道链接指向哪里，所以合起来再看归不归这一类。
        let strays = Set(hits.lazy.map(\.path).filter { path in self.found[path].map { !self.isWanted($0.category) } ?? false })
        if !strays.isEmpty { found.remove(strays.contains) }
    }
    /// 不在文件夹里时，应用归应用来源。
    private func isWanted(_ category: SearchCategory) -> Bool { query.category.map { $0 == category } ?? (category != .apps || mode == .browsing || isNamed) }
    /// 只看用户点名的那一个，应用也归这里答。
    var isNamed: Bool { if case .only = mode { true } else { false } }
    /// 就在这一层的，以现读到的为准：索引、系统搜索可能还记着已经删掉的。
    private func fits(_ hit: FileHit) -> Bool {
        guard let level, (hit.path as NSString).deletingLastPathComponent == level.contents.path else { return true }
        return level.mayHave(hit.name)
    }
    /// - Parameters:
    ///   - now: 答复之后各目录的状态。没有命中的目录撤了权，答复里不会单独说。
    ///   - leading: 答复里指向文件夹的链接，绝对路径。
    func accept(_ answer: IndexAnswer, roots now: [RootStatus], leading: Set<String>) {
        self.answer = answer; hasAnswer = true
        roots = now.map { root in
            var root = root
            root.display = answer.hidden[root.id] ?? root.display
            return root
        }
        places = FilePlaces(settings, roots)
        found.remove { places.isHidden($0) }
        if answer.links.count >= FileMerge.kept { cut.insert(.folders) }
        take(answer.hits + answer.links, leading: leading)
    }
    /// 收下索引答的。
    func take(_ hits: [FileHit], leading: Set<String>) {
        // 刚改过的「不查找」当场生效，不等索引对完账。隐藏标志它自己记着。
        let excludes = ExcludeFilter(settings.excludes, off: settings.offCacheGroups), place = level?.contents.path
        add(hits.filter { hit in excludes.allows(hit.path, under: places.base(of: hit.path, in: place), isFolder: hit.kind == .folder) { _ in false } }, leading: leading)
    }
    func finishWalk(isComplete: Bool) { isPartial = !isComplete; hasWalked = true }
    /// 没有别的文件夹命中时，要看看是不是有同名的被内置规则略过了。
    var asksSkipped: Bool { mode == .files && query.category != .files && query.words.count == 1 }
    /// 略过的里面名称正是这个的。
    func skip(_ hits: [FileHit]) { skipped = FileMerge(hits.filter { $0.level == 0 && !places.isHidden($0.path) }).sorted() }
    func listSkipped() { listsSkipped = true }
    var hasFolders: Bool { found.hasFolders }
    /// 要找的正是写在「不查找」里的名称，也没有别的文件夹：说有几个。
    private var tellsBlocked: Bool { asksSkipped && !blocked.isEmpty && !pending.contains(.skipped) && !hasFolders }
    /// 系统搜索不是每处都查了、没看完，或本来就不收（点开头的），只能说「以上」。
    private var knowsAllBlocked: Bool { indexed?.count == scopes.count && failure == nil && !cut.contains(.folders) && blocked.count < FileMerge.kept && blocked.first?.name.hasPrefix(".") == false }
    /// 能单独添加成搜索目录的：只因内置规则才被略过的，和不在任何已加目录里的。被「不查找」挡下的加了也搜不到。
    func isAddable(_ hit: FileHit) -> Bool {
        let path = hit.path
        if hit.category != .folders || added.contains(where: { FilePlaces.contains(path, in: $0) }) { return false }
        if cached.contains(path) { return true }
        if places.root(of: path) != nil || places.isHidden(path) || blocked.contains(where: { $0.path == path }) { return false }
        // 一层里可能有上千个：就在这一层的，规则已经看过了，只差它们共同的上级。
        guard let level else { return allows(path) }
        return isPlaceAllowed && (FilePlaces.isDirectly(path, in: level.contents.path) ? !level.skipped.contains(hit.name) : allows(path))
    }
    /// 正在浏览的这一层没被「不查找」挡下。先只照名称看，看过磁盘再换成准的。
    lazy var isPlaceAllowed = level.map { allows($0.contents.path) } ?? true
    private func allows(_ path: String) -> Bool { ExcludeFilter(settings.excludes).allows(path, under: places.base(of: path), isFolder: true) { _ in false } }
    func fail(_ error: ActionError) { failure = failure ?? error }
    /// 找到了就不必问哪里没查，不为它多等。
    func finish(_ steps: Step...) { pending.subtract(steps); if !isNothing { pending.remove(.places) } }
    var isNothing: Bool { found.count == 0 }

    // MARK: 所在的文件夹

    /// 下一次查的是 `folder` 这一层时要留住的名称。面板不说选中的是哪一行，直接在里面的都留着；还在同一层的照旧。
    func names(in folder: String) -> Set<String> {
        if mode == .browsing, place == folder { return keeping }
        let paths = Array(found.paths) + pins.map(\.place.path) + (skipped + blocked).map(\.path)
        return Set(paths.filter { FilePlaces.isDirectly($0, in: folder) }.map { ($0 as NSString).lastPathComponent })
    }
    /// 一层里可能有上千行同一个上级：造过的记着。
    private var containers: [String: SearchToken] = [:]
    /// 所在文件夹的位置标签。已在最外层的（个人、iCloud 云盘、磁盘根、别的盘的盘名）没有。
    func container(of path: String) -> SearchToken? {
        let parent = FilePlaces.parent(of: path)
        guard path != "/", path != FilePlaces.home, path != FolderNames.cloud, parent != "/Volumes" else { return nil }
        if let known = containers[parent] { return known }
        let token = FileToken.place(.init(root: nil, path: parent)).token
        containers[parent] = token
        return token
    }
    /// 「看所在的文件夹」。就在正浏览的这一层的不给。浏览中 ⌘↑ 是回上一级，面板又先问选中行的动作，所以那时一律不带键。
    func parentAction(for path: String) -> SearchResult.Action? {
        if mode == .browsing, let level, FilePlaces.isDirectly(path, in: level.contents.path) { return nil }
        guard let container = container(of: path) else { return nil }
        return SearchResult.Action(id: "container", title: RowWords.container, symbol: "folder", key: mode == .browsing ? nil : KeyCombo(126, .command),
                                   effect: .rewrite(text: "", tokens: [container] + filters))
    }

    // MARK: 交给面板

    @MainActor struct Actions {
        var row: (FileHit) -> [SearchResult.Action]
        /// 「固定」一组里的一行。
        var pinned: (PinnedFile) -> SearchResult
        var verify: (FileHit) -> @MainActor @Sendable () async -> String?
        /// 没问过这次的范围时，系统搜索开没开。答的是上次问到的，没问过是 nil；同时去问，变了会再发布一次。
        var isSystemOn: () -> Bool?
        /// 改完偏好，面板会重查。
        var edit: (@escaping @MainActor (inout FilesSettings) -> Void) -> Void
        var openFolders: SearchResult.Action, addFolder: SearchResult.Action, openRules: SearchResult.Action
        var resume: ([RootStatus]) -> SearchResult.Action
        var showInFinder: (String) -> SearchResult.Action
        /// 请用户选几个目录的那张卡。
        var setup: () -> SearchNotice
        var listSkipped: SearchResult.Action
    }
    /// 结果还在路上就先给：每打一个字「筛选」不闪一下，刚换到「文件」就按 ⌘F 也展得开。
    func publishControls(_ actions: Actions) { if showsFilter { update(SearchBatch(items: [], isFinal: false, controls: controls(actions))) } }
    func publish(_ actions: Actions) {
        let isDone = pending.isEmpty
        if mode == .idle, request.scope != nil { return update(SearchBatch(items: [], isFinal: true)) }
        if mode == .start { return update(SearchBatch(items: pins.map(actions.pinned), isFinal: isDone, notices: needsFolders ? [actions.setup()] : [])) }
        if let unreadable { return update(SearchBatch(items: [], isFinal: true, emptyActions: emptyActions(unreadable, actions), emptyText: Self.text(unreadable), place: movedPlace)) }
        var items = rows(actions)
        if listsSkipped { items += (blocked.isEmpty ? skipped : FileMerge(skipped + blocked).sorted()).map { FileRows.row($0, in: places, isSkipped: true, showsDate: false, actions: actions.row($0), verify: actions.verify($0), container: container(of: $0.path)) } }
        if !aliases.isEmpty { for index in items.indices { if let alias = aliases[items[index].id] { items[index].accessories.append(.tag(alias)) } } }
        if !pins.isEmpty {
            let dates = Dictionary(pins.map { ($0.place.path, $0.pinnedAt) }, uniquingKeysWith: { first, _ in first })
            for index in items.indices { if let date = dates[items[index].id] { items[index].pinnedAt = date; items[index].accessories.append(FileRows.pin) } }
        }
        let isEmpty = isDone && items.isEmpty
        update(SearchBatch(items: items, unlisted: found.paths.subtracting(items.map(\.id)), isFinal: isDone, notices: notices(actions, isEmpty: isEmpty), controls: controls(actions),
                           status: status(items), emptyActions: isEmpty ? emptyActions(actions) : [], failure: isDone ? failure : nil, counts: counts(items), emptyText: isEmpty ? emptyText : nil, place: movedPlace, missNotice: isEmpty ? missNotice(actions) : nil))
    }
    private func rows(_ actions: Actions) -> [SearchResult] {
        let skippedHere = Set(level.map { level in level.skipped.map { (level.contents.path as NSString).appendingPathComponent($0) } } ?? [])
        func row(_ hit: FileHit) -> SearchResult {
            FileRows.row(hit, in: places, place: level?.contents.path, isSkipped: skippedHere.contains(hit.path), enter: hit.category == .folders ? token(for: hit.path) : nil,
                         actions: actions.row(hit), verify: actions.verify(hit), container: container(of: hit.path))
        }
        switch mode {
        case .idle, .start: return []
        case .only(let path):
            guard let hit = found[path] else { return trouble.map { [Self.lost(path, $0, in: places)] } ?? [] }
            var row = row(hit)
            if let trouble { row.accessories.append(.text(trouble)) }
            return [row]
        case .blank: return opens.recent.compactMap { found[$0.path] }.map(row)
        case .spots: return spots.map { FileRows.spot($0.path, $0.title, $0.symbol, actions: actions.row(FileHit(path: $0.path, kind: .folder, level: 3)), container: container(of: $0.path), verify: actions.verify(FileHit(path: $0.path, kind: .folder, level: 3))) }
        case .files, .folders:
            let matches = found.sorted(forDisplay: true)
            fragments = found.fragments(in: matches)
            return matches.filter { showsFragments || !fragments.contains($0.path) }.map(row)
        case .choosing: return chosenRoots(actions) + found.sorted().map(row).filter { !places.isRoot($0.id) }
        case .browsing:
            let own = here.compactMap { found[$0] }, folder = level?.contents.path
            if hasNoText, own.count == found.count { return own.map(row) }   // 只有这一层的，不必再挑、再排
            let mine = Set(here)
            func isHere(_ hit: FileHit) -> Bool { folder.map { FilePlaces.isDirectly(hit.path, in: $0) } ?? false }
            // 没写字时照名称或时间的次序，写了字照像不像。
            let first = hasNoText ? own + found.sorted { isHere($0) && !mine.contains($0.path) } : found.sorted(limit: FolderLevel.limit, where: isHere)
            return (first + found.sorted { !isHere($0) }).map(row)
        }
    }
    /// 点名的那一个看不到：留着这一行说为什么。图标、预览、拖出都要向磁盘要，不给。
    private static func lost(_ path: String, _ reason: String, in places: FilePlaces) -> SearchResult {
        var row = FileRows.row(FileHit(path: path, kind: .file, level: 0), in: places, actions: [])
        row.icon = .symbol("doc"); row.preview = nil; row.quickLook = nil; row.dragFile = nil; row.unavailable = reason
        return row
    }
    /// 换成了真实路径，面板要跟着换。
    private var movedPlace: SearchToken? {
        guard let new = placeToken, let old = request.tokens.first(where: { $0.trail != nil }) ?? request.tokens.first(where: { if case .place? = FileToken($0) { true } else { false } }) else { return nil }
        return new.isSamePlace(as: old) ? nil : new
    }
    /// 每批都给同一个，编号不变。
    private var placeToken: SearchToken?
    /// 一层里可能有上千个文件夹，各从头拆一遍路径太慢：就在这一层的，从所在的那个标签往下接一段。iCloud 云盘自己是最外层，不接。
    private func token(for path: String) -> SearchToken? {
        if let lastToken, lastToken.path == path { return lastToken.token }
        guard var token = placeToken, let folder = level?.contents.path, folder != "/", folder != FilePlaces.home, path != FolderNames.cloud, path.hasPrefix(folder + "/"), case let name = String(path.dropFirst(folder.count + 1)), !name.contains("/") else { return nil }
        var above = token
        above.trail = nil
        token.trail = (token.trail ?? []) + [above]; token.id = UUID().uuidString; token.title = name; token.value += "/" + name
        lastToken = (path, token)
        return token
    }
    /// 同一行要两次：行上的与动作「进入」的。
    private var lastToken: (path: String, token: SearchToken)?

    private var spots: [(path: String, title: String, symbol: String)] {
        if !usesSystem { return roots.compactMap { root in root.display.hidesResults ? nil : root.path.map { ($0, root.title, root.symbol) } } }
        let home = FilePlaces.home, own = ["Desktop", "Documents", "Downloads"].map { (path: "\(home)/\($0)", title: FolderNames.home[$0]!, symbol: "folder") }
        var seen: Set<String> = []
        return ([(home, FolderNames.title(of: home), "person")] + own + (hasCloud ? [(FolderNames.cloud, FolderNames.title(of: FolderNames.cloud), "cloud")] : []) + volumes.map { ($0, ($0 as NSString).lastPathComponent, "externaldrive") } + roots.compactMap { root in root.display.hidesResults ? nil : root.path.map { ($0, root.title, root.symbol) } })
            .filter { seen.insert($0.0).inserted }
    }
    /// 正在选目录时没输入字就列全部已添加的，输入了就从里面挑。
    private func chosenRoots(_ actions: Actions) -> [SearchResult] {
        let matcher = FileMatcher(query)
        /// 显示的、磁盘上的、别的语言里的名称都认。
        func level(_ root: RootStatus) -> Int? {
            ([root.title] + (root.path.map { [($0 as NSString).lastPathComponent] + FolderNames.others(root.title, at: $0) } ?? [])).compactMap { matcher.level(Names.key($0)) }.min()
        }
        return roots.filter { !$0.display.hidesResults && (query.words.isEmpty || level($0) != nil && query.folders.isEmpty || $0.path.map { aliases[$0] != nil } == true) }.compactMap { root in
            guard let path = root.path else { return nil }
            let hit = FileHit(path: path, kind: .folder, level: [level(root), aliases[path].flatMap { _ in found[path]?.level }].compactMap(\.self).min() ?? 3)
            var row = FileRows.row(hit, in: places, actions: actions.row(hit), verify: actions.verify(hit), container: container(of: path))
            row.title = root.title
            row.subtitle = places.location(of: path)
            return row
        }
    }
    private func counts(_ items: [SearchResult]) -> [SearchCategory: SearchCount] {
        if mode == .idle { return [.apps: SearchCount(value: 0, isExact: true)] }
        if isNamed { return [:] }   // 就这一行，面板自己数
        var listed: [SearchCategory?: Int] = [:]
        for index in items.indices { listed[items[index].category, default: 0] += 1 }
        let isListedOnly = mode == .spots || mode == .browsing
        let all = isListedOnly ? [:] : Dictionary(grouping: showsFragments ? found.paths : found.paths.subtracting(fragments)) { path in found[path]?.category }.mapValues(\.count)
        let isWhole = pending.isEmpty && failure == nil && !isPartial && !isCut && level?.contents.isCut != true
        return Dictionary(uniqueKeysWithValues: ([SearchCategory.folders, .files] + (mode == .browsing ? [.apps] : [])).filter { query.category == nil || query.category == $0 }.map { category in
            let shown = listed[category] ?? 0, isExact = isWhole && !cut.contains(category) && answer.counts[category]?.isExact != false && (category != .apps || sawApps)
            if isListedOnly { return (category, SearchCount(value: shown, isExact: isExact)) }
            return (category, SearchCount(value: isExact ? max(shown, all[category] ?? 0) : max(shown, min(all[category] ?? 0, FileMerge.kept)), isExact: isExact))
        })
    }
    /// 更深处的应用索引里没有，系统搜索查过、或当场往下找过，才数得准。
    private var sawApps: Bool { !goesDeeper || hasWalked || indexed?.isEmpty == false && !isTooShort }
    /// 不分组时名额用满了，后面还有：没有组末的「200+」，要在底栏说。浏览时这一层另算，只有更深的占名额。
    private func isFull(_ items: [SearchResult]) -> Bool {
        guard mode == .files || mode == .folders || mode == .browsing else { return false }
        func isFull(_ category: SearchCategory, _ items: [SearchResult], of count: @autoclosure () -> Int) -> Bool {
            items.count(where: { mode != .browsing || $0.isDeeper }) >= FileMerge.kept && (count() > items.count || cut.contains(category) || answer.counts[category]?.isExact == false)
        }
        if let category = request.category { return isFull(category, items, of: found.paths.count) }
        // 几类混着排，各有各的名额：有一类满了就算。
        return request.scope?.contains { category in isFull(category, items.filter { $0.category == category }, of: found.paths.count { found[$0]?.category == category }) } ?? false
    }
    private func status(_ items: [SearchResult]) -> String? {
        let isFull = isFull(items)
        let isUnfinished = isPartial || pending.isEmpty && !isBare && level?.contents.isCut == true, count = String(isFull ? items.count : FolderLevel.limit)
        let listed: String? = if isFull { isUnfinished ? tr("只列出前 \(count) 项，再多写几个字，没找完") : tr("只列出前 \(count) 项，再多写几个字") }
            else if isCut { isUnfinished ? tr("只列出前 \(count) 项，没找完") : tr("只列出前 \(count) 项") } else { isUnfinished ? tr("没找完") : nil }
        if pending.contains(.contents) { return listed.map { tr("正在查正文，\($0)") } ?? tr("正在查正文") }
        if mode == .folders { return listed.map { tr("接着输入文件名，\($0)") } ?? tr("接着输入文件名") }
        return listed
    }
    private func controls(_ actions: Actions) -> [SearchControl] {
        var controls: [SearchControl] = []
        // 开着才留，一眼看得出多查了正文；要打开从「筛选」里开。
        if usesSystem, settings.searchesContent, mayHaveContents, showsFilter || !query.words.isEmpty { controls.append(SearchControl(id: "contents", title: tr("正文"), isOn: true) { actions.edit { $0.searchesContent = false } }) }
        if let folder = level?.contents.path, !wantsHidden {
            if hasNoText, case let isOn = settings.sortsByTime(folder) { controls.append(SearchControl(id: "time", title: tr("按时间"), isOn: isOn) { actions.edit { $0.sort(folder, byTime: !isOn) } }) }
            if !query.words.isEmpty || query.hasFilters, case let isOn = settings.staysOnLevel { controls.append(SearchControl(id: "level", title: tr("只看这一层"), isOn: isOn) { actions.edit { $0.staysOnLevel = !isOn } }) }
        }
        if hasEnoughLocalNames, mode == .files || mode == .folders {
            controls.append(SearchControl(id: "systemNames", title: tr("也查 Spotlight"), isOn: expandsScope) { [weak self] in self?.expandsScope.toggle() })
        }
        if !fragments.isEmpty {
            controls.append(SearchControl(id: "fragments", title: tr("词中匹配"), isOn: showsFragments) { [weak self] in self?.showsFragments.toggle() })
        }
        if showsFilter { controls.append(SearchControl(id: "filter", title: tr("筛选"), isOn: false, toggle: {}, symbol: "line.3.horizontal.decrease") { self.filterMenu(actions) }) }
        return controls
    }

    // MARK: 筛选

    /// 对命令和应用没有用（决策 8）。正在选目录时也没有：那些条件是留给选好以后的。
    private var showsFilter: Bool { switch mode { case .browsing: true; case .files, .folders, .spots, .blank: !request.isAll; case .start, .idle, .choosing, .only: false } }
    private func filterMenu(_ actions: Actions) -> [SearchResult.Action] {
        func group(_ id: String, _ title: String, _ items: [SearchResult.Action]) -> SearchResult.Action { SearchResult.Action(id: id, title: title, symbol: "", effect: .submenu { items }) }
        // 照编号取：没有这一种写法时就不列它，不会列出一个对不上的。
        let periods = ["today", "yesterday", "7d", "month", "year"].compactMap(FilePeriod.init(rawValue:))
        let time = group("time", tr("时间"), periods.map { choice(.modified($0)) })
        // 文件夹没有种类和大小，应用也不分种类。
        guard mayHaveContents else { return [time] }
        let sizes: [Int64] = [10_000_000, 100_000_000, 1_000_000_000]
        var menu = [group("kind", tr("种类"), FileType.allCases.map { choice(.type($0)) }), time, group("size", tr("大小"), sizes.map { choice(.size(FileSize(.more, $0)), tr("大于 \(Words.size($0))")) })]
        if usesSystem, indexed.map({ !$0.isEmpty }) ?? actions.isSystemOn() ?? false {
            let isOn = settings.searchesContent
            menu.append(SearchResult.Action(id: "contents", title: tr("正文"), symbol: "", startsGroup: true, staysOpen: true, effect: .run { actions.edit { $0.searchesContent = !isOn } }, isOn: isOn))
        }
        return menu
    }
    /// 与手打的一样，只是加上、换掉、去掉一个标签：文字、位置、别的标签都留着。同一项只留一个，手打的并列标签一起换掉。
    private func choice(_ condition: FileToken, _ title: String? = nil) -> SearchResult.Action {
        func isSameKind(_ token: SearchToken) -> Bool {
            switch (FileToken(token), condition) { case (.type?, .type), (.modified?, .modified), (.size?, .size): true; default: false }
        }
        var text = request.text, tokens = request.tokens
        // 写完整了、末尾还没打空格的，已经在起作用，只是没提成标签：同一项的不提出来就换不掉。
        if let written = FileQuery.lift(text + " ", at: tokens.first { $0.trail != nil }), written.tokens.contains(where: isSameKind) {
            tokens += written.tokens; text = written.rest
            while text.last?.isWhitespace == true { text.removeLast() }
        }
        let token = condition.token, isOn = tokens.contains { FileToken($0) == condition }, index = tokens.firstIndex(where: isSameKind) ?? tokens.count
        tokens.removeAll { isOn ? FileToken($0) == condition : isSameKind($0) }
        if !isOn { tokens.insert(token, at: index) }
        return SearchResult.Action(id: token.value, title: title ?? token.title, symbol: "", effect: .rewrite(text: text, tokens: tokens), isOn: isOn)
    }

    // MARK: 说明

    private func notices(_ actions: Actions, isEmpty: Bool) -> [SearchNotice] {
        if mode == .blank, isEmpty, offersFolders, needsFolders, hasSeenOpened || known.isEmpty { return [actions.setup()] }
        if mode == .spots || mode == .blank || mode == .idle || isNamed { return [] }
        var notices: [SearchNotice] = []
        func say(_ id: String, _ text: String, symbol: String = "exclamationmark.triangle", _ button: SearchResult.Action? = nil) { notices.append(SearchNotice(id: id, text: text, symbol: symbol, button: button, category: .files)) }
        if needsFolders, !isChoosing { notices.append(actions.setup()) }
        else if isSystemOff, !hasIndex, mode != .browsing { say("system", tr("系统搜索没开")) }
        else if searchesContents, !isTooShort, isSystemOff && asksIndex || contentsFailed {
            // 改写成原样就会重查，查之前会再问一次有没有系统索引。
            say("contents", tr("现在查不了正文，文件名仍可搜索"), SearchResult.Action(id: "retry", title: tr("重试"), symbol: "arrow.clockwise", effect: .rewrite(text: request.text, tokens: request.tokens)))
        }
        // 同类的合成一条。
        let hidden = roots.filter { answer.hidden[$0.id] != nil }
        if hidden.count > 1 { say("hidden", tr("\(hidden.count) 个目录查不了"), actions.openFolders) } else if let root = hidden.first {
            switch answer.hidden[root.id] {
            case .offline: say("hidden", tr("\(root.title)未连接"), symbol: "externaldrive", actions.openFolders)
            case .missing: say("hidden", tr("\(root.title)不见了"), actions.openFolders)
            default: say("hidden", tr("\(root.title)无权访问"), actions.openFolders)
            }
        }
        /// 只有一个时写它的名称。
        func several(_ ids: Set<UUID>) -> (roots: [RootStatus], name: String?)? {
            let found = roots.filter { ids.contains($0.id) && answer.hidden[$0.id] == nil }
            return found.isEmpty ? nil : (found, found.count == 1 ? found[0].title : nil)
        }
        if let (roots, name) = several(answer.stopped) { say("stopped", name.map { tr("\($0)的索引停了，结果可能不全") } ?? tr("\(roots.count) 个目录的索引停了，结果可能不全"), actions.openFolders) }
        if let (roots, name) = several(answer.stale.subtracting(answer.stopped)) { say("stale", name.map { tr("\($0)已暂停，结果可能过期") } ?? tr("\(roots.count) 个目录已暂停，结果可能过期"), actions.resume(roots)) }
        if let (roots, _) = several(answer.incomplete.subtracting(answer.stopped).subtracting(answer.stale)) { say("scan", tr("已收录 \(roots.reduce(0) { $0 + $1.count }) 项，还没扫完"), symbol: "folder") }
        if tellsBlocked, !listsSkipped, let name = blocked.first?.name {
            let count = min(blocked.count, FileMerge.kept)
            notices.append(SearchNotice(id: "skipped", text: knowsAllBlocked ? tr("「不查找」略过了 \(count) 个叫「\(name)」的文件夹") : tr("「不查找」略过了 \(count) 个以上叫「\(name)」的文件夹"), symbol: "eye.slash", button: actions.listSkipped, category: .folders, moreButtons: [actions.openRules]))
        } else if let name = skipped.first?.name, !listsSkipped, !hasFolders {
            notices.append(SearchNotice(id: "skipped", text: skipped.count < FileMerge.kept ? tr("略过了 \(skipped.count) 个叫「\(name)」的缓存文件夹") : tr("略过了 \(FileMerge.kept) 多个叫「\(name)」的缓存文件夹"), symbol: "eye.slash", button: actions.listSkipped, category: .folders))
        }
        return notices
    }
    private var isChoosing: Bool { if case .choosing = mode { true } else { false } }

    /// 没查、又能添加成搜索目录的位置。
    private var unsearched: [String] {
        if !usesSystem || mode == .browsing { return [] }
        let known = Set(settings.roots.map(\.path) + roots.compactMap(\.path)), home = FilePlaces.home, library = home + "/Library"
        // 要有一个目录是从 `area` 里面加起的：个人文件夹带不上资源库，磁盘根带不上别的盘。
        func isAdded(_ path: String, in area: String) -> Bool { known.contains { FilePlaces.contains($0, in: area) && FilePlaces.contains(path, in: $0) } }
        return ready.paths.filter { path in
            if path == home { return missesHome }
            // iCloud 云盘与网盘都在资源库里。关掉了「隐藏文件夹」这条规则，资源库就跟着个人文件夹一起查。
            if FilePlaces.contains(path, in: library) { return !isAdded(path, in: library) && (missesHome || settings.excludes.contains(.hidden)) }
            return !isAdded(path, in: "/Volumes")
        }
    }
    /// 写的全是英文字母，个人文件夹却只有系统搜索在查，它不认拼音。
    private var missesPinyin: Bool {
        mode != .browsing && hasIndex && indexed?.contains(FilePlaces.home) == true && places.root(of: FilePlaces.home) == nil
            && !query.words.isEmpty && query.words.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isLetter } }
    }
    /// 别的来源有结果、这里一条也没有时的那行小字。一个目录都没加的不说：那时有选目录的卡，点过「不用」的只在「文件」「文件夹」里提示。
    private func missNotice(_ actions: Actions) -> SearchNotice? {
        guard request.isAll, mode == .files, !isTooShort, missesHome, hasIndex, !roots.isEmpty, failure == nil, answer.incomplete.isEmpty else { return nil }
        return SearchNotice(id: "miss", text: tr("没找到文件，个人文件夹没查"), symbol: "", button: actions.addFolder, category: .files)
    }

    /// 没有结果时写什么。第一行是标题，后面是小字。
    private var needsIndex: Bool { !usesSystem && mode != .browsing && !isNamed && (settings.roots.isEmpty || !hasIndex) }
    private var emptyText: String? {
        if needsIndex { return hasIndex ? tr("仅搜索独立索引，请先添加目录") : tr("独立索引不可用") }
        switch mode {
        case .blank: return tr("输入文件名")
        case .choosing, .spots, .idle, .start, .only: return nil
        case .browsing where hasNoText && !query.hasFilters:
            if level?.contents.items.contains(where: { !$0.name.hasPrefix(".") && !$0.facts.isHidden }) != true { return tr("文件夹是空的") }
        case .browsing, .files, .folders: break
        }
        // 只打了一个字母，还没有真的去找。
        if isTooShort, !query.words.isEmpty || mode != .browsing { return tr("接着输入文件名") }
        let unsearched = unsearched
        var asked: [String] = [], missed = unsearched.map(FolderNames.title)
        if mode == .browsing { asked = place.map { [FolderNames.title(of: $0)] } ?? [] } else {
            if asksIndex { asked = roots.filter { !$0.display.hidesResults }.map(\.title) }
            // 目录在查个人文件夹时，上面已经写了它。
            if usesSystem, !missesHome, !asksIndex || places.root(of: FilePlaces.home) == nil { asked.append(FolderNames.title(of: FilePlaces.home)) }
        }
        if mode != .browsing || goesDeeper {
            if settings.excludes.contains(.hidden) { missed.append(tr("隐藏文件夹")) }
            if settings.offCacheGroups.count < CacheRule.Group.allCases.count { missed.append(tr("开发缓存")) }
        }
        // 差的只是拼音时，规则略过的不必再说（画板「用拼音找，目录没添加」）。
        if missesPinyin, unsearched.isEmpty { missed = [] }
        let few = Words.list(Array(missed.prefix(3)))
        return ([tr("没有结果")] + (asked.isEmpty ? [] : [tr("查了：\(Words.list(asked))")]) + (missed.isEmpty ? [] : [missed.count > 3 ? tr("没查：\(few)等") : tr("没查：\(few)")])
            + (missesPinyin ? [tr("拼音只能在添加过的目录里用")] : [])).joined(separator: "\n")
    }
    private func emptyActions(_ actions: Actions) -> [SearchResult.Action] {
        if needsIndex { return hasIndex ? [actions.addFolder] : [actions.openFolders] }
        if isChoosing { return roots.isEmpty && hasIndex ? [actions.addFolder] : [] }
        if mode == .blank || mode == .spots || mode == .idle { return [] }
        let written = FileQuery(request), isBare = mode == .browsing && hasNoText && !query.hasFilters
        if isBare { return goUp.map { [$0] } ?? [] }
        if isTooShort, mode != .browsing, written.isPlain { return [] }
        // `query` 里目录线索可能已经当成要找的词，所以看原来写的。
        let hasFilters = !written.folders.isEmpty || written.hasFilters || !written.excluded.isEmpty, own = request.tokens.filter { if case .place? = FileToken($0) { true } else { false } }
        let choose = SearchResult.Action(id: "choose", title: tr("换个目录…"), symbol: "folder", effect: .rewrite(text: "", tokens: [FileToken.choosing(text: written.text).token] + filters))
        // 按钮至多两个，靠前的更可能管用：差一个目录时，规则让出来；差的是拼音时，先加目录。
        let more = missesPinyin ? [actions.addFolder, choose] : [choose, !unsearched.isEmpty && hasIndex ? actions.addFolder : actions.openRules]
        return Array(((hasFilters ? [SearchResult.Action(id: "clear", title: tr("清除筛选"), symbol: "xmark", effect: .rewrite(text: Self.text(written.words, of: written), tokens: own))] : []) + more).prefix(2))
    }
    private static func text(_ look: FolderLook) -> String {
        switch look { case .missing, .found: tr("文件夹不在了"); case .denied: tr("没有权限"); case .offline: tr("磁盘未连接"); case .remote: tr("文件夹还在云端") }
    }
    private func emptyActions(_ look: FolderLook, _ actions: Actions) -> [SearchResult.Action] {
        (look == .remote(place ?? "") ? [actions.showInFinder(place ?? "")] : []) + (goUp.map { [$0] } ?? [])
    }
    /// 已经在最外层的没有。
    private var goUp: SearchResult.Action? {
        guard let place, case let steps = FolderNames.steps(place), steps.count > 1 else { return nil }
        return SearchResult.Action(id: "up", title: tr("回上一级"), symbol: "chevron.left", effect: .rewrite(text: "", tokens: [FileToken.place(.init(root: nil, path: steps[steps.count - 2].path)).token] + filters))
    }

    /// 写完整了的筛选，末尾没打空格的也算。
    private lazy var filters = (request.tokens + (FileQuery.lift(request.text + " ", at: request.tokens.first { $0.trail != nil })?.tokens ?? [])).filter { $0.isFilter && $0.trail == nil }
    /// 拼回文字：引号里的整句要带着引号，不然里面的空格、斜杠就不是普通字了。
    fileprivate static func text(_ words: [String], of query: FileQuery) -> String {
        words.map { !query.phrases.contains($0) ? $0 : $0.contains("\"") ? "“\($0)”" : "\"\($0)\"" }.joined(separator: " ")   // 不译：照输入框里的写法
    }
    /// 进到这个文件夹里：换成确切的这一个，筛选留着，与按 Tab 一样。正在「换个目录…」时带回原来的文字。
    func entering(_ path: String, text: String = "") -> SearchResult.Action.Effect {
        .rewrite(text: text, tokens: [token(for: path) ?? FileToken.place(.init(root: nil, path: path)).token] + filters)
    }
}
extension FileQuery {
    /// 要找的与要排除的，照输入框里的写法。
    @MainActor fileprivate var text: String { ([FileSearch.text(words, of: self)] + excluded.map { "-\($0)" }).filter { !$0.isEmpty }.joined(separator: " ") }
}
