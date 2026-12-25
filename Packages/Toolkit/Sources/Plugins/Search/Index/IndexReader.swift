import Foundation
import SearchCommon

/// 查询时一个根目录的情况，由主线程给。
struct RootView: Sendable {
    var id: UUID, title: String, path: String?, display: RootStatus.Display, isPaused: Bool, isLocal: Bool
}
struct Found: Sendable {
    var hits: [FileHit] = [], hidden: Set<UUID> = [], stale: Set<UUID> = []
    /// 查之前看了一眼，发现已经进不去的。
    var lost: [UUID: RootStatus.Display] = [:]
}

/// 索引库的只读连接，搜索面板开着时才有。名称顺序扫一遍：十万项约几十毫秒，不必另建全文索引。
actor IndexReader {
    private let folder: URL, disk: any FileTree
    private var opened: Database?
    init(folder: URL, disk: any FileTree) { self.folder = folder; self.disk = disk }

    /// 还没有库、或版本不认识时是 nil。
    static func open(in folder: URL) throws -> Database? {
        let file = folder.appending(path: Schema.file)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let database = try Database(file, reading: true)
        return try database.first("pragma user_version") { $0.int(0) } == Schema.version ? database : nil
    }
    func close() { opened = nil }

    /// - Parameter isSkipped: 找的是被内置规则略过的文件夹。
    func find(_ query: FileQuery, limit: Int, isSkipped: Bool = false, in roots: [RootView], by flag: StopFlag) throws -> Found {
        if flag.isRaised { throw StoreFailure.interrupted }
        var answer = Found(), roots = roots
        // 权限可能刚被收回，那没有通知：查之前先看进不进得去，里面的名称当场不再出现（FIL-02）。网络盘可能不答复，不等它。
        for index in roots.indices where !roots[index].display.hidesResults && roots[index].isLocal {
            guard let path = roots[index].path, !disk.canEnter(path) else { continue }
            let now: RootStatus.Display = if case .missing = disk.look(path) { .missing } else { .denied }
            roots[index].display = now
            answer.lost[roots[index].id] = now
        }
        if opened == nil { opened = try Self.open(in: folder) }
        guard let database = opened, try !isSkipped || Self.hasSkipped(database) else { return answer }
        do {
            var scan = try Scan(query, isSkipped: isSkipped, limit: limit, roots: roots, database: database)
            try database.interruptible(by: flag) { try scan.run() }
            answer.hits = scan.hits; answer.hidden = scan.hidden; answer.stale = scan.stale
            return answer
        } catch { if error as? StoreFailure != .interrupted { opened = nil }; throw error }
    }
    /// 旧版写的库还没有这张表，当成一个都没略过。
    private static func hasSkipped(_ database: Database) throws -> Bool { try database.first("select 1 from sqlite_master where name = 'skipped'") { $0.int(0) } != nil }
    /// 这些位置里，自己或某个上级被内置规则略过了的，各是哪一条。
    func skips(_ paths: [String], in roots: [RootView]) throws -> [String: CacheRule.ID] {
        if opened == nil { opened = try Self.open(in: folder) }
        guard let database = opened else { return [:] }
        do {
            guard try Self.hasSkipped(database) else { return [:] }
            let tops = try RootRow.tops(of: roots, RootRow.all(in: database), in: database)
            var found: [String: CacheRule.ID] = [:]
            for path in paths {
                // 最里层的那个已添加目录说了算，它自己从不略过。
                guard let (index, names) = roots.indices.compactMap({ index in roots[index].path.flatMap { Relative.parts(path, below: $0) }.map { (index, $0) } }).min(by: { $0.1.count < $1.1.count }), var current = tops[index] else { continue }
                var above: CacheRule.ID?
                for (depth, name) in names.enumerated() {
                    guard let next = try database.child(name, of: current) else { found[path] = above; break }
                    current = next
                    above = try database.first("select rule from skipped where entry = ?", .int(current)) { $0.text(0) }
                    if depth == names.count - 1 { found[path] = above }
                }
            }
            return found
        } catch { opened = nil; throw error }
    }
}

