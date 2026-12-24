import Foundation
import SearchCommon

/// 这次查询时各个目录在哪里。结果的副标题、目录线索和「不查找」都按它算。
struct FilePlaces: Sendable {
    struct Root: Sendable, Equatable { var id: UUID, title: String, path: String }
    static let home = URL.homeDirectory.path
    /// 家目录里系统自带的几个，访达里显示的是中文名。不问系统：那要读这些受保护的目录。
    private static let titles = ["Desktop": "桌面", "Documents": "文稿", "Downloads": "下载", "Movies": "影片", "Music": "音乐", "Pictures": "图片",
                                 "Public": "公共", "Library": "资源库", "Applications": "应用程序"]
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
    func base(of path: String) -> String { root(of: path)?.path ?? (Self.contains(path, in: Self.home) ? Self.home : "/") }

    /// 「合同 / 2026」：根目录的显示名加相对的上级目录。
    func subtitle(of path: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        guard let root = root(of: path), path != root.path else { return location(of: path) }
        return ([root.title] + Self.parts(parent, below: root.path)).joined(separator: " / ")
    }
    /// 同上，不管已添加的目录：它们自己在哪里也这样写。
    func location(of path: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        if path != Self.home, Self.contains(path, in: Self.home) {
            var parts = Self.parts(parent, below: Self.home)
            if let first = parts.first { parts[0] = Self.titles[first] ?? first }
            return (["个人"] + parts).joined(separator: " / ")
        }
        let parts = Self.parts(parent, below: "/")
        return parts.isEmpty ? "/" : (parts.first == "Volumes" && parts.count > 1 ? Array(parts.dropFirst()) : parts).joined(separator: " / ")
    }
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
        if isTop, let title = Self.titles[name] { all.append(title) }
        return all
    }
    private static func parts(_ path: String, below base: String) -> [String] {
        contains(path, in: base) ? path.dropFirst(base.count).split(separator: "/").map(String.init) : []
    }
}

/// 系统搜索给的每一项在这里过一遍：条件、「不查找」、隐藏的目录。在后台用，同一次查询里记住看过的目录。
struct FileFilter {
    let query: FileQuery, places: FilePlaces, excludes: ExcludeFilter, disk: (any FileDisk)?
    /// 限定的确切目录。
    let place: String?
    let inContents: Bool
    private let matcher: FileMatcher
    private var keys: [String: NameKey] = [:], flags: [String: Bool] = [:]

    init(query: FileQuery, places: FilePlaces, excludes: ExcludeFilter, disk: (any FileDisk)?, place: String?, inContents: Bool) {
        self.query = query; self.places = places; self.excludes = excludes; self.disk = disk; self.place = place; self.inContents = inContents
        matcher = FileMatcher(query)
    }
    mutating func hit(_ file: SpotlightFile) -> FileHit? {
        let path = file.path.count > 1 && file.path.hasSuffix("/") ? String(file.path.dropLast()) : file.path
        let name = (path as NSString).lastPathComponent, key = Names.key(name)
        guard let level = matcher.level(key) ?? (inContents && matcher.accepts(key) ? 4 : nil), !places.isHidden(path) else { return nil }
        if let place, path == place || !FilePlaces.contains(path, in: place) { return nil }
        if query.onlyFolders, file.kind != .folder || Packages.contains(name) { return nil }
        let excludes = excludes
        guard excludes.allows(path, under: place ?? places.base(of: path), isFolder: file.kind == .folder, isHidden: { isHidden($0) }) else { return nil }
        if !query.folders.isEmpty {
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
    private mutating func isHidden(_ path: String) -> Bool {
        if let flag = flags[path] { return flag }
        let flag = if case .found(let facts)? = disk?.look(path) { facts.isHidden } else { false }
        flags[path] = flag
        return flag
    }
}

/// 两路结果按路径合并（FIL-04），不同目录的同名文件各算一项。
struct FileMerge: Sendable {
    /// 每一路至多留多少，最后至多列多少。
    static let kept = 200, shown = 50
    private var hits: [String: FileHit] = [:]
    init(_ found: [FileHit] = []) { add(found) }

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
