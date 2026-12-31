import Contracts
import Foundation
import SearchCommon

/// 查询时一个根目录的情况，由主线程给。
struct RootView: Sendable {
    var id: UUID, title: String, path: String?, display: RootStatus.Display, isPaused: Bool, isLocal: Bool
}
struct Found: Sendable {
    var hits: [FileHit] = [], links: [FileHit] = [], hidden: Set<UUID> = [], stale: Set<UUID> = [], counts: [SearchCategory: SearchCount] = [:]
    /// 查之前看了一眼，发现已经进不去的。
    var lost: [UUID: RootStatus.Display] = [:]
}

/// 索引库的只读连接，搜索面板开着时才有。名称先用三字索引挑候选，再按原规则核对。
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

    /// - Parameters:
    ///   - limit: 文件夹与文件各至多这么多条。
    ///   - isSkipped: 找的是被内置规则略过的文件夹。
    func find(_ query: FileQuery, limit: Int, isSkipped: Bool = false, now: Date = .now, in roots: [RootView], by flag: StopFlag) throws -> Found {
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
            let scan = try database.snapshot {
                var scan = try Scan(query, now: now, isSkipped: isSkipped, limit: limit, roots: roots, database: database)
                try database.interruptible(by: flag) { try scan.run() }
                return scan
            }
            answer.hits = scan.hits.map { see($0, in: roots, by: flag) }; answer.links = scan.links.map { see($0, in: roots, by: flag) }; answer.hidden = scan.hidden; answer.stale = scan.stale; answer.counts = scan.counts
            return answer
        } catch { if error as? StoreFailure != .interrupted { opened = nil }; throw error }
    }
    /// 库里没记在哪个设备、下没下载，当场看一眼。网络盘可能不答复，不看；文件号对不上的已经换了一个，不把两个拼成一对。
    private func see(_ hit: FileHit, in roots: [RootView], by flag: StopFlag) -> FileHit {
        guard !flag.isRaised, roots.first(where: { $0.id == hit.root })?.isLocal == true, case .found(let item) = disk.look(hit.path), item.inode == hit.inode else { return hit }
        var hit = hit
        hit.device = UInt64(UInt32(bitPattern: item.device)); hit.isRemote = item.isPlaceholder
        return hit
    }
    /// 旧版写的库还没有这张表，当成一个都没略过。
    private static func hasSkipped(_ database: Database) throws -> Bool { try database.first("select 1 from sqlite_master where name = 'skipped'") { $0.int(0) } != nil }
    /// 这些位置里，自己或某个上级被内置规则略过了的，各是哪一条。
    func skips(_ paths: [String], in roots: [RootView]) throws -> [String: CacheRule.ID] {
        if opened == nil { opened = try Self.open(in: folder) }
        guard let database = opened else { return [:] }
        do {
            return try database.snapshot {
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
            }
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
    /// 先后照它，名额也照它给。`reworded` 是 1 的换成同义词才对上，排在照原字对上的后面，次序与 `FileMerge` 一致。
    private typealias Rank = (level: Int, reworded: Int64, length: Int64, modified: Int64, match: FileWord.Match, depth: Int)
    private struct Candidate { var rank: Rank, id: Int64, name: String, path: String, kind: Int64, size: Int64, inode: UInt64, root: UUID }
    /// 一个目录：在哪里、归哪个根目录、对上了几条线索。
    private struct Folder {
        var path: String?
        /// 里层的在前。
        var covers: [Int]
        var clues = 0, isInPlace = false
    }
    private let query: FileQuery, isByTime, isSkipped: Bool, limit: Int, roots: [RootView], database: Database, matcher: FileMatcher, titles: [String: [String]]
    private let word: FileWord?
    private var tops: [Int64: [Int]] = [:], place: Int64?
    /// 限定的目录现在在哪里。
    private let placePath: String?
    /// 在限定的目录里面、却有自己一棵树的根目录：从限定的那一行往下走不到它们。
    private var inPlace: Set<Int64> = []
    private var folders: [Int64: Folder] = [:]
    /// 一类里最好的那几条；`isCut` 是还有别的没留下。
    private struct Board { var best: [Candidate] = [], isCut = false }
    /// 文件夹、文件各一份，互不占名额；末一份是只要文件夹时的链接，见 `IndexAnswer.links`。
    private var boards = [Board(), Board(), Board()]
    /// 文件已经记下「没列全」后留一份末位分数。后来入榜的只会更好。
    private var floor: Rank?
    /// 还要接着找「有命中但被隐藏」的根目录。
    private var unseen: Set<UUID>
    private(set) var hidden: Set<UUID> = [], stale: Set<UUID> = []
    var hits: [FileHit] { hits(boards[0].best + boards[1].best) }
    var links: [FileHit] { hits(boards[2].best) }
    private func hits(_ found: [Candidate]) -> [FileHit] {
        found.sorted { isBetter($0.rank, $0.name, than: $1) }.map { found in
            FileHit(path: found.path, kind: Self.kind(found.kind), level: found.rank.level, isReworded: found.rank.reworded != 0,
                    modified: Self.date(found.rank.modified), size: Self.kind(found.kind) == .folder ? nil : found.size, root: found.root, inode: found.inode)
        }
    }

    var counts: [SearchCategory: SearchCount] {
        [SearchCategory.folders: boards[0], .files: boards[1]].filter { query.category == nil || query.category == $0.key }.mapValues { SearchCount(value: $0.best.count, isExact: !$0.isCut) }
    }

    init(_ query: FileQuery, now: Date, isSkipped: Bool, limit: Int, roots: [RootView], database: Database) throws {
        word = FileWord(query)
        self.query = query; isByTime = query.isByTime; self.isSkipped = isSkipped; self.limit = limit; self.roots = roots; self.database = database
        matcher = FileMatcher(query, now: now)
        titles = Dictionary(roots.compactMap { root in root.display.hidesResults ? nil : root.path.map { ($0, FolderNames.others(root.title, at: $0)) } }, uniquingKeysWith: { first, _ in first })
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
        // 限定的目录索引里没有：没有可找的，也就说不准有几条。
        if query.place != nil, place == nil { for board in boards.indices { boards[board].isCut = true } }
        if limit < 1 || query.place != nil && place == nil && inPlace.isEmpty { return }
        var values: [Database.Value] = [], tests: [String] = [], levels: [String] = [], originals: [String] = []
        func bind(_ value: Database.Value) -> String { values.append(value); return "?\(values.count)" }
        // 与 `FileQuery.slashed` 同一个换法。
        func name(for needle: String) -> String { needle.contains("/") ? "replace(fold, ':', '/')" : "fold" }
        for written in query.words {
            let word = query.needle(written), isPhrase = query.phrases.contains(written)
            if word.isEmpty { continue }
            let fold = name(for: word), text = bind(.text(word)), length = bind(.int(Int64(word.unicodeScalars.count)))
            let original = isPhrase ? "instr(\(fold), \(text))" : "instr(\(fold), \(text)) or instr(py, \(bind(.text(Names.spelling(word))))) or instr(ini, \(text))"
            // 换成同义词才对上的，下面落到「包含」那一级。
            let others = isPhrase ? [] : FileQuery.spellings(word).dropFirst().map { "instr(\(fold), \(bind(.text($0))))" }
            if !others.isEmpty { originals.append("(\(original))") }
            tests.append("(\(([original] + others).joined(separator: " or ")))")
            levels.append("case when substr(\(fold), 1, \(length)) = \(text) then case when stem = \(length) or \(fold) = \(text) then 0 else 1 end \(isPhrase ? "" : "when substr(ini, 1, \(length)) = \(text) then 2 ")else 3 end")
        }
        if !query.extensions.isEmpty {
            tests.append("(" + query.extensions.map { suffix in "substr(fold, \(bind(.int(-Int64(suffix.unicodeScalars.count + 1))))) = \(bind(.text(".\(suffix)")))" }.joined(separator: " or ") + ")")
        }
        for word in query.excluded.flatMap({ FileQuery.spellings(query.needle($0)) }) where !word.isEmpty { tests.append("not instr(\(name(for: word)), \(bind(.text(word))))") }
        for size in query.sizes { tests.append("kind = 0 and size \(size.relation.rawValue) \(bind(.int(size.bytes)))") }
        if !matcher.periods.isEmpty {
            func time(_ date: Date) -> String { bind(.int(Int64((date.timeIntervalSince1970 * 1_000_000).rounded()))) }
            tests.append("(" + matcher.periods.map { "mtime >= \(time($0.lowerBound)) and mtime < \(time($0.upperBound))" }.joined(separator: " or ") + ")")
        }
        // 种类要看系统的文件类型，写不成 SQL，留给 `consider`；没有后缀的先去掉。
        if !query.types.isEmpty { tests.append("kind <> 2 and instr(fold, '.')") }
        var level = levels.isEmpty ? "3" : levels.count == 1 ? levels[0] : "max(\(levels.joined(separator: ", ")))", named = "0"
        // 同一个名称可能有两种编码写法，盘上是哪种都要对上。
        if let place, !query.literals.isEmpty {
            let here = "parent = \(bind(.int(place)))", same = query.literals.map { text in "name in (" + [text, text.precomposedStringWithCanonicalMapping, text.decomposedStringWithCanonicalMapping].map { bind(.text($0)) }.joined(separator: ", ") + ")" }
            named = "(\(here) and (\(same.joined(separator: " or "))))"
            level = "case \(same.enumerated().map { "when \(here) and \($0.element) then \($0.offset)" }.joined(separator: " ")) else max(\(level), \(matcher.best)) end"
            if !tests.isEmpty { tests = ["(\(named) or \(tests.joined(separator: " and ")))"] }
        }
        let reworded = originals.isEmpty ? "0" : "not (\(originals.joined(separator: " and ")))"
        // 看起来像一个文件的文件夹归文件，名称里都有点。
        tests.append(isSkipped ? "kind = 3 and id in (select entry from skipped)" : query.category == .folders ? "kind in (1, 2)" : query.category == .files ? "(kind in (0, 2) or kind = 1 and instr(fold, '.'))" : "kind <> 3")
        // 先读候选编号，按原来的编号顺序裁掉同分项。没有合适的词或旧库尚未补齐时仍按编号扫。
        let source: String, order: String
        if !isSkipped, let pattern = NameIndex.pattern(query), try NameIndex.ready(database) {
            source = "(select rowid as hit from name_grams where name_grams match \(bind(.text(pattern)))) cross join entry on entry.id = hit"
            order = " order by hit"
        } else {
            source = "entry"
            order = ""
        }
        try database.each("select id, parent, \(level), length(name), mtime, kind, size, inode, name, \(named), \(reworded) from \(source) where id > 0 and tree > 0 and \(tests.joined(separator: " and "))\(order)", values) { row in
            let kind = row.int(5), modified = row.int(4)
            // 命中很多时，排不到末位的普通文件不再取名、分类或访问榜单。同一时间改的仍要比名称。
            if kind == Schema.Kind.file, isByTime, let floor, modified < floor.modified { return true }
            var rank: Rank = (Int(row.int(2)), row.int(10), row.int(3), modified, .ordinary, 0)
            // 先假设是整词，仍排不进榜的就不用把名称读回 Swift。
            if let word, rank.reworded == 0, rank.level == 1 || rank.level == 3 {
                rank.match = .whole
                if kind == Schema.Kind.file, let floor, !Self.ranksBefore(rank, floor) { return true }
                rank.match = word.match(row.text(8), level: rank.level)
            }
            if kind == Schema.Kind.file, !isByTime, let floor, !Self.ranksBefore(rank, floor) { return true }
            let isFolder = isSkipped || kind == Schema.Kind.folder && !Packages.contains(row.text(8)), isLink = query.category == .folders && kind == Schema.Kind.link, board = isFolder ? 0 : isLink ? 2 : 1
            if let category = query.category, (category == .folders) != isFolder, !isLink { return true }
            // 名称相同的看在第几层，要先走一遍上级：上面照最浅的算仍排不进的已经去掉了。限定了目录时不看，与 `FileRelevance` 一致。
            if rank.level == 0, query.place == nil, let path = try spot(row.int(0), parent: row.int(1), row.text(8))?.1 { rank.depth = path.utf8.count { $0 == UInt8(ascii: "/") } }
            let isGood = boards[board].best.count < limit || isBetter(rank, row.text(8), than: boards[board].best[limit - 1])
            if !isGood {
                boards[board].isCut = true
                if board == 1, unseen.isEmpty { floor = boards[1].best[limit - 1].rank }
            }
            if isGood || !unseen.isEmpty { try consider(row, rank, isGood: isGood, board) }
            return true
        }
    }
    private static func date(_ modified: Int64) -> Date { Date(timeIntervalSince1970: Double(modified) / 1_000_000) }
    private static func ranksBefore(_ new: Rank, _ old: Rank) -> Bool {
        let a = new.match.level(new.level), b = old.match.level(old.level)
        if a != b { return a < b }
        if new.reworded != old.reworded { return new.reworded < old.reworded }
        if new.match != old.match { return new.match.rawValue < old.match.rawValue }
        if new.length != old.length { return new.length < old.length }
        if new.depth != old.depth { return new.depth < old.depth }
        return new.modified > old.modified
    }
    private func isBetter(_ new: Rank, _ name: @autoclosure () -> String, than old: Candidate) -> Bool {
        if !isByTime { return Self.ranksBefore(new, old.rank) }
        // 十几万行都要比：先比存着的整数，同时改的才换成日期。
        if new.modified != old.rank.modified { return new.modified > old.rank.modified }
        let same = Self.date(new.modified)
        return FileQuery.isNewer(same, than: same, names: (name(), old.name)) ?? false
    }

    private mutating func consider(_ row: Database.Row, _ rank: Rank, isGood: Bool, _ board: Int) throws {
        let id = row.int(0), kind = row.int(5), name = row.text(8), isNamed = row.int(9) != 0
        if id == place { return }
        if !isNamed, !matcher.passes(name, Self.kind(kind), modified: Self.date(rank.modified), size: row.int(6)) { return }
        guard let (folder, path) = try spot(id, parent: row.int(1), name), !folder.covers.isEmpty, query.place == nil || folder.isInPlace else { return }
        let own = roots[folder.covers[0]]
        guard isNamed || matcher.hasAllClues(folder.clues) || path == nil else { return }
        guard let path, let root = seen(folder.covers) else {
            if unseen.remove(own.id) != nil { hidden.insert(own.id) }
            return
        }
        guard isGood else { return }
        // 套着的几个都暂停了才会过期；有一个在听就是新的。
        if folder.covers.allSatisfy({ roots[$0].isPaused }) { stale.insert(root.id) }
        let new = Candidate(rank: rank, id: id, name: name, path: path, kind: kind, size: row.int(6), inode: UInt64(bitPattern: row.int(7)), root: root.id)
        var index = 0, end = boards[board].best.count
        while index < end { let middle = (index + end) / 2; if isBetter(rank, name, than: boards[board].best[middle]) { end = middle } else { index = middle + 1 } }
        boards[board].best.insert(new, at: index)
        if boards[board].best.count > limit { boards[board].best.removeLast(); boards[board].isCut = true }
    }
    /// 略过的文件夹也是文件夹。
    private static func kind(_ stored: Int64) -> FileHit.Kind { switch stored { case Schema.Kind.file: .file; case Schema.Kind.link: .link; default: .folder } }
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
        if let titles = titles[path] { all += titles } else if let titles = FolderNames.aliases[name], (path as NSString).deletingLastPathComponent == Self.home { all += titles }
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

/// 供同一包内的本机工具使用。只读现有库，不启动目录扫描、监听或 Spotlight。
package struct ReadOnlyIndex: Sendable {
    private let folder: URL
    package let roots: [RootStatus]

    /// 都是小写。`bases` 是现在看得到的根目录。
    private let excluded: [String], bases: [String]
    package init(folder: URL, records: [RootRecord], excluding paths: [String]) throws {
        self.folder = folder
        excluded = paths.map { $0.lowercased() }
        let volumes = SystemVolumes(), disk = SystemFileTree()
        let facts = IndexSummary.read(in: folder)
        if !records.isEmpty, facts.isEmpty { throw CocoaError(.fileReadUnknown) }
        roots = records.map { record in
            let fact = facts[record.id], volume = volumes.find(record.volume)
            let path = volume?.path(of: record.relative)
            let status: RootStatus.Display
            if volume?.isLocal != true || path == nil { status = .offline }
            else if let path, case .missing = disk.look(path) { status = .missing }
            else if let path, !disk.canEnter(path) { status = .denied }
            else if record.isPaused { status = .paused }
            else if fact?.mode == Schema.Mode.rebuilding { status = .rebuilding }
            else if fact?.mode != Schema.Mode.normal { status = .scanning }
            else { status = .current }
            return RootStatus(id: record.id, title: record.title, path: path, display: status, count: fact?.count ?? 0,
                              bytes: fact?.bytes ?? 0, checkedAt: fact?.checkedAt)
        }
        bases = roots.compactMap { $0.display.hidesResults ? nil : $0.path?.lowercased() }
    }

    private var views: [RootView] {
        roots.compactMap { root in
            guard !root.display.hidesResults, let path = root.path else { return nil }
            return RootView(id: root.id, title: root.title, path: path, display: root.display, isPaused: root.display == .paused, isLocal: true)
        }
    }

    package func search(_ query: FileQuery, limit: Int) async throws -> (hits: [FileHit], truncated: Bool) {
        let reader = IndexReader(folder: folder, disk: SystemFileTree()), flag = StopFlag()
        return try await withTaskCancellationHandler {
            var asked = limit
            while true {
                let found = try await reader.find(query, limit: asked, in: views, by: flag), hits = found.hits.filter { allows($0.path) }
                // 排除了的旧行占掉了名额：多要一些再滤，不然排在后面、该给的就没了。
                let isShort = found.counts.contains { category, count in !count.isExact && hits.count { FileQuery.category(of: $0.name, $0.kind) == category } < limit }
                if !isShort { return (hits, found.counts.values.contains { !$0.isExact }) }
                asked *= 4
            }
        } onCancel: { flag.raise() }
    }

    /// 暂停或仍在核对的目录里可能还有旧行，排除路径对工具查询和读图立即生效。
    /// 与索引同一个规矩：单独添加过的目录，它本身和它的上级不受规则约束。
    private func allows(_ path: String) -> Bool {
        guard !excluded.isEmpty else { return true }
        func isInside(_ path: String, _ folder: String) -> Bool { path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/") }
        let name = path.lowercased()
        return bases.contains { base in isInside(name, base) && !excluded.contains { isInside(name, $0) && !isInside(base, $0) } }
    }

    /// 逐级核对库里的实际名称。文件号在读取时与已经打开的文件描述符比对，不跟随链接。
    package func fileID(at path: String) throws -> UInt64? {
        guard allows(path) else { return nil }
        let roots = views
        guard let db = try IndexReader.open(in: folder) else { return nil }
        return try db.snapshot {
            let tops = try RootRow.tops(of: roots, RootRow.all(in: db), in: db)
            for (index, entry) in tops {
                guard let base = roots[index].path else { continue }
                let prefix = base == "/" ? "/" : base + "/"
                guard path.hasPrefix(prefix) else { continue }
                let parts = path.dropFirst(prefix.count).split(separator: "/").map(String.init)
                guard let id = try db.walk(from: entry, parts) else { continue }
                return try db.first("select inode from entry where id = ? and kind = ? and tree > 0", .int(id), .int(Schema.Kind.file)) {
                    UInt64(bitPattern: $0.int(0))
                }
            }
            return nil
        }
    }
}