/// 库里的一个根目录。
private struct RootRow {
    var key: String, volume: Int64, relative: String, entry: Int64
    static func all(in database: Database) throws -> [RootRow] {
        try database.all("select key, volume, relative, entry from root") { RootRow(key: $0.text(0), volume: $0.int(1), relative: $0.text(2), entry: $0.int(3)) }
    }
    /// 各个根目录在库里是哪一行；键是 `roots` 的下标。还没扫到的没有。
    static func tops(of roots: [RootView], _ stored: [RootRow], in database: Database) throws -> [Int: Int64] {
        var tops: [Int: Int64] = [:]
        for (index, root) in roots.enumerated() {
            guard let own = stored.first(where: { $0.key == root.id.uuidString }) else { continue }
            if let entry = own.entry != 0 ? own.entry : try find(own.relative, on: own.volume, stored, in: database) { tops[index] = entry }
        }
        return tops
    }
    /// 一个位置在库里是哪一行：从套着它的最里层的那棵树走过去。
    static func find(_ relative: String, on volume: Int64, _ stored: [RootRow], in database: Database) throws -> Int64? {
        for outer in stored.filter({ $0.entry != 0 && $0.volume == volume }).sorted(by: { $0.relative.utf8.count > $1.relative.utf8.count }) {
            if let names = Relative.parts(relative, below: outer.relative), let entry = try database.walk(from: outer.entry, names) { return entry }
        }
        return nil
    }
}

/// 一次查询。条件里能写成 SQL 的都写进去，要看上级目录的留给够格上榜的那几百个。
private struct Scan {
    private struct Candidate { var level: Int64, length: Int64, modified: Int64, id: Int64, path: String, kind: Int64, size: Int64, inode: UInt64, root: UUID }
    /// 一个目录：在哪里、归哪个根目录、对上了几条线索。
    private struct Folder {
        var path: String?
        /// 里层的在前。
        var covers: [Int]
        var clues = 0, isInPlace = false
    }
    private let query: FileQuery, isSkipped: Bool, limit: Int, roots: [RootView], database: Database, matcher: FileMatcher, titles: [String: String]
    private var tops: [Int64: [Int]] = [:], place: Int64?
    /// 限定的目录现在在哪里。
    private let placePath: String?
    /// 在限定的目录里面、却有自己一棵树的根目录：从限定的那一行往下走不到它们。
    private var inPlace: Set<Int64> = []
    private var folders: [Int64: Folder] = [:]
    private var best: [Candidate] = []
    /// 还要接着找「有命中但被隐藏」的根目录。
    private var unseen: Set<UUID>
    private(set) var hidden: Set<UUID> = [], stale: Set<UUID> = []
    var hits: [FileHit] {
        best.map { found in
            FileHit(path: found.path, kind: found.kind == Schema.Kind.folder || isSkipped ? .folder : found.kind == Schema.Kind.link ? .link : .file, level: Int(found.level),
                    modified: Date(timeIntervalSince1970: Double(found.modified) / 1_000_000), size: found.kind == Schema.Kind.folder || isSkipped ? nil : found.size, root: found.root, inode: found.inode)
        }
    }

    init(_ query: FileQuery, isSkipped: Bool, limit: Int, roots: [RootView], database: Database) throws {
        self.query = query; self.isSkipped = isSkipped; self.limit = limit; self.roots = roots; self.database = database
        matcher = FileMatcher(query)
        titles = Dictionary(roots.compactMap { root in root.display.hidesResults ? nil : root.path.map { ($0, root.title) } }, uniquingKeysWith: { first, _ in first })
        unseen = Set(roots.filter(\.display.hidesResults).map(\.id))
        placePath = query.place.flatMap { wanted in roots.first { $0.id == wanted.root }?.path.map { wanted.path.isEmpty ? $0 : ($0 as NSString).appendingPathComponent(wanted.path) } }
        let stored = try RootRow.all(in: database)
        for (index, entry) in try RootRow.tops(of: roots, stored, in: database).sorted(by: { $0.key < $1.key }) {
            tops[entry, default: []].append(index)
        }
        guard let wanted = query.place, let outer = stored.first(where: { $0.key == wanted.root?.uuidString }) else { return }
        let relative = Relative.join(outer.relative, wanted.path)
        place = try RootRow.find(relative, on: outer.volume, stored, in: database)
        inPlace = Set(stored.filter { $0.entry != 0 && $0.entry != place && $0.volume == outer.volume && Relative.parts($0.relative, below: relative) != nil }.map(\.entry))
    }

