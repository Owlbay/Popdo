import Foundation
import SearchCommon

/// 这次查询时各个目录在哪里。结果的副标题、目录线索和「不查找」都按它算。
struct FilePlaces: Sendable {
    struct Root: Sendable, Equatable { var id: UUID, title: String, path: String }
    static let home = URL.homeDirectory.path
    /// 查得到的目录，里层的在前。
    private let roots: [Root]
    /// 命中要隐藏的目录：读不了、不在线。
    private let hidden: [String]
    init(roots: [Root], hidden: [String] = []) { self.roots = roots.sorted { $0.path.count > $1.path.count }; self.hidden = hidden }
    /// - Parameter known: 各目录此刻的状态；没有独立索引时是 nil，照设置里记的位置。
    init(_ settings: FilesSettings, _ known: [RootStatus]?) {
        guard let known else { self.init(roots: settings.roots.map { Root(id: $0.id, title: $0.title, path: $0.path) }); return }
        let recorded = Dictionary(settings.roots.map { ($0.id, $0.path) }, uniquingKeysWith: { first, _ in first })
        self.init(roots: known.compactMap { root in root.display.hidesResults ? nil : root.path.map { Root(id: root.id, title: root.title, path: $0) } },
                  hidden: known.compactMap { $0.display.hidesResults ? $0.path ?? recorded[$0.id] : nil })
    }

    static func contains(_ path: String, in folder: String) -> Bool { path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/") }
    func root(of path: String) -> Root? { roots.first { Self.contains(path, in: $0.path) } }
    func root(_ id: UUID) -> Root? { roots.first { $0.id == id } }
    func isHidden(_ path: String) -> Bool {
        guard let cover = hidden.filter({ Self.contains(path, in: $0) }).map(\.count).max() else { return false }
        return root(of: path).map { $0.path.count <= cover } ?? true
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
        if let title = roots.first(where: { $0.path == path })?.title, title != name { all.append(title) }
        if isTop, let title = FolderNames.home[name] { all.append(title) }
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
    private let matcher: FileMatcher
    private var keys: [String: NameKey] = [:], scopes: [String: CacheScope?] = [:]

    init(query: FileQuery, places: FilePlaces, excludes: ExcludeFilter, disk: (any FileDisk)?, place: String?, inContents: Bool, now: Date = .now) {
        self.query = query; self.places = places; self.excludes = excludes; self.disk = disk; self.place = place; self.inContents = inContents
        matcher = FileMatcher(query, now: now)
    }
    mutating func hit(_ file: SpotlightFile) -> FileHit? {
        let path = file.path.count > 1 && file.path.hasSuffix("/") ? String(file.path.dropLast()) : file.path
        let name = (path as NSString).lastPathComponent, isHere = place == (path as NSString).deletingLastPathComponent
        guard let level = matcher.level(name, Names.key(name), file.kind, modified: file.modified, size: file.size, isHere: isHere, inContents: inContents), !places.isHidden(path) else { return nil }
        if let place, path == place || !FilePlaces.contains(path, in: place) { return nil }
        guard allows(path, name, isFolder: file.kind == .folder) else { return nil }
        if !query.folders.isEmpty, !(isHere && matcher.named(name) != nil) {
            let ancestors = places.ancestors(of: path, from: place).map { $0.map { nameKey(of: $0) } }
            if !matcher.accepts(ancestors: ancestors) { return nil }
        }
        return FileHit(path: path, kind: file.kind, level: level, modified: file.modified, size: file.kind == .folder ? nil : file.size)
    }
    private mutating func nameKey(of name: String) -> NameKey {
        if let key = keys[name] { return key }
        let key = Names.key(name)
        keys[name] = key
        return key
    }
    /// 与 `ExcludeFilter.allows` 一样逐段看；一批结果多半在同一些文件夹里，每个只判一次。
    private mutating func allows(_ path: String, _ name: String, isFolder: Bool) -> Bool {
        let base = places.base(of: path, in: place)
        if path == base { return true }
        guard FilePlaces.contains(path, in: base), let scope = scope(of: (path as NSString).deletingLastPathComponent, from: base) else { return false }
        return verdict(name, at: path, isFolder: isFolder, in: scope).isListed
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
    private func verdict(_ name: String, at path: String, isFolder: Bool, in scope: CacheScope) -> ExcludeFilter.Verdict {
        excludes.verdict(name, at: path, isFolder: isFolder, isHidden: { if case .found(let facts)? = disk?.look(path) { facts.isHidden } else { false } }(), in: scope, signs: isFolder ? signs(of: path) : nil)
    }
    /// 一个文件夹旁边与里面的情况。看不到盘就都是不知道，不套内置规则。
    private func signs(of path: String) -> CacheSigns {
        let disk = disk, parent = (path as NSString).deletingLastPathComponent
        func has(_ name: String, in folder: String) -> Bool? {
            switch disk?.look((folder as NSString).appendingPathComponent(name)) { case .found: true; case .missing: false; case .unknown, nil: nil }
        }
        // 云端没下载的文件夹，看里面一眼就会触发下载。用到才问。
        func reachable() -> (any FileDisk)? { if case .found(let facts)? = disk?.look(path), !facts.isPlaceholder { disk } else { nil } }
        return CacheSigns(beside: { has($0, in: parent) }, inside: { reachable() == nil ? nil : has($0, in: path) }, names: { reachable()?.names(in: path) },
                          head: { reachable()?.head((path as NSString).appendingPathComponent($0), $1) })
    }
}

/// 两路结果按路径合并（FIL-04），不同目录的同名文件各算一项。
struct FileMerge: Sendable {
    /// 每一路至多留多少，最后至多列多少。
    static let kept = 200, shown = 50
    private var hits: [String: FileHit] = [:]
    init(_ found: [FileHit] = []) { add(found) }
    var paths: Set<String> { Set(hits.keys) }
    mutating func remove(_ isGone: (String) -> Bool) { hits = hits.filter { !isGone($0.key) } }

    mutating func add(_ found: [FileHit]) {
        for new in found {
            guard var old = hits[new.path] else { hits[new.path] = new; continue }
            old.level = min(old.level, new.level)
            old.modified = old.modified ?? new.modified; old.size = old.size ?? new.size
            // 索引给的文件号留着，执行前要凭它复核。
            if old.root == nil { old.root = new.root; old.inode = new.inode; if new.root != nil { old.kind = new.kind } }
            hits[new.path] = old
        }
    }
    /// 级别好的在前，再是名称短的、改得晚的、路径。次序与到达先后无关。
    func sorted(limit: Int = shown) -> [FileHit] {
        Array(hits.values.sorted { a, b in
            if a.level != b.level { return a.level < b.level }
            let (x, y) = (a.name.count, b.name.count)
            if x != y { return x < y }
            let (s, t) = (a.modified ?? .distantPast, b.modified ?? .distantPast)
            return s != t ? s > t : a.path < b.path
        }.prefix(limit))
    }
}
