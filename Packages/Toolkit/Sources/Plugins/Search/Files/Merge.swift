import Contracts
import Foundation
import SearchCommon

/// 这次查询时各个目录在哪里。结果的副标题、目录线索和「不查找」都按它算。
struct FilePlaces: Sendable {
    struct Root: Sendable, Equatable { var id: UUID, title: String, path: String }
    static let home = URL.homeDirectory.path
    /// 查得到的目录，里层的在前。
    private let roots: [Root]
    /// 命中要隐藏的目录：读不了、不在线。
    private let hidden: [(path: String, display: RootStatus.Display)]
    init(roots: [Root], hidden: [(path: String, display: RootStatus.Display)] = []) { self.roots = roots.sorted { $0.path.count > $1.path.count }; self.hidden = hidden }
    /// - Parameter known: 各目录此刻的状态；没有独立索引时是 nil，照设置里记的位置。
    init(_ settings: FilesSettings, _ known: [RootStatus]?) {
        guard let known else { self.init(roots: settings.roots.map { Root(id: $0.id, title: $0.shownTitle, path: $0.path) }); return }
        let recorded = Dictionary(settings.roots.map { ($0.id, $0.path) }, uniquingKeysWith: { first, _ in first })
        self.init(roots: known.compactMap { root in root.display.hidesResults ? nil : root.path.map { Root(id: root.id, title: root.title, path: $0) } },
                  hidden: known.compactMap { root in root.display.hidesResults ? (root.path ?? recorded[root.id]).map { ($0, root.display) } : nil })
    }