    mutating func run() throws {
        // 限定的目录索引里没有，或条件写不成：没有可找的。
        if limit < 1 || query.place != nil && place == nil && inPlace.isEmpty { return }
        var values: [Database.Value] = [], tests: [String] = [], levels: [String] = []
        func bind(_ value: Database.Value) -> String { values.append(value); return "?\(values.count)" }
        for word in query.words.map(Names.fold) where !word.isEmpty {
            let text = bind(.text(word)), sound = bind(.text(Names.spelling(word))), length = bind(.int(Int64(word.unicodeScalars.count)))
            tests.append("(instr(fold, \(text)) or instr(py, \(sound)) or instr(ini, \(text)))")
            levels.append("case when substr(fold, 1, \(length)) = \(text) then case when stem = \(length) or fold = \(text) then 0 else 1 end when substr(ini, 1, \(length)) = \(text) then 2 else 3 end")
        }
        if !query.extensions.isEmpty {
            tests.append("(" + query.extensions.map { suffix in "substr(fold, \(bind(.int(-Int64(suffix.unicodeScalars.count + 1))))) = \(bind(.text(".\(suffix)")))" }.joined(separator: " or ") + ")")
        }
        for word in query.excluded.map(Names.fold) where !word.isEmpty { tests.append("not instr(fold, \(bind(.text(word))))") }
        tests.append(isSkipped ? "kind = 3 and id in (select entry from skipped)" : query.onlyFolders ? "kind = 1" : "kind <> 3")
        let level = levels.isEmpty ? "3" : levels.count == 1 ? levels[0] : "max(\(levels.joined(separator: ", ")))"
        // `id > 0` 按编号走整张表；不写的话优化器会去用 `tree` 上的索引，反而更慢。
        try database.each("select id, parent, \(level), length(name), mtime, kind, size, inode, name from entry where id > 0 and tree > 0 and \(tests.joined(separator: " and "))", values) { row in
            let level = row.int(2), length = row.int(3), modified = row.int(4)
            let isGood = best.count < limit || Self.isBetter((level, length, modified), than: best[best.count - 1])
            if isGood || !unseen.isEmpty { try consider(row, level, length, modified, isGood: isGood) }
            return true
        }
    }
    private static func isBetter(_ new: (Int64, Int64, Int64), than old: Candidate) -> Bool { (new.0, new.1, -new.2) < (old.level, old.length, -old.modified) }

