import Foundation
import SearchCommon

/// 根目录此刻进不进得去。
enum Reach: Sendable, Equatable { case ok, offline, denied, missing }

/// 对账时交给库的一个根目录：用户要什么，加上刚看到的实际情况。
struct RootPlan: Sendable, Equatable {
    var key: UUID
    var isPaused: Bool
    var reach: Reach
    var volume: String
    var relative: String
    /// 现在在哪里；所在的卷不在线时没有。
    var path: String?
    /// 目录自己。进得去才有。
    var item: DiskItem?
    var hasStableIDs = false, isLocal = false
    /// 卷所在的设备。启动盘的根目录在只读的系统卷上，里面的在数据卷上，两个都算自己的。
    var device: Int32 = 0
    var isWorkable: Bool { reach == .ok && !isPaused }
}
/// 一个根目录在库里的情况。
struct RootFacts: Sendable, Equatable {
    var mode = Schema.Mode.scanning
    /// 收了多少项；重建时是已经核对过的。
    var count = 0
    var total: Int?
    var bytes: Int64 = 0
    var checkedAt: Date?
    var isBusy = true
    var hasUnreadable = false
}
struct StoreReport: Sendable {
    /// 库里的先后。主线程收到的次序不一定一样，凭它丢掉旧的。
    var stamp: Int
    var hasWork: Bool
    /// 扫描中至多每半秒给一次。
    var roots: [UUID: RootFacts]?
    /// 这几个根目录自己不对劲，要重新看。
    var lost: Set<UUID>
}