    static func contains(_ path: String, in folder: String) -> Bool { path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/") }
    func root(of path: String) -> Root? { roots.first { Self.contains(path, in: $0.path) } }
    /// 严格范围也约束从历史、固定项或别名找回的路径。
    func includes(_ path: String) -> Bool { root(of: path) != nil && !isHidden(path) }
    func root(_ id: UUID) -> Root? { roots.first { $0.id == id } }
    func isHidden(_ path: String) -> Bool {
        guard let cover = hidden.lazy.filter({ Self.contains(path, in: $0.path) }).map(\.path.count).max() else { return false }
        return root(of: path).map { $0.path.count <= cover } ?? true
    }
    /// 盖住它的目录为什么读不了：`offline` 或 `denied`，里面的一个也不碰（FIL-02）。目录只是自己不见了的不算，里面的照样看得。
    func blocker(of path: String) -> RootStatus.Display? {
        isHidden(path) ? hidden.first { $0.display != .missing && Self.contains(path, in: $0.path) }?.display : nil
    }
    /// 系统搜索要查的目录：个人目录加已添加的，套在别的里面的不重复给。
    var scopes: [String] {
        let all = [Self.home] + roots.map(\.path)
        return all.enumerated().filter { index, path in !all.enumerated().contains { $0.offset != index && Self.contains(path, in: $0.element) && ($0.element != path || $0.offset < index) } }.map(\.element)
    }
    /// `path` 从哪里往下算：最里层的已添加目录，其次个人目录，都不是就从磁盘根。
    /// - Parameter place: 限定的确切目录：从它往下算，除非里面还有更里层的已添加目录。
    func base(of path: String, in place: String? = nil) -> String {
        if let root = root(of: path)?.path, place.map({ Self.contains(root, in: $0) }) ?? true { return root }
        return place ?? (Self.contains(path, in: Self.home) ? Self.home : "/")
    }

    /// 「合同 / 2026」：根目录的显示名加相对的上级目录。
    func subtitle(of path: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        guard let root = root(of: path), path != root.path else { return location(of: path) }
        return ([root.title] + Self.parts(parent, below: root.path)).joined(separator: " / ")
    }
    /// 所在的文件夹。每个文件夹都要问，不经 NSString 拆，理由同 `FileHit.name`。
    static func parent(of path: String) -> String {
        guard let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")) else { return "" }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }
    /// 就在这一层。
    static func isDirectly(_ path: String, in folder: String) -> Bool {
        guard let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")) else { return false }
        return path[..<slash] == (folder == "/" ? "" : folder)
    }
    /// 从 `folder` 往下隔着哪几级，「归档 / 付款」；就在这一层的是 nil。
    static func steps(to path: String, from folder: String) -> String? {
        if isDirectly(path, in: folder) { return nil }
        let parts = parts((path as NSString).deletingLastPathComponent, below: folder)
        return parts.isEmpty ? nil : parts.joined(separator: " / ")
    }
    /// 同上，不管已添加的目录：它们自己在哪里也这样写。
    func location(of path: String) -> String { FolderNames.text((path as NSString).deletingLastPathComponent) }
    func isRoot(_ path: String) -> Bool { roots.contains { $0.path == path } }
    /// 上级目录各自的叫法，从外到里。
    func ancestors(of path: String, from base: String?) -> [[String]] {
        let parent = (path as NSString).deletingLastPathComponent, start = base ?? (Self.contains(path, in: Self.home) ? Self.home : "/")
        guard Self.contains(parent, in: start) else { return [] }
        var current = start
        let own = start == Self.home || start == "/" ? [] : [names(start, isTop: false)]
        return own + Self.parts(parent, below: start).enumerated().map { index, part in
            current += current == "/" ? part : "/\(part)"
            return names(current, isTop: index == 0 && start == Self.home)
        }
    }
    private func names(_ path: String, isTop: Bool) -> [String] {
        let name = (path as NSString).lastPathComponent
        var all = [name]
        if let title = roots.first(where: { $0.path == path })?.title { all += FolderNames.others(title, at: path) } else if isTop, let titles = FolderNames.aliases[name] { all += titles }
        return all
    }
    private static func parts(_ path: String, below base: String) -> [String] {
        contains(path, in: base) ? path.dropFirst(base.count).split(separator: "/").map(String.init) : []
    }
}

/// 系统搜索给的每一项在这里过一遍：条件、「不查找」、内置规则、隐藏的目录。在后台用，同一次查询里记住看过的目录。
struct FileFilter {
    let query: FileQuery, places: FilePlaces, excludes: ExcludeFilter, disk: (any FileDisk)?
    /// 限定的确切目录。
    let place: String?
    let inContents: Bool
    /// 名称正是要找的，却被内置规则略过了的文件夹；名称写在用户的「不查找」里的。
    private(set) var skipped: [FileHit] = [], blocked: [FileHit] = []
    private let matcher: FileMatcher
    private var keys: [String: NameKey] = [:], scopes: [String: CacheScope?] = [:]

    init(query: FileQuery, places: FilePlaces, excludes: ExcludeFilter, disk: (any FileDisk)?, place: String?, inContents: Bool, now: Date = .now) {
        self.query = query; self.places = places; self.excludes = excludes; self.disk = disk; self.place = place; self.inContents = inContents
        // 归哪一类要看链接指向哪里，自己判。
        var anything = query; anything.category = nil
        matcher = FileMatcher(anything, now: now)
    }
    /// 不看链接指向哪里：目标可能在不答复的盘上，会拖住一整批。两种可能里有一种归这一类就给，由收下的人再看。
    /// - Parameter facts: 已经看过盘的，不必再看。
    mutating func hit(_ file: SpotlightFile, _ facts: FileFacts? = nil) -> FileHit? {
        let path = file.path.count > 1 && file.path.hasSuffix("/") ? String(file.path.dropLast()) : file.path
        let name = (path as NSString).lastPathComponent, isHere = place == (path as NSString).deletingLastPathComponent
        func isWanted(_ category: SearchCategory) -> Bool { query.category.map { $0 == category } ?? (category != .apps || place != nil) }   // 别处的应用归应用来源
        guard isWanted(FileHit.category(of: name, file.kind)) || file.kind == .link && isWanted(FileHit.category(of: name, .link, leadsToFolder: true)) else { return nil }
        let key = matcher.keyForCandidate(name)
        guard let level = matcher.level(name, key, file.kind, modified: file.modified, size: file.size, isHere: isHere, inContents: inContents), !places.isHidden(path) else { return nil }
        if let place, path == place || !FilePlaces.contains(path, in: place) { return nil }
        let verdict = verdict(path, name, isFolder: file.kind == .folder, facts), isListed = verdict?.isListed == true || verdict?.reason == .app
        let isBlocked = file.kind == .folder && verdict?.reason == .named && query.words.count == 1 && key.fold == query.needle(query.words[0])
        guard isListed || isBlocked || verdict?.cache != nil && level == 0 else { return nil }
        if !query.folders.isEmpty, !(isHere && matcher.named(name) != nil) {
            let ancestors = places.ancestors(of: path, from: place).map { $0.map { nameKey(of: $0) } }
            if !matcher.accepts(ancestors: ancestors) { return nil }
        }
        // 第一次列出时就记下是哪一个，之后执行前都比它。
        let facts = facts ?? self.facts(of: path)
        let hit = FileHit(path: path, kind: facts?.kind ?? file.kind, level: level, isReworded: matcher.isReworded(key, level: level), modified: file.modified ?? facts?.modified, size: file.kind == .folder ? nil : file.size ?? facts?.size,
                          inode: facts?.inode, device: facts?.device, isRemote: facts?.isPlaceholder ?? false)
        if isBlocked { blocked.append(hit) } else if !isListed { skipped.append(hit) }
        return isListed ? hit : nil
    }
    /// 找东西时会不会走进这个文件夹。
    mutating func enters(_ folder: String) -> Bool { scope(of: folder, from: places.base(of: folder, in: place)) != nil }
    /// 浏览时列着的这个文件夹，平时找不找得到。
    /// - Parameter facts: 列出时已经看过盘的，不必再看。
    mutating func skips(_ path: String, _ name: String, _ facts: FileFacts? = nil) -> Bool { verdict(path, name, isFolder: true, facts)?.isListed != true && !Self.isApp(name) }
    static func isApp(_ name: String) -> Bool { name.lowercased().hasSuffix(".app") }
    private mutating func nameKey(of name: String) -> NameKey {
        if let key = keys[name] { return key }
        let key = Names.key(name)
        keys[name] = key
        return key
    }
    /// 与 `ExcludeFilter.allows` 一样逐段看；一批结果多半在同一些文件夹里，每个只判一次。走不到那里的是 nil。
    private mutating func verdict(_ path: String, _ name: String, isFolder: Bool, _ facts: FileFacts?) -> ExcludeFilter.Verdict? {
        let base = places.base(of: path, in: place)
        if path == base { return excludes.verdict(name, at: path, isFolder: true, isHidden: false, in: CacheScope(base: base)) }
        guard FilePlaces.contains(path, in: base), let scope = scope(of: FilePlaces.parent(of: path), from: base) else { return nil }
        return verdict(name, at: path, isFolder: isFolder, in: scope, facts)
    }
    /// 进了这个文件夹以后身在何处；不许进的是 nil。
    private mutating func scope(of folder: String, from base: String) -> CacheScope? {
        if let known = scopes[folder] { return known }
        var scope: CacheScope?
        if folder == base { scope = CacheScope(base: base, isCache: isInCache(base)) } else if folder != "/", folder.count > base.count {
            scope = self.scope(of: (folder as NSString).deletingLastPathComponent, from: base)
            if let above = scope {
                let verdict = verdict((folder as NSString).lastPathComponent, at: folder, isFolder: true, in: above)
                if verdict.isEntered { scope?.parent = verdict.cache } else { scope = nil }
            }
        }
        scopes[folder] = .some(scope)
        return scope
    }
    /// 从哪里算起的那个文件夹就是缓存，或限定的目录在缓存里面：用户自己要看的，里面不套内置规则。
    private func isInCache(_ base: String) -> Bool {
        if excludes.isCache(base, signs: signs(of: base)) { return true }
        guard let place else { return false }
        let outer = places.base(of: place)
        var current = place
        while current.count > outer.count { if excludes.isCache(current, signs: signs(of: current)) { return true }; current = (current as NSString).deletingLastPathComponent }
        return excludes.isCache(outer, signs: signs(of: outer))
    }
    private func verdict(_ name: String, at path: String, isFolder: Bool, in scope: CacheScope, _ facts: FileFacts? = nil) -> ExcludeFilter.Verdict {
        excludes.verdict(name, at: path, isFolder: isFolder, isHidden: (facts ?? self.facts(of: path))?.isHidden ?? false, in: scope, signs: isFolder ? signs(of: path, facts) : nil)
    }
    private func facts(of path: String) -> FileFacts? { if case .found(let facts)? = disk?.look(path) { facts } else { nil } }
    /// 一个文件夹旁边与里面的情况。看不到盘就都是不知道，不套内置规则。
    private func signs(of path: String, _ facts: FileFacts? = nil) -> CacheSigns {
        let disk = disk, parent = (path as NSString).deletingLastPathComponent
        func has(_ name: String, in folder: String) -> Bool? {
            switch disk?.look(folder == "/" ? "/\(name)" : "\(folder)/\(name)") { case .found: true; case .missing: false; case .unknown, nil: nil }
        }
        // 云端没下载的文件夹，看里面一眼就会触发下载。用到才问。
        func reachable() -> (any FileDisk)? { (facts ?? self.facts(of: path))?.isPlaceholder == false ? disk : nil }
        return CacheSigns(beside: { has($0, in: parent) }, inside: { reachable() == nil ? nil : has($0, in: path) }, names: { reachable()?.names(in: path) },
                          head: { reachable()?.head((path as NSString).appendingPathComponent($0), $1) })
    }
}

extension FileHit {
    /// 打开次数认位置加它，不认文件号：存盘换了文件，次数接着算（决策 17）。照名称归，能存成单个文件也能存成包的文稿，换了存法仍是文件。
    /// 链接算文件：它指向哪里可能要问一块不答复的盘。
    var openID: String { Self.category(of: name, kind) == .folders ? "folder" : "file" }
}

/// 已经匹配的名称再细分。只在按名称找文件时用，不改变进入文件夹后的顺序。
struct FileRelevance: Sendable {
    let word: FileWord?
    private let places: FilePlaces
    private static let library = FilePlaces.home + "/Library/"
    private static let cloud = [library + "CloudStorage/", library + "Mobile Documents/"]

    init?(_ query: FileQuery, in places: FilePlaces) {
        guard query.place == nil, !query.words.isEmpty else { return nil }
        self.places = places
        word = FileWord(query)
    }

    /// 用户指定的文件夹优先。资源库里的网盘文件和普通文件同等对待。
    func location(_ path: String) -> Int {
        if places.root(of: path) != nil { return 0 }
        if path.hasPrefix(Self.library), !Self.cloud.contains(where: path.hasPrefix) { return 2 }
        return 1
    }
}

/// 几路结果按路径合并（FIL-04），不同目录的同名文件各算一项。
struct FileMerge: Sendable {
    /// 每一路至多留多少，最后至多列多少；各类有各类的名额。
    static let kept = 200
    private var hits: [String: FileHit] = [:]
    private let opens: OpenRanks, isByTime: Bool, relevance: FileRelevance?
    /// 固定的各在哪里：同一级别里排在常打开的前面。
    var pinned: Set<String>
    /// - Parameters:
    ///   - opens: 同一级别里常打开的在前。
    ///   - isByTime: 照 `FileQuery.isByTime` 排，别的都不看。
    init(_ found: [FileHit] = [], pinned: Set<String> = [], opens: OpenRanks = OpenRanks(), isByTime: Bool = false, relevance: FileRelevance? = nil) {
        self.pinned = pinned; self.opens = opens; self.isByTime = isByTime; self.relevance = relevance
        add(found)
    }
    var hasFolders: Bool { hits.values.contains { $0.category == .folders } }
    func isFragment(_ hit: FileHit) -> Bool {
        hit.level == 3 && relevance?.word?.short == true && !pinned.contains(hit.path) && opens.score(hit.path, id: hit.openID) == 0
            && relevance?.word?.match(hit.name, level: 3) == .fragment
    }
    /// 面板显示时才收起，保留完整候选供用户展开。只有词中命中时仍全部显示。
    /// - Returns: 名额以外的也在内，不然条数会把它们算进去。
    func fragments(in visible: [FileHit]) -> Set<String> {
        guard relevance?.word?.short == true, visible.contains(where: { $0.level <= 2 }) else { return [] }
        return Set(hits.values.compactMap { isFragment($0) ? $0.path : nil })
    }
    var paths: Set<String> { Set(hits.keys) }
    var count: Int { hits.count }
    subscript(path: String) -> FileHit? { hits[path] }
    mutating func remove(_ isGone: (String) -> Bool) { hits = hits.filter { !isGone($0.key) } }

    mutating func add(_ found: [FileHit]) {
        hits.reserveCapacity(hits.count + found.count)
        for new in found {
            guard var old = hits.updateValue(new, forKey: new.path) else { continue }
            if new.level < old.level { old.level = new.level; old.isReworded = new.isReworded }
            // 几路记的时间不一样时，旧的那个多半是还没跟上。照时间排就得取定一个，不然次序看谁先到。
            old.modified = isByTime ? [old.modified, new.modified].compactMap(\.self).max() : old.modified ?? new.modified
            old.size = old.size ?? new.size
            old.isRemote = old.isRemote || new.isRemote; old.leadsToFolder = old.leadsToFolder || new.leadsToFolder
            old.root = old.root ?? new.root
            // 设备号与文件号是一对，要么都用这一路的，要么都用那一路的。有一对的是当场看过盘的，种类也以它为准。
            if old.device == nil || old.inode == nil, new.inode != nil { old.device = new.device; old.inode = new.inode; old.kind = new.kind }
            hits[new.path] = old
        }
    }
    /// 名额已经用满的那几类，多半还有没给出来的。
    static func cut(_ hits: [FileHit]) -> Set<SearchCategory> { Set(Dictionary(grouping: hits, by: \.category).filter { $0.value.count >= kept }.keys) }
    /// 先看匹配级别。固定、常用优先，同等条件下再看词界和目录，最后用路径打破平局。
    /// - Parameter limit: 每一类各至多这么多条。
    func sorted(limit: Int = kept, forDisplay: Bool = false, where isIncluded: (FileHit) -> Bool = { _ in true }) -> [FileHit] {
        let all = hits.values.filter(isIncluded).map { hit in
            let name = hit.name
            let match = hit.isReworded ? .ordinary : relevance?.word?.match(name, level: hit.level) ?? .ordinary
            let level = match.level(hit.level)
            let depth = relevance != nil && level == 0 ? hit.path.utf8.count { $0 == UInt8(ascii: "/") } : 0
            return (hit: hit, level: level, name: name, isPinned: pinned.contains(hit.path), score: opens.score(hit.path, id: hit.openID),
                    match: match, location: relevance?.location(hit.path) ?? 0, length: name.count, depth: depth, category: hit.category)
        }.sorted { a, b in
            if isByTime { return FileQuery.isNewer(a.hit.modified, than: b.hit.modified, names: (a.name, b.name)) ?? (a.hit.path < b.hit.path) }
            if a.level != b.level { return a.level < b.level }
            if a.hit.isReworded != b.hit.isReworded { return b.hit.isReworded }
            if a.isPinned != b.isPinned { return a.isPinned }
            if a.score != b.score { return a.score > b.score }
            if a.match != b.match { return a.match.rawValue < b.match.rawValue }
            if a.location != b.location { return a.location < b.location }
            if a.length != b.length { return a.length < b.length }
            if a.depth != b.depth { return a.depth < b.depth }
            let (s, t) = (a.hit.modified ?? .distantPast, b.hit.modified ?? .distantPast)
            return s != t ? s > t : a.hit.path < b.hit.path
        }
        var counts: [SearchCategory: Int] = [:]
        return all.filter { counts[$0.category, default: 0] += 1; return counts[$0.category]! <= limit }.map { entry in
            var hit = entry.hit
            if forDisplay { hit.level = entry.level }
            return hit
        }
    }
}

/// 只查独立索引时也沿用面板的名称排序，不把打开记录另作候选。
package func rankedIndexHits(_ hits: [FileHit], query: FileQuery, settings: FilesSettings) -> [FileHit] {
    FileMerge(hits, pinned: Set(settings.pins.map(\.place.path)), opens: settings.opens.ranks(), isByTime: query.isByTime).sorted()
}