    private mutating func consider(_ row: Database.Row, _ level: Int64, _ length: Int64, _ modified: Int64, isGood: Bool) throws {
        let id = row.int(0), kind = row.int(5), name = row.text(8)
        if id == place || query.onlyFolders && Packages.contains(name) { return }
        guard let (folder, path) = try spot(id, parent: row.int(1), name), !folder.covers.isEmpty, query.place == nil || folder.isInPlace else { return }
        let own = roots[folder.covers[0]]
        guard matcher.hasAllClues(folder.clues) || path == nil else { return }
        guard let path, let root = seen(folder.covers) else {
            if unseen.remove(own.id) != nil { hidden.insert(own.id) }
            return
        }
        guard isGood else { return }
        // 套着的几个都暂停了才会过期；有一个在听就是新的。
        if folder.covers.allSatisfy({ roots[$0].isPaused }) { stale.insert(root.id) }
        let new = Candidate(level: level, length: length, modified: modified, id: id, path: path, kind: kind, size: row.int(6), inode: UInt64(bitPattern: row.int(7)), root: root.id)
        let index = best.firstIndex { Self.isBetter((level, length, modified), than: $0) } ?? best.count
        best.insert(new, at: index)
        if best.count > limit { best.removeLast() }
    }
    /// 套着的几个里最里层、现在看得到的那个。
    private func seen(_ covers: [Int]) -> RootView? { covers.first { !roots[$0].display.hidesResults }.map { roots[$0] } }
    /// 一项的上级情况与它自己的路径。根目录自己按它所在的位置算。
    private mutating func spot(_ id: Int64, parent: Int64, _ name: String) throws -> (Folder, String?)? {
        if parent == 0 {
            guard let covers = tops[id] else { return nil }
            let path = seen(covers)?.path
            var above = Folder(path: nil, covers: covers, isInPlace: inPlace.contains(id))
            if let path { above.clues = clues(above: (path as NSString).deletingLastPathComponent) }
            return (above, path)
        }
        guard var above = try folder(parent) else { return nil }
        if let own = tops[id] {
            above.covers = own + above.covers
            // 外层看不到、自己看得到的，按自己的位置算。
            if above.path == nil, let path = seen(own)?.path {
                if query.place == nil { above.clues = clues(above: (path as NSString).deletingLastPathComponent) }
                return (above, path)
            }
        }
        return (above, above.path.map { ($0 == "/" ? "" : $0) + "/" + name })
    }
    private mutating func folder(_ id: Int64) throws -> Folder? {
        if let known = folders[id] { return known }
        guard let (parent, name) = try database.first("select parent, name from entry where id = ?", .int(id), read: { ($0.int(0), $0.text(1)) }), parent >= 0,
              let (above, path) = try spot(id, parent: parent, name) else { return nil }
        var found = above
        found.path = path
        if id == place { found.isInPlace = true; found.clues = 0 }
        // 限定了目录就从它开始算线索，外面的不算。
        if let path, query.place == nil || found.isInPlace { found.clues = matcher.clues(found.clues, names(path)) }
        folders[id] = found
        return found
    }

    // MARK: 线索，与系统搜索那一路同一套叫法

    private static let home = URL.homeDirectory.path
    private func clues(above folder: String) -> Int {
        func isInside(_ outer: String) -> Bool { folder == outer || folder.hasPrefix(outer == "/" ? "/" : outer + "/") }
        var current = isInside(Self.home) ? Self.home : "", matched = 0
        if query.place != nil {
            guard let placePath, isInside(placePath) else { return 0 }
            current = placePath == "/" ? "" : placePath
            matched = matcher.clues(0, names(placePath))
        }
        for part in folder.dropFirst(current.count).split(separator: "/") {
            current += "/" + part
            matched = matcher.clues(matched, names(current))
        }
        return matched
    }
    private func names(_ path: String) -> [NameKey] {
        // 个人目录自己不算一条线索。
        if query.folders.isEmpty || path == Self.home && query.place == nil { return [] }
        let name = (path as NSString).lastPathComponent
        var all = [name]
        if let title = titles[path], title != name { all.append(title) }
        if let title = FolderNames.home[name], (path as NSString).deletingLastPathComponent == Self.home { all.append(title) }
        return all.map(Names.key)
    }
}

/// 组件没在运行时，设置页凭它知道每个目录收了多少。读完就关，不建库。
enum IndexSummary {
    static func read(in folder: URL?) -> [UUID: RootFacts] {
        guard let folder, let database = try? IndexReader.open(in: folder) else { return [:] }
        let rows = (try? database.all("select key, mode, count, checked_at from root", read: { (UUID(uuidString: $0.text(0)), $0.int(1), Int($0.int(2)), $0.optional(3)) })) ?? []
        let bytes = Double(Schema.bytes(in: folder)), all = Double(max(1, rows.reduce(0) { $0 + $1.2 }))
        return Dictionary(rows.compactMap { key, mode, count, checked in
            key.map { ($0, RootFacts(mode: mode, count: count, bytes: Int64(bytes * Double(count) / all), checkedAt: checked.map { Date(timeIntervalSince1970: Double($0)) }, isBusy: false)) }
        }, uniquingKeysWith: { first, _ in first })
    }
}