/// 索引库的唯一写入者。只做一件事：把「待核对目录」队列做空。首次扫描、文件事件、补漏、重建、移动都是往队列里放目录；
/// 队列落盘，所以暂停、崩溃、重启都从原处接着做。
actor IndexStore {
    struct Root {
        let id: Int64, key: UUID
        var volume: Int64, relative: String, entry: Int64 = 0, inode: UInt64 = 0, lastEvent: UInt64? = nil
        var mode = Schema.Mode.scanning, total: Int64? = nil, pass: Int64 = 0, count: Int64 = 0, checkedAt: Double? = nil
    }
    let folder: URL, disk: any FileTree, now: @Sendable () -> Date
    private let ownFolder: String

    private var opened: Database?
    private(set) var roots: [Int64: Root] = [:]
    private var volumes: [String: Int64] = [:]
    /// 每个根目录在库里是哪一行，以及它在谁的树里。目录结构变了就重算。
    private var tops: (roots: [Int64: [Int64]], entry: [Int64: Int64], owner: [Int64: Int64])?
    private var plans: [UUID: RootPlan] = [:]
    private var filter = ExcludeFilter([])
    /// 听到了、但里面没有要管的，所以没为它写库的事件号。它之前的都已经入队。
    private var heard: [UUID: UInt64] = [:]
    /// 核对过、还没写「上次检查」的。
    private var touched: Set<Int64> = []
    private var lost: Set<UUID> = []
    private var stamp = 0
    private var reported: ContinuousClock.Instant?

    init(folder: URL, disk: any FileTree, now: @escaping @Sendable () -> Date) {
        self.folder = folder; self.disk = disk; self.now = now
        let real = realpath(folder.path, nil)
        ownFolder = real.map { String(cString: $0) } ?? folder.path
        free(real)
    }

    // MARK: 开关

    private func database() throws -> Database {
        if let opened { return opened }
        let database = try Schema.open(in: folder)
        roots = [:]; volumes = [:]; tops = nil
        for (key, id) in try database.all("select key, id from volume", read: { ($0.text(0), $0.int(1)) }) { volumes[key] = id }
        for root in try database.all("select id, key, volume, relative, entry, inode, last_event, mode, total, pass, count, checked_at from root", read: { row in
            Root(id: row.int(0), key: UUID(uuidString: row.text(1)) ?? UUID(), volume: row.int(2), relative: row.text(3), entry: row.int(4), inode: UInt64(bitPattern: row.int(5)),
                 lastEvent: row.optional(6).map(UInt64.init(bitPattern:)), mode: row.int(7), total: row.optional(8), pass: row.int(9), count: row.int(10), checkedAt: row.optional(11).map(Double.init))
        }) { roots[root.id] = root }
        opened = database
        return database
    }
    /// 空闲时不留连接。
    func close() { opened = nil; tops = nil; unsaved = [] }
    /// 出错就整个重开：内存里的可能已经和库对不上。
    private func write<T>(_ body: (Database) throws -> T) throws -> T {
        do { let database = try database(); return try database.transaction { let value = try body(database); try saveRoots(database); return value } } catch { close(); throw error }
    }
    private var unsaved: Set<Int64> = []
    private func change(_ id: Int64, _ body: (inout Root) -> Void) {
        guard var root = roots[id] else { return }
        body(&root)
        roots[id] = root
        unsaved.insert(id)
    }
    private func saveRoots(_ database: Database) throws {
        for id in unsaved {
            guard let root = roots[id] else { continue }
            try database.run("update root set entry = ?, inode = ?, last_event = ?, mode = ?, total = ?, pass = ?, count = ?, checked_at = ? where id = ?",
                             .int(root.entry), .int(Int64(bitPattern: root.inode)), .optional(root.lastEvent.map(Int64.init(bitPattern:))), .int(root.mode), .optional(root.total),
                             .int(root.pass), .int(root.count), .optional(root.checkedAt.map { Int64($0) }), .int(id))
        }
        unsaved = []
    }
    func erase() throws { close(); heard = [:]; touched = []; try Schema.erase(in: folder) }
    /// 库坏了：挪到一边，下次打开就是空的。
    func setAside() throws { close(); heard = [:]; touched = []; try Schema.setAside(in: folder) }

    // MARK: 对账

    /// 照用户的目录清单把库理一遍：移除的删掉，新加的建起来，移动、换掉过的重看。
    /// - Parameter feeds: 要新开监听的根目录，连同各卷的事件位置。返回各自从哪个事件号之后听起，nil 是从现在。
    func sync(_ list: [RootPlan], excludes: [ExcludeRule], feeds: [UUID: FeedPosition]) throws -> (report: StoreReport, starts: [UUID: UInt64?]) {
        plans = Dictionary(list.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        filter = ExcludeFilter(excludes)
        lost = []
        return try write { database in
            let outerFirst = list.sorted { $0.relative.utf8.count < $1.relative.utf8.count }
            for plan in outerFirst where volumes[plan.volume] == nil {
                try database.run("insert into volume(key) values(?)", .text(plan.volume))
                volumes[plan.volume] = database.lastID
            }
            for root in roots.values { try respell(root, database) }
            for root in roots.values.sorted(by: { $0.relative.utf8.count < $1.relative.utf8.count }) {
                let plan = plans[root.key]
                if plan == nil || volumes[plan!.volume] != root.volume || plan!.relative != root.relative { try remove(root.id, database) }
            }
            for plan in outerFirst where root(plan.key) == nil {
                let volume = volumes[plan.volume]!
                try database.run("insert into root(key, volume, relative, entry, inode, mode, pass, count) values(?, ?, ?, 0, 0, 1, 0, 0)", .text(plan.key.uuidString), .int(volume), .text(plan.relative))
                roots[database.lastID] = Root(id: database.lastID, key: plan.key, volume: volume, relative: plan.relative)
                tops = nil
            }
            for plan in outerFirst where plan.reach == .ok { try place(plan, database) }
            // 规则可能是在组件关着时改的，所以记在库里比。
            let rules = String(decoding: (try? JSONEncoder().encode(excludes)) ?? Data(), as: UTF8.self)
            if try database.first("select value from meta where key = 'excludes'", read: { $0.text(0) }) != rules {
                for root in roots.values where root.entry != 0 { try put(root.entry, deep: true, database) }
                try database.run("insert into meta values('excludes', ?) on conflict(key) do update set value = excluded.value", .text(rules))
            }
            let starts = try start(feeds, database)
            return (try report(database, isFull: true), starts)
        }
    }
    /// 位置只差大小写：还是那个目录，行都留着，换个写法再核对一遍。
    private func respell(_ root: Root, _ database: Database) throws {
        guard let plan = plans[root.key], volumes[plan.volume] == root.volume, plan.relative != root.relative, Relative.isSameIgnoringCase(plan.relative, root.relative) else { return }
        // 这会儿看不到它，给的是用户添加时的写法，以库里的为准。
        guard let item = plan.item else { plans[root.key]!.relative = root.relative; return }
        // 认不得文件号、或换成了另一个目录的，当作搬了家。
        guard plan.hasStableIDs, root.entry == 0 || root.inode == item.inode else { return }
        try database.run("update root set relative = ? where id = ?", .text(plan.relative), .int(root.id))
        roots[root.id]!.relative = plan.relative
        tops = nil
        if root.entry == 0 { return }
        try rename(root.entry, item, kind: Schema.Kind.folder, pass: root.pass, database)
        // 改名前后的事件各按各的写法给，不一定都接得上。
        try put(root.entry, deep: true, database)
    }
    private func root(_ key: UUID) -> Root? { roots.values.first { $0.key == key } }

    /// 让一个进得去的根目录在库里有自己的位置。
    private func place(_ plan: RootPlan, _ database: Database) throws {
        guard var item = plan.item, let root = root(plan.key), let path = plan.path else { return }
        if root.entry == 0 {
            // 在另一个已添加的目录里，用那边的行。
            if try find(root, database) != nil { return }
            item.name = (path as NSString).lastPathComponent
            let entry = try adopt(item, kind: Schema.Kind.folder, isEntered: true, at: root.relative, parent: 0, tree: root.id, volume: root.volume, isStable: plan.hasStableIDs, pass: root.pass, ancestors: [], database)
            change(root.id) { $0.entry = entry; $0.inode = item.inode }
            tops = nil
        } else if plan.hasStableIDs, root.inode != item.inode {
            // 原处换成了另一个目录。
            change(root.id) { $0.inode = item.inode }
            try database.run("update entry set inode = ? where id = ?", .int(Int64(bitPattern: item.inode)), .int(root.entry))
            try put(root.entry, deep: true, database)
        }
    }
    /// 不再要的根目录。里面单独添加过的先分出去，自己那一棵进暂存，做空队列时删。
    private func remove(_ id: Int64, _ database: Database) throws {
        guard let root = roots[id] else { return }
        if root.entry != 0 {
            let inner = roots.values.filter { $0.id != id && $0.entry == 0 && $0.volume == root.volume && plans[$0.key]?.relative == $0.relative }
            for nested in inner.sorted(by: { $0.relative.utf8.count < $1.relative.utf8.count }) {
                guard let names = Relative.parts(nested.relative, below: root.relative), let entry = try database.walk(from: root.entry, names) else { continue }
                if entry == root.entry {
                    // 同一个目录添加过两次，整棵让给另一个。
                    change(id) { $0.entry = 0 }
                }
                let isWhole = entry == root.entry
                change(nested.id) {
                    $0.entry = entry; $0.count = 0; $0.pass = max($0.pass, root.pass); $0.lastEvent = $0.lastEvent ?? root.lastEvent
                    if root.mode == Schema.Mode.scanning { $0.mode = root.mode }
                }
                let inode = try database.first("select inode from entry where id = ?", .int(entry)) { UInt64(bitPattern: $0.int(0)) } ?? 0
                change(nested.id) { $0.inode = inode }
                try relocate(entry, tree: nested.id, parent: 0, kind: Schema.Kind.folder, keepsWork: true, database)
                if isWhole { break }
            }
            if let left = roots[id], left.entry != 0 { try discard(left.entry, volume: left.volume, database) }
        }
        try database.run("delete from root where id = ?", .int(id))
        roots[id] = nil; touched.remove(id); heard[root.key] = nil
        tops = nil
    }

    // MARK: 位置

    private func located(_ database: Database) throws -> (roots: [Int64: [Int64]], entry: [Int64: Int64], owner: [Int64: Int64]) {
        if let tops { return tops }
        var found: (roots: [Int64: [Int64]], entry: [Int64: Int64], owner: [Int64: Int64]) = ([:], [:], [:])
        for root in roots.values {
            if let place = root.entry != 0 ? (root.entry, root.id) : try find(root, database) {
                found.roots[place.0, default: []].append(root.id); found.entry[root.id] = place.0; found.owner[root.id] = place.1
            } else if plans[root.key]?.reach == .ok { lost.insert(root.key) }   // 所在的那一段被移走、排除了
        }
        tops = found
        return found
    }
    /// 没有自己一棵树的根目录，在别人的树里是哪一行。
    private func find(_ root: Root, _ database: Database) throws -> (entry: Int64, owner: Int64)? {
        for outer in roots.values.filter({ $0.entry != 0 && $0.volume == root.volume }).sorted(by: { $0.relative.utf8.count > $1.relative.utf8.count }) {
            guard let names = Relative.parts(root.relative, below: outer.relative), let entry = try database.walk(from: outer.entry, names) else { continue }
            return (entry, outer.id)
        }
        return nil
    }
    /// 一个目录在哪里：从它自己往上到树根，以及路过的根目录。
    private struct Spot { var path: String, relative: String, ancestors: Set<Int64>, plan: RootPlan, covers: Set<Int64> }
    /// 套着的几个根目录里，有一个能做就能做。都不能做返回 nil。
    private func spot(of entry: Int64, _ database: Database) throws -> Spot? {
        let tops = try located(database).roots
        var names: [String] = [], ancestors: Set<Int64> = [], covers: Set<Int64> = [], base: (plan: RootPlan, below: Int)?, current = entry
        while current > 0 {
            guard ancestors.insert(current).inserted, let (parent, name) = try database.first("select parent, name from entry where id = ?", .int(current), read: { ($0.int(0), $0.text(1)) }) else { return nil }
            for id in tops[current] ?? [] {
                covers.insert(id)
                if base == nil, let plan = plans[roots[id]!.key], plan.isWorkable { base = (plan, names.count) }
            }
            names.append(name)
            current = parent
        }
        guard current == 0, let base, let path = base.plan.path else { return nil }
        let below = names.prefix(base.below).reversed()
        func join(_ start: String) -> String { below.reduce(start) { $0.isEmpty ? $1 : $0 == "/" ? "/" + $1 : $0 + "/" + $1 } }
        return Spot(path: join(path), relative: join(base.plan.relative), ancestors: ancestors, plan: base.plan, covers: covers)
    }

    // MARK: 核对

    private struct Errand { var entry: Int64, isDeep: Bool, pass: Int64 }
    private func put(_ entry: Int64, deep: Bool, pass: Int64 = 0, _ database: Database) throws {
        try database.run("insert into pending select id, tree, ?, ? from entry where id = ? on conflict(entry) do update set deep = max(deep, excluded.deep), pass = max(pass, excluded.pass)", .flag(deep), .int(pass), .int(entry))
    }
    /// 新建的行编号大，倒着取就是先走到底再回头，队列不会越积越长。
    private func next(_ database: Database) throws -> (Errand, Spot)? {
        let tops = try located(database)
        let trees = Set(roots.values.compactMap { plans[$0.key]?.isWorkable == true ? tops.owner[$0.id] : nil })
        var found: (Errand, Spot)?
        for tree in trees.sorted() where found == nil {
            try database.each("select entry, deep, pass from pending where tree = ? order by entry desc", .int(tree)) { row in
                if let spot = try spot(of: row.int(0), database) { found = (Errand(entry: row.int(0), isDeep: row.int(1) != 0, pass: row.int(2)), spot) }
                return found == nil
            }
        }
        return found
    }

    /// 做一批：至多两千行或五十毫秒，一个事务。没有可核对的了就收拾。
    func step() throws -> StoreReport {
        let clock = ContinuousClock(), started = clock.now
        let report = try write { database in
            var rows = 0, isDry = false
            while rows < 2000, clock.now - started < .milliseconds(50), !Task.isCancelled {
                guard let (task, spot) = try next(database) else { isDry = true; break }
                rows += try reconcile(task, spot, database)
            }
            let isMore = try isDry && tidy(database)
            return try report(database, isFull: isDry && !isMore || reported.map { clock.now - $0 > .milliseconds(500) } ?? true)
        }
        if !report.hasWork { settle() }
        return report
    }

    private struct Kid { var id: Int64, kind: Int64, inode: UInt64, modified: Int64, size: Int64, pass: Int64 }
    /// 核对一个目录：列出现在的子项，与库里的比。返回看了几行。
    private func reconcile(_ task: Errand, _ spot: Spot, _ database: Database) throws -> Int {
        try database.run("delete from pending where entry = ?", .int(task.entry))
        guard let (tree, parent, kind, inode, own) = try database.first("select tree, parent, kind, inode, pass from entry where id = ?", .int(task.entry), read: { ($0.int(0), $0.int(1), $0.int(2), UInt64(bitPattern: $0.int(3)), $0.int(4)) }),
              kind == Schema.Kind.folder || kind == Schema.Kind.passage else { return 0 }
        touched.formUnion(spot.covers)
        let name = (spot.path as NSString).lastPathComponent, isTop = try located(database).roots[task.entry] != nil
        let volume = roots[tree]!.volume

        func gone() throws {
            if isTop { for id in try located(database).roots[task.entry] ?? [] { lost.insert(roots[id]!.key) } }
            if parent == 0 { return try put(task.entry, deep: task.isDeep, pass: task.pass, database) }   // 等重新看过这个根目录再说
            try discard(task.entry, volume: volume, database)
            // 原处可能换成了文件，也可能改了名：都要在上一级才看得出来。
            try put(parent, deep: false, database)
        }
        func unreadable() throws { try database.run("insert or ignore into unreadable values(?)", .int(task.entry)) }

        switch disk.look(spot.path) {
        case .missing: try gone(); return 1
        case .denied: try empty(task.entry, volume: volume, database); try unreadable(); return 1
        case .failed: try unreadable(); return 1
        case .found(let item):
            if item.kind != .folder { try gone(); return 1 }
            if !isTop {
                if spot.plan.hasStableIDs, item.inode != inode { try put(parent, deep: false, database); return 1 }
                if !isEntered(item, name, at: spot.path, spot.plan) { try empty(task.entry, volume: volume, database); return 1 }
            }
        }
        let items: [DiskItem]
        switch disk.list(spot.path) {
        case .missing: try gone(); return 1
        // 撤了权的，里面的名称当场不能再查到。
        case .denied:
            if parent == 0 { for id in try located(database).roots[task.entry] ?? [] { lost.insert(roots[id]!.key) } }
            try empty(task.entry, volume: volume, database); try unreadable(); return 1
        case .failed: try unreadable(); return 1
        case .items(let found): items = found
        }
        try database.run("delete from unreadable where entry = ?", .int(task.entry))
        let pass = max(task.pass, own)
        if own < pass { try database.run("update entry set pass = ? where id = ?", .int(pass), .int(task.entry)) }

        var kids: [String: Kid] = [:], fresh: [(DiskItem, Int64, Bool)] = []
        for (name, kid) in try database.all("select name, id, kind, inode, mtime, size, pass from entry where parent = ?", .int(task.entry), read: { row in
            (row.text(0), Kid(id: row.int(1), kind: row.int(2), inode: UInt64(bitPattern: row.int(3)), modified: row.int(4), size: row.int(5), pass: row.int(6)))
        }) { kids[name] = kid }
        let count = items.count + kids.count
        for item in items {
            let path = spot.path == "/" ? "/" + item.name : spot.path + "/" + item.name
            let verdict = filter.verdict(item.name, at: path, isFolder: item.kind == .folder, isHidden: item.isHidden)
            guard verdict.isListed || verdict.isEntered else { continue }
            let kind = item.kind == .folder ? (verdict.isListed ? Schema.Kind.folder : Schema.Kind.passage) : item.kind == .link ? Schema.Kind.link : Schema.Kind.file
            let isFolder = item.kind == .folder, enters = isFolder && isEntered(item, item.name, at: path, spot.plan)
            guard let kid = kids[item.name], (kid.kind == Schema.Kind.folder || kid.kind == Schema.Kind.passage) == isFolder, (kid.kind == Schema.Kind.link) == (item.kind == .link),
                  !isFolder || !spot.plan.hasStableIDs || kid.inode == item.inode else { fresh.append((item, kind, enters)); continue }
            kids[item.name] = nil
            let isChanged = kid.kind != kind || kid.modified != item.modified || kid.size != item.size && !isFolder || spot.plan.hasStableIDs && kid.inode != item.inode
            if kid.pass < pass {
                try rename(kid.id, item, kind: kind, pass: pass, database)
            } else if isChanged {
                try database.run("update entry set kind = ?, inode = ?, mtime = ?, size = ? where id = ?", .int(kind), .int(Int64(bitPattern: item.inode)), .int(item.modified), .int(item.size), .int(kid.id))
            }
            if kid.kind != kind, let owner = roots[tree]?.id { change(owner) { $0.count += (kind == Schema.Kind.passage ? 0 : 1) - (kid.kind == Schema.Kind.passage ? 0 : 1) } }
            if task.isDeep, isFolder { if enters { try put(kid.id, deep: true, pass: pass, database) } else { try empty(kid.id, volume: volume, database) } }
        }
        // 先暂存、后认领：同一个目录里改名，也不会变成删掉再整棵重扫。
        for kid in kids.values { try discard(kid.id, volume: volume, database) }
        for (item, kind, enters) in fresh {
            _ = try adopt(item, kind: kind, isEntered: enters, at: spot.relative.isEmpty ? item.name : spot.relative + "/" + item.name, parent: task.entry, tree: tree, volume: volume,
                          isStable: spot.plan.hasStableIDs, pass: pass, ancestors: spot.ancestors, database)
        }
        return count + 1
    }
    /// 规则不许进的、云端占位的、挂在里面的别的盘，都不往里走。
    private func isEntered(_ item: DiskItem, _ name: String, at path: String, _ plan: RootPlan) -> Bool {
        // 把整块启动盘加进来时，数据卷的内容在 `/Users` 这些地方已经有了，不从系统的挂载目录再走一遍。
        !item.isPlaceholder && (item.device == plan.device || item.device == plan.item?.device) && path != "/System/Volumes" && filter.verdict(name, at: path, isFolder: true, isHidden: item.isHidden).isEntered
    }

    // MARK: 行

    /// 收进新的一项。目录先看是不是已经认识的那一个：按位置（单独添加过的根目录）或文件号，认得就整棵领过来，不重扫。
    private func adopt(_ item: DiskItem, kind: Int64, isEntered: Bool, at relative: String, parent: Int64, tree: Int64, volume: Int64, isStable: Bool, pass: Int64,
                       ancestors: Set<Int64>, _ database: Database) throws -> Int64 {
        if isEntered {
            var known = roots.values.first { $0.volume == volume && $0.relative == relative && $0.entry != 0 && !ancestors.contains($0.entry) }?.entry
            if known == nil, isStable {
                known = try database.all("select id, tree from entry where inode = ? and kind in (1, 3)", .int(Int64(bitPattern: item.inode))) { ($0.int(0), $0.int(1)) }
                    .first { id, tree in !ancestors.contains(id) && (tree < 0 ? -tree : roots[tree]?.volume) == volume }?.0
            }
            if let known {
                for root in roots.values where root.entry == known { change(root.id) { $0.entry = 0 } }
                try relocate(known, tree: tree, parent: parent, kind: kind, keepsWork: true, database)
                try rename(known, item, kind: kind, pass: pass, database)
                try put(known, deep: true, pass: pass, database)
                return known
            }
        }
        let key = Names.key(item.name)
        try database.run("insert into entry(tree, parent, name, fold, py, ini, stem, kind, inode, mtime, size, pass) values(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                         .int(tree), .int(parent), .text(item.name), .text(key.fold), .text(key.py), .text(key.ini), .int(Int64(Names.stem(key.fold).unicodeScalars.count)), .int(kind),
                         .int(Int64(bitPattern: item.inode)), .int(item.modified), .int(item.size), .int(pass))
        let id = database.lastID
        if parent > 0, kind != Schema.Kind.passage { change(tree) { $0.count += 1 } }
        if isEntered { try put(id, deep: true, pass: pass, database) }
        return id
    }
    private func rename(_ id: Int64, _ item: DiskItem, kind: Int64, pass: Int64, _ database: Database) throws {
        let key = Names.key(item.name)
        try database.run("update entry set name = ?, fold = ?, py = ?, ini = ?, stem = ?, kind = ?, inode = ?, mtime = ?, size = ?, pass = max(pass, ?) where id = ?",
                         .text(item.name), .text(key.fold), .text(key.py), .text(key.ini), .int(Int64(Names.stem(key.fold).unicodeScalars.count)), .int(kind),
                         .int(Int64(bitPattern: item.inode)), .int(item.modified), .int(item.size), .int(pass), .int(id))
    }
    private func discard(_ id: Int64, volume: Int64, _ database: Database) throws { try relocate(id, tree: -volume, parent: -1, kind: nil, keepsWork: false, database) }
    /// 目录自己留着，里面的都不要了。
    private func empty(_ id: Int64, volume: Int64, _ database: Database) throws {
        for kid in try database.all("select id from entry where parent = ?", .int(id), read: { $0.int(0) }) { try discard(kid, volume: volume, database) }
        try database.run("delete from pending where entry = ?", .int(id))
    }
    /// 连同里面的一切换一棵树、换一个上级。`tree` 为负是暂存。
    private func relocate(_ id: Int64, tree: Int64, parent: Int64, kind: Int64?, keepsWork: Bool, _ database: Database) throws {
        guard let (oldTree, oldParent, oldKind) = try database.first("select tree, parent, kind from entry where id = ?", .int(id), read: { ($0.int(0), $0.int(1), $0.int(2)) }) else { return }
        let kind = kind ?? oldKind, isFolder = oldKind == Schema.Kind.folder || oldKind == Schema.Kind.passage
        func shows(_ kind: Int64, under parent: Int64) -> Int64 { parent > 0 && kind != Schema.Kind.passage ? 1 : 0 }
        var inside: Int64 = 0
        if isFolder { tops = nil }
        if isFolder, oldTree != tree {
            try database.run("delete from temp.moved")
            try database.run("insert into temp.moved with recursive sub(id) as (values(?) union select e.id from entry e join sub on e.parent = sub.id) select id from sub", .int(id))
            inside = try database.first("select count(*) from temp.moved m cross join entry e on e.id = m.id where e.kind <> 3 and e.id <> ?", .int(id)) { $0.int(0) } ?? 0
            try database.run("update entry set tree = ? where id in (select id from temp.moved)", .int(tree))
            if !keepsWork {
                try database.run("delete from pending where entry in (select id from temp.moved)")
                try database.run("delete from unreadable where entry in (select id from temp.moved)")
            } else {
                try database.run("update pending set tree = ? where entry in (select id from temp.moved)", .int(tree))
            }
        }
        try database.run("update entry set tree = ?, parent = ?, kind = ? where id = ?", .int(tree), .int(parent), .int(kind), .int(id))
        change(oldTree) { $0.count -= inside + shows(oldKind, under: oldParent) }
        change(tree) { $0.count += inside + shows(kind, under: parent) }
    }

    // MARK: 收尾与汇报

    /// 队列空了：分批清掉暂存的。返回还有没有。
    private func tidy(_ database: Database) throws -> Bool {
        try finish(busy: covers(of: "pending", database), database)
        return try database.run("delete from entry where id in (select id from entry where tree < 0 limit 2000)") == 2000
    }
    /// 队列里没有它的了，就算核对完一遍。
    private func finish(busy: Set<Int64>, _ database: Database) throws {
        for root in roots.values where !busy.contains(root.id) && (root.mode != Schema.Mode.normal || touched.contains(root.id)) && plans[root.key]?.isWorkable == true {
            // 重建时没核对到的，是断了线、走不到的旧行。
            if root.mode == Schema.Mode.rebuilding, root.entry != 0 {
                let stray = try database.run("update entry set tree = ?, parent = -1 where tree = ? and pass < ? and parent > 0", .int(-root.volume), .int(root.id), .int(root.pass))
                if stray > 0 { change(root.id) { $0.count = 0 }; try recount(root.id, database) }
            }
            if root.entry == 0 { try recount(root.id, database) }
            change(root.id) { $0.mode = Schema.Mode.normal; $0.total = nil; $0.checkedAt = now().timeIntervalSince1970 }
            touched.remove(root.id)
        }
    }
    private func recount(_ id: Int64, _ database: Database) throws {
        let count = try below(id, database)
        change(id) { $0.count = count }
    }
    /// 一个根目录下面有多少行，不含它自己。
    private func below(_ id: Int64, pass: Int64 = 0, _ database: Database) throws -> Int64 {
        guard let root = roots[id] else { return 0 }
        if root.entry != 0 { return try database.first("select count(*) from entry where tree = ? and pass >= ? and kind <> 3 and parent > 0", .int(id), .int(pass)) { $0.int(0) } ?? 0 }
        guard let top = try located(database).entry[id] else { return 0 }
        return try database.first("""
            with recursive sub(id) as (values(?1) union select e.id from entry e join sub on e.parent = sub.id)
            select count(*) from sub cross join entry e on e.id = sub.id where e.id <> ?1 and e.pass >= ?2 and e.kind <> 3
            """, .int(top), .int(pass)) { $0.int(0) } ?? 0
    }
    /// `table` 里记着的目录，落在哪些根目录里。
    private func covers(of table: String, _ database: Database) throws -> Set<Int64> {
        let tops = try located(database)
        var found = Set(try database.all("select distinct e.tree from \(table) p cross join entry e on e.id = p.entry") { $0.int(0) })
        let nested = tops.entry.filter { roots[$0.key]?.entry == 0 }
        if !nested.isEmpty, !found.isEmpty {
            // 往上爬时合并相同的上级，所以至多走一遍全部目录。
            let above = Set(try database.all("with recursive up(id) as (select entry from \(table) union select e.parent from entry e join up on e.id = up.id where e.parent > 0) select id from up") { $0.int(0) })
            for (id, entry) in nested where above.contains(entry) { found.insert(id) }
        }
        return found
    }

    private func report(_ database: Database, isFull: Bool) throws -> StoreReport {
        var facts: [UUID: RootFacts]?
        if isFull {
            let busy = try covers(of: "pending", database), unreadable = try covers(of: "unreadable", database)
            try finish(busy: busy, database)
            let size = Schema.bytes(in: folder), all = max(1, roots.values.reduce(0) { $0 + ($1.entry != 0 ? $1.count : 0) })
            facts = [:]
            for root in roots.values {
                let isRebuilding = root.mode == Schema.Mode.rebuilding
                facts![root.key] = RootFacts(mode: root.mode, count: Int(isRebuilding ? try below(root.id, pass: root.pass, database) : root.count), total: isRebuilding ? root.total.map(Int.init) : nil,
                                             bytes: Int64(Double(size) * Double(min(root.count, all)) / Double(all)), checkedAt: root.checkedAt.map(Date.init(timeIntervalSince1970:)),
                                             isBusy: busy.contains(root.id), hasUnreadable: unreadable.contains(root.id))
            }
            reported = ContinuousClock().now
        }
        let hasWork = try next(database) != nil || database.first("select 1 from entry where tree < 0 limit 1", read: { $0.int(0) }) != nil
            || roots.values.contains { root in (root.mode != Schema.Mode.normal || touched.contains(root.id)) && plans[root.key]?.isWorkable == true }
        stamp += 1
        defer { lost = [] }
        return StoreReport(stamp: stamp, hasWork: hasWork, roots: facts, lost: lost)
    }
    /// 做空之后把空出来的还给磁盘，不留连接。
    private func settle() {
        if let opened { try? opened.each("pragma incremental_vacuum") { _ in true } }
        close()
        try? FileManager.default.removeItem(at: Schema.files(in: folder)[3])
    }

    // MARK: 用户要的

    func refresh(_ key: UUID) throws -> StoreReport {
        try write { database in
            if let root = root(key), let entry = try located(database).entry[root.id] { try put(entry, deep: true, database) }
            return try report(database, isFull: true)
        }
    }
    /// 旧的留着照样能查，核对到的改成新的一轮。
    func rebuild(_ key: UUID) throws -> StoreReport {
        try write { database in
            guard let root = root(key), let entry = try located(database).entry[root.id] else { return try report(database, isFull: true) }
            let pass = (roots.values.map(\.pass).max() ?? 0) + 1
            change(root.id) {
                $0.pass = pass
                if $0.mode != Schema.Mode.scanning { $0.mode = Schema.Mode.rebuilding; $0.total = max(1, $0.count) }
            }
            try put(entry, deep: true, pass: pass, database)
            return try report(database, isFull: true)
        }
    }

    // MARK: 事件

    /// 决定每条新的监听从哪里听起；接不上的，里面的根目录整个重看。
    private func start(_ feeds: [UUID: FeedPosition], _ database: Database) throws -> [UUID: UInt64?] {
        for (key, position) in feeds {
            guard let root = root(key) else { continue }
            let stored = try database.first("select history from volume where id = ?", .int(root.volume)) { $0.text(0) }
            if stored == position.history ?? "" { continue }
            // 换了一份事件记录：暂停着的那些以后也接不上，一起作废。
            for other in roots.values where other.volume == root.volume { change(other.id) { $0.lastEvent = nil } }
            try database.run("update volume set history = ? where id = ?", .text(position.history ?? ""), .int(root.volume))
        }
        var starts: [UUID: UInt64?] = [:]
        for (key, position) in feeds {
            guard let root = root(key) else { continue }
            var first = position.current
            let inside = roots.values.filter { $0.volume == root.volume && Relative.parts($0.relative, below: root.relative) != nil }
            func canResume(_ root: Root) -> Bool { position.history != nil && root.lastEvent.map { $0 <= position.current } ?? false }
            for root in inside where canResume(root) { first = min(first, root.lastEvent!) }
            for root in inside where !canResume(root) {
                if root.entry != 0 { try put(root.entry, deep: true, database) }
                change(root.id) { $0.lastEvent = first }
            }
            starts[key] = .some(position.history == nil ? nil : first)
        }
        return starts
    }

    /// 一批事件：该重看的目录入队，事件号同时写下，崩溃也不会漏。
    /// - Parameter key: 哪个根目录的监听。返回 nil 是没有要管的，没碰库。
    func take(_ batch: FeedBatch, for key: UUID) throws -> StoreReport? {
        guard let feed = plans[key] else { return nil }
        let places = plans.values.filter { $0.volume == feed.volume && $0.reach == .ok && $0.path != nil }.sorted { $0.relative.utf8.count > $1.relative.utf8.count }
        struct Target: Hashable { var base: UUID, names: [String] }
        var targets: [Target: Bool] = [:], flags: [String: Bool] = [:]
        // 每一批现看，同一个目录只看一次；不留到下一批，就不会认错。
        func isHidden(_ path: String) -> Bool {
            if let flag = flags[path] { return flag }
            let flag = if case .found(let item) = disk.look(path) { item.isHidden } else { false }
            flags[path] = flag
            return flag
        }
        func add(_ path: String, deep: Bool) {
            guard let base = places.first(where: { Relative.parts(path, below: $0.relative) != nil }) else {
                // 丢了细节的那一段比监听的目录还大。
                if deep, Relative.parts(feed.relative, below: path) != nil { targets[Target(base: key, names: []), default: false] = true }
                return
            }
            let names = Relative.parts(path, below: base.relative)!
            var current = base.path!
            for name in names {
                current += current == "/" ? name : "/" + name
                // 索引自己写库也会有事件；不拦下，把个人目录整个加进来时会没完没了。
                // 带隐藏标志的（最常见的是「资源库」）也在这里拦：它里面一直在变，放过去就会不停地写库。
                if current == ownFolder || !filter.verdict(name, at: current, isFolder: true, isHidden: isHidden(current)).isEntered { return }
            }
            targets[Target(base: base.key, names: names), default: false] = targets[Target(base: base.key, names: names)] ?? false || deep
        }
        var isLost = false
        for event in batch.events {
            if event.isRootChange { isLost = true; continue }
            if event.isFolder || event.isDeep { add(event.path, deep: event.isDeep) }
            if let slash = event.path.lastIndex(of: "/") { add(String(event.path[..<slash]), deep: false) } else if !event.path.isEmpty { add("", deep: false) }
        }
        let last = max(heard[key] ?? 0, batch.last)
        if targets.isEmpty {
            heard[key] = last
            guard isLost else { return nil }
            stamp += 1
            return StoreReport(stamp: stamp, hasWork: false, roots: nil, lost: [key])
        }
        var report = try write { database in
            for (target, isDeep) in targets {
                guard let base = plans[target.base], let root = root(target.base), var current = try located(database).entry[root.id] else { continue }
                var path = base.path!, isDropped = false, isWhole = true
                for name in target.names {
                    path += path == "/" ? name : "/" + name
                    if let next = try database.child(name, of: current) { current = next; continue }
                    // 库里没有的：云端占位、不许进的不管；没见过的、已经不在的，都从认得的那一级找。
                    if case .found(let item) = disk.look(path), item.kind == .folder, !isEntered(item, name, at: path, base) { isDropped = true }
                    isWhole = false
                    break
                }
                if !isDropped { try put(current, deep: isDeep && isWhole, database) }
            }
            hear(last, for: key)
            return try self.report(database, isFull: true)
        }
        // 写成了才算听到。写不进去的那一批不能记，否则以后从它后面接着听，里面的改动就永远漏了。
        heard[key] = nil
        if isLost { report.lost.insert(key) }
        return report
    }
    private func hear(_ last: UInt64, for key: UUID) {
        guard last > 0, let feed = root(key) else { return }
        for root in roots.values where root.volume == feed.volume && Relative.parts(root.relative, below: feed.relative) != nil {
            // 有自己一棵树、又从没接上过的，不能算听到了这里。
            if root.id == feed.id || root.entry == 0 || root.lastEvent != nil { change(root.id) { $0.lastEvent = max($0.lastEvent ?? 0, last) } }
        }
    }
    /// 监听停了：把听到哪里存下来。
    func stopped(_ key: UUID) throws {
        if let last = heard.removeValue(forKey: key), last > 0 { try write { _ in hear(last, for: key) } }
    }
}
