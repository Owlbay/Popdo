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
    /// 做完了才有。
    var unreadable: RootStatus.Unreadable?
}
struct StoreReport: Sendable {
    /// 库里的先后。主线程收到的次序不一定一样，凭它丢掉旧的。
    var stamp: Int
    var hasWork: Bool
    /// 扫描中至多每半秒给一次。
    var roots: [UUID: RootFacts]?
    /// 每条内置规则略过了多少个文件夹。同上。
    var skipped: [CacheRule.ID: Int]?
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
    /// 自己正是缓存文件夹的根目录：里面不套内置规则，外层也不收它，所以它总有自己的一棵树。同步在 `meta` 里。
    private var caches: Set<UUID> = []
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
        caches = Set(try database.all("select key from meta where key like 'cache.%'") { $0.text(0) }.compactMap { UUID(uuidString: String($0.dropFirst(6))) })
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
    func sync(_ list: [RootPlan], excludes: [ExcludeRule], off: Set<CacheRule.Group>, feeds: [UUID: FeedPosition]) throws -> (report: StoreReport, starts: [UUID: UInt64?]) {
        plans = Dictionary(list.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        filter = ExcludeFilter(excludes, off: off)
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
            var added: Set<Int64> = []
            for plan in outerFirst where root(plan.key) == nil {
                let volume = volumes[plan.volume]!
                try database.run("insert into root(key, volume, relative, entry, inode, mode, pass, count) values(?, ?, ?, 0, 0, 1, 0, 0)", .text(plan.key.uuidString), .int(volume), .text(plan.relative))
                roots[database.lastID] = Root(id: database.lastID, key: plan.key, volume: volume, relative: plan.relative)
                added.insert(database.lastID)
                tops = nil
            }
            try classify(database)
            for plan in outerFirst where plan.reach == .ok { try place(plan, database) }
            // 原来照外层的不套内置规则，现在它自己说了算。
            for id in added { if let root = roots[id], isInCache(root), let entry = try find(root, database)?.entry { try put(entry, deep: true, database) } }
            // 规则可能是在组件关着时改的，所以记在库里比。
            let rules = String(decoding: (try? JSONEncoder().encode(excludes)) ?? Data(), as: UTF8.self)
            let previous = try database.first("select value from meta where key = 'excludes'") { $0.text(0) }
            if previous != rules {
                try reviewExcludes(previous, excludes, database)
                try database.run("insert into meta values('excludes', ?) on conflict(key) do update set value = excluded.value", .text(rules))
            }
            try reviewRules(off: off, database)
            try retryUnreadable(database)
            let starts = try start(feeds, database)
            return (try report(database, isFull: true), starts)
        }
    }
    /// 只增删绝对路径时，核对它的父目录即可。目录消失会连带移出整棵子树，恢复则照新目录扫描。
    /// 旧规则读不出、卷离线或上级拼写对不上时，仍对相应的树做完整核对。
    private func reviewExcludes(_ previous: String?, _ rules: [ExcludeRule], _ database: Database) throws {
        let old = previous.flatMap { try? JSONDecoder().decode([ExcludeRule].self, from: Data($0.utf8)) }
        let changes = Set(old ?? []).symmetricDifference(rules)
        let paths = changes.compactMap { if case .path(let path) = $0 { path } else { nil } }
        for root in roots.values where root.entry != 0 {
            guard old != nil, changes.count == paths.count, let path = plans[root.key]?.path else {
                try put(root.entry, deep: true, database)
                continue
            }
            let base = path == "/" ? "" : path
            for target in paths where target.lowercased().hasPrefix(base.lowercased() + "/") {
                guard let parts = Relative.parts(target, below: base),
                      let parent = try database.walk(from: root.entry, Array(parts.dropLast())) else {
                    try put(root.entry, deep: true, database)
                    break
                }
                try put(parent, deep: false, database)
            }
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
            // 在另一个已添加的目录里，用那边的行。那一行若是略过的，里面什么都没有，也不会再扫：分出来自己扫。
            if let (entry, owner) = try find(root, database) {
                if try rule(of: entry, database) != nil {
                    try separate(root.id, at: entry, from: roots[owner]!, database)
                    try put(entry, deep: true, database)
                }
                return
            }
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
    /// 已添加的目录自己是不是缓存文件夹，变了就整个重看：不然里面更深的会一直收不到，或一直收着。
    private func classify(_ database: Database) throws {
        for plan in plans.values where plan.reach == .ok {
            guard let root = root(plan.key), let path = plan.path else { continue }
            let isCache = filter.isCache(path, signs: signs(of: path, isPlaceholder: plan.item?.isPlaceholder == true))
            if isCache == caches.contains(root.key) { continue }
            if isCache {
                caches.insert(root.key)
                try database.run("insert into meta values(?, '') on conflict(key) do nothing", .text("cache.\(root.key)"))
                // 和外层共用一行的，分出来。同一个目录添加过两次时，有一个已经是自己的了。
                if let (entry, owner) = root.entry == 0 ? try find(root, database) : nil, roots[owner]!.entry != entry { try separate(root.id, at: entry, from: roots[owner]!, database) }
            } else {
                caches.remove(root.key)
                try database.run("delete from meta where key = ?", .text("cache.\(root.key)"))
                // 外层可以收它了。
                try review(above: root, database)
            }
            if let entry = roots[root.id]!.entry != 0 ? roots[root.id]!.entry : try find(root, database)?.entry { try put(entry, deep: true, database) }
        }
    }
    /// 套着它的、最近的那个已添加目录正是缓存文件夹。
    private func isInCache(_ root: Root) -> Bool {
        roots.values.filter { $0.id != root.id && $0.volume == root.volume && Relative.parts(root.relative, below: $0.relative)?.isEmpty == false }
            .max { $0.relative.utf8.count < $1.relative.utf8.count }.map { caches.contains($0.key) } ?? false
    }
    /// 在别的已添加目录里的，那边的上一级重看一遍。
    private func review(above root: Root, _ database: Database) throws {
        if let parent = Relative.split(root.relative)?.parent, let entry = try find(parent, on: root.volume, database)?.entry { try put(entry, deep: false, database) }
    }
    /// 内置规则变了：应用升级、用户开关了一组。只重看受影响的文件夹，不整库重扫。设置可能在组件关着时改，所以记在库里比。
    private func reviewRules(off: Set<CacheRule.Group>, _ database: Database) throws {
        let now = Dictionary(uniqueKeysWithValues: CacheRule.all.filter { !off.contains($0.group) }.map { ($0.id, $0.digest) })
        // 换回旧版用过一阵，它重用了编号却不认识这张表：留下的记号不能信，全部重判。
        let isStale = try database.run("delete from skipped where not exists(select 1 from entry e where e.id = skipped.entry and e.tree > 0 and e.kind = 3)") > 0
        let stored = isStale ? nil : try database.first("select value from meta where key = 'caches'") { $0.text(0) }
        let old = stored.flatMap { try? JSONDecoder().decode([CacheRule.ID: String].self, from: Data($0.utf8)) } ?? [:]
        let changed = Set(old.keys).union(now.keys).filter { old[$0] != now[$0] }
        if changed.isEmpty { return }
        for (entry, rule) in try database.all("select entry, rule from skipped", read: { ($0.int(0), $0.text(1)) }) where changed.contains(rule) { try put(entry, deep: true, database) }
        if changed.contains(where: { now[$0] != nil }) { try reviewFolders(of: changed, database) }
        let text = String(decoding: try JSONEncoder().encode(now), as: UTF8.self)
        try database.run("insert into meta values('caches', ?) on conflict(key) do update set value = excluded.value", .text(text))
    }
    /// 名称对得上这几条的文件夹，各自重判一次。什么名称都认的，看里面有没有标志。
    private func reviewFolders(of rules: Set<CacheRule.ID>, _ database: Database) throws {
        let signs = Set(filter.caches.candidates(at: "/一个普通名称").filter { rules.contains($0.rule.id) }.flatMap(\.cases).flatMap(\.signs).flatMap { $0.inside + ($0.tag.map { [$0.file] } ?? []) }   // 不译：内部
            .map { $0.split(separator: "/")[0].lowercased() })
        // 用户自己不收这样的名称时，库里看不出哪些有标志，只好都看一遍。
        let isBlind = signs.contains { name in [true, false].contains { !filter.verdict(name, at: "/" + name, isFolder: $0, isHidden: false).isListed } }
        let folders = Dictionary(uniqueKeysWithValues: try database.all("select id, parent, tree, name from entry where tree > 0 and kind in (1, 3)") { ($0.int(0), (parent: $0.int(1), tree: $0.int(2), name: $0.text(3))) })
        // 所在的盘不在线时给不出完整路径；认固定位置的只在个人目录里，用不着它。
        var paths = roots.compactMapValues { plans[$0.key]?.path ?? "/" + $0.relative }
        paths = Dictionary(folders.compactMap { id, folder in folder.parent == 0 ? paths[folder.tree].map { (id, $0) } : nil }, uniquingKeysWith: { first, _ in first })
        for id in folders.keys {
            // 往上走到算过的那一级，再一路算下来。
            var chain: [Int64] = [], current = id
            while paths[current] == nil, let folder = folders[current], chain.count <= folders.count { chain.append(current); current = folder.parent }
            for id in chain.reversed() { paths[id] = (paths[folders[id]!.parent] ?? "").joined(folders[id]!.name) }
            guard folders[id]!.parent != 0, let path = paths[id] else { continue }
            if isBlind || filter.caches.candidates(at: path).contains(where: { rules.contains($0.rule.id) && $0.cases.contains { !$0.matches.contains(.any) } }) { try put(id, deep: false, database) }
        }
        if isBlind { return }
        // 标志自己正是单独添加的缓存文件夹时，外层没有它的行。
        for root in roots.values where caches.contains(root.key) { if let (_, name) = Relative.split(root.relative), signs.contains(name.lowercased()) { try review(above: root, database) } }
        for name in signs {
            for id in try database.all("select distinct parent from entry where tree > 0 and parent > 0 and lower(name) = ?", .text(name), read: { $0.int(0) }) { try put(id, deep: false, database) }
        }
    }
    /// 不再要的根目录。里面单独添加过的先分出去，自己那一棵进暂存，做空队列时删。
    private func remove(_ id: Int64, _ database: Database) throws {
        guard let root = roots[id] else { return }
        let shared = root.entry == 0 ? try find(root, database)?.entry : nil
        if root.entry != 0 {
            try detach(from: root.entry, at: root.relative, tree: id, database)
            if let left = roots[id], left.entry != 0 { try discard(left.entry, volume: left.volume, database) }
        }
        try database.run("delete from root where id = ?", .int(id))
        try database.run("delete from meta where key = ?", .text("cache.\(root.key)"))
        roots[id] = nil; touched.remove(id); heard[root.key] = nil; caches.remove(root.key)
        tops = nil
        // 它不再是「自己添加的」：它自己和上一级都照规则重判。
        if let shared { try put(shared, deep: isInCache(root), database) }
        try review(above: root, database)
    }
    /// 把这一处里面单独添加过、和它共用行的目录分出去，各成一棵树，再清空它就碰不到它们。
    /// - Parameter owed: 正在做的这一次要连同里面一起重看时的轮次：它已经不在队列里，分出去的得自己接着看。
    private func detach(from entry: Int64, at relative: String, tree: Int64, owed: Int64? = nil, _ database: Database) throws {
        guard let owner = roots[tree] else { return }
        let inner = roots.values.filter { $0.id != tree && $0.entry == 0 && $0.volume == owner.volume && plans[$0.key]?.relative == $0.relative }
        for nested in inner.sorted(by: { $0.relative.utf8.count < $1.relative.utf8.count }) {
            guard let names = Relative.parts(nested.relative, below: relative), let found = try database.walk(from: entry, names) else { continue }
            // 同一个目录添加过两次，整棵让给另一个，里面的跟着它。
            if found == owner.entry { change(tree) { $0.entry = 0 } }
            try separate(nested.id, at: found, from: owner, database)
            if let owed { try put(found, deep: true, pass: owed, database) }
            if found == entry { break }
        }
    }
    private func separate(_ id: Int64, at entry: Int64, from owner: Root, _ database: Database) throws {
        let inode = try database.first("select inode from entry where id = ?", .int(entry)) { UInt64(bitPattern: $0.int(0)) } ?? 0
        change(id) {
            $0.entry = entry; $0.inode = inode; $0.count = 0; $0.pass = max($0.pass, owner.pass); $0.lastEvent = $0.lastEvent ?? owner.lastEvent
            if owner.mode == Schema.Mode.scanning { $0.mode = owner.mode }
        }
        // 上面某一级还等着连同里面一起重看：分出去以后就轮不到它了，自己接着排。
        let owed = try database.first("""
            with recursive up(id) as (select parent from entry where id = ?1 union select e.parent from entry e join up on e.id = up.id where e.parent > 0)
            select max(p.pass) from pending p join up on p.entry = up.id where p.deep = 1
            """, .int(entry)) { $0.optional(0) } ?? nil
        if let owed { try put(entry, deep: true, pass: owed, database) }
        try set(nil, for: entry, database)
        try relocate(entry, tree: id, parent: 0, kind: Schema.Kind.folder, keepsWork: true, database)
    }

    // MARK: 内置规则

    /// 一个文件夹里有哪些名称。只用来少看几次盘：名称不在里面就一定没有。
    private final class Listing {
        let names: [String]
        private lazy var folded = Set(names.map { $0.lowercased() })
        init(_ items: [DiskItem]) { names = items.map(\.name) }
        func mayHave(_ path: String) -> Bool { folded.contains(path.prefix { $0 != "/" }.lowercased()) }
    }
    /// 一个文件夹旁边与里面的情况。以盘上的回答为准，分不分大小写因此与系统搜索那一路一样。
    private func signs(of path: String, isPlaceholder: Bool, beside: Listing? = nil, inside: Listing? = nil) -> CacheSigns {
        let disk = disk, parent = (path as NSString).deletingLastPathComponent
        func has(_ name: String, in folder: String, _ listing: Listing?) -> Bool? {
            if listing?.mayHave(name) == false { return false }
            return switch disk.look(folder.joined(name)) { case .found: true; case .missing: false; case .denied, .failed: nil }
        }
        // 云端占位的，看里面一眼就会触发下载。
        return CacheSigns(beside: { has($0, in: parent, beside) }, inside: { isPlaceholder ? nil : has($0, in: path, inside) }, names: {
            if let inside { return inside.names }
            return if !isPlaceholder, case .items(let items) = disk.list(path) { items.map(\.name) } else { nil }
        }, head: { isPlaceholder ? nil : disk.head(path.joined($0), $1) })
    }
    /// 记着的是哪一条；没有略过是 nil。
    private func rule(of entry: Int64, _ database: Database) throws -> CacheRule.ID? { try database.first("select rule from skipped where entry = ?", .int(entry)) { $0.text(0) } }
    private func set(_ rule: CacheRule.ID?, for entry: Int64, _ database: Database) throws {
        guard let (tree, parent, kind) = try database.first("select tree, parent, kind from entry where id = ?", .int(entry), read: { ($0.int(0), $0.int(1), $0.int(2)) }) else { return }
        if let rule {
            try database.run("insert into skipped values(?, ?) on conflict(entry) do update set rule = excluded.rule", .int(entry), .text(rule))
        } else if try database.run("delete from skipped where entry = ?", .int(entry)) == 0 { return }
        let new = rule == nil ? Schema.Kind.folder : Schema.Kind.passage
        if new == kind { return }
        try database.run("update entry set kind = ? where id = ?", .int(new), .int(entry))
        if parent > 0 { change(tree) { $0.count += rule == nil ? 1 : -1 } }
    }
    /// 核对上一级时看里面的一个文件夹。没记过的只问名称与旁边；记过的只重问记着的那条：别的多半要看里面，这里答不了，改回普通就会来回重扫。
    /// - Returns: 命中哪条；要不要让它自己再判一次。
    private func judge(_ item: DiskItem, at path: String, known: CacheRule.ID?, beside: Listing) -> (rule: CacheRule.ID?, isDoubtful: Bool) {
        let signs = signs(of: path, isPlaceholder: item.isPlaceholder, beside: beside), above = filter.caches.rule(at: path, moment: .fromAbove, signs: signs)
        guard let known else { return (above?.id, false) }
        // 从整个略过变成「第一层照收」，记着的那条可能还成立，也得改。
        let isSameSort = above.map { $0.keepsTopFiles == CacheRule.named(known)?.keepsTopFiles } ?? true
        return (known, !isSameSort || !filter.caches.holds(known, at: path, signs: signs))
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
    private func find(_ root: Root, _ database: Database) throws -> (entry: Int64, owner: Int64)? { try find(root.relative, on: root.volume, database) }
    private func find(_ relative: String, on volume: Int64, _ database: Database) throws -> (entry: Int64, owner: Int64)? {
        for outer in roots.values.filter({ $0.entry != 0 && $0.volume == volume }).sorted(by: { $0.relative.utf8.count > $1.relative.utf8.count }) {
            guard let names = Relative.parts(relative, below: outer.relative), let entry = try database.walk(from: outer.entry, names) else { continue }
            return (entry, outer.id)
        }
        return nil
    }
    /// 一个目录在哪里：从它自己往上到树根，以及路过的根目录。
    private struct Spot { var path: String, relative: String, ancestors: Set<Int64>, plan: RootPlan, covers: Set<Int64>
        /// 最里层的那个根目录自己正是缓存文件夹。
        var isCache: Bool
    }
    /// 套着的几个根目录里，有一个能做就能做。都不能做返回 nil。
    private func spot(of entry: Int64, _ database: Database) throws -> Spot? {
        let tops = try located(database).roots
        var names: [String] = [], ancestors: Set<Int64> = [], covers: Set<Int64> = [], base: (plan: RootPlan, below: Int)?, innermost: UUID?, current = entry
        while current > 0 {
            guard ancestors.insert(current).inserted, let (parent, name) = try database.first("select parent, name from entry where id = ?", .int(current), read: { ($0.int(0), $0.text(1)) }) else { return nil }
            for id in tops[current] ?? [] {
                covers.insert(id)
                innermost = innermost ?? roots[id]!.key
                if base == nil, let plan = plans[roots[id]!.key], plan.isWorkable { base = (plan, names.count) }
            }
            names.append(name)
            current = parent
        }
        guard current == 0, let base, let path = base.plan.path else { return nil }
        let below = names.prefix(base.below).reversed()
        func join(_ start: String) -> String { below.reduce(start) { $0.joined($1) } }
        return Spot(path: join(path), relative: join(base.plan.relative), ancestors: ancestors, plan: base.plan, covers: covers, isCache: innermost.map(caches.contains) ?? false)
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
            var isMore = try isDry && tidy(database)
            if isDry, !isMore, plans.values.contains(where: \.isWorkable) {
                isMore = try NameIndex.backfill(database)
            }
            return try report(database, isFull: isDry && !isMore || reported.map { clock.now - $0 > .milliseconds(500) } ?? true)
        }
        if !report.hasWork { settle() }
        return report
    }

    private struct Kid { var id: Int64, kind: Int64, inode: UInt64, modified: Int64, size: Int64, pass: Int64, rule: CacheRule.ID? }
    /// 核对一个目录：列出现在的子项，与库里的比。返回看了几行。
    private func reconcile(_ task: Errand, _ spot: Spot, _ database: Database) throws -> Int {
        try database.run("delete from pending where entry = ?", .int(task.entry))
        guard let (tree, parent, kind, inode, own) = try database.first("select tree, parent, kind, inode, pass from entry where id = ?", .int(task.entry), read: { ($0.int(0), $0.int(1), $0.int(2), UInt64(bitPattern: $0.int(3)), $0.int(4)) }),
              kind == Schema.Kind.folder || kind == Schema.Kind.passage else { return 0 }
        touched.formUnion(spot.covers)
        let name = (spot.path as NSString).lastPathComponent, isTop = try located(database).roots[task.entry] != nil
        let volume = roots[tree]!.volume, known = try rule(of: task.entry, database)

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
        case .denied: try set(nil, for: task.entry, database); try empty(task.entry, volume: volume, database); try unreadable(); return 1
        case .failed: try unreadable(); return 1
        case .found(let item):
            if item.kind != .folder { try gone(); return 1 }
            if !isTop {
                if spot.plan.hasStableIDs, item.inode != inode { try put(parent, deep: false, database); return 1 }
                // 看不到里面的一律不当缓存，记过的也不算。
                if !isEntered(item, name, at: spot.path, spot.plan) { try set(nil, for: task.entry, database); try empty(task.entry, volume: volume, database); return 1 }
            }
        }
        let items: [DiskItem]
        switch disk.list(spot.path) {
        case .missing: try gone(); return 1
        // 撤了权的，里面的名称当场不能再查到。
        case .denied:
            if parent == 0 { for id in try located(database).roots[task.entry] ?? [] { lost.insert(roots[id]!.key) } }
            try set(nil, for: task.entry, database); try empty(task.entry, volume: volume, database); try unreadable(); return 1
        case .failed: try unreadable(); return 1
        case .items(let found): items = found
        }
        try database.run("delete from unreadable where entry = ?", .int(task.entry))
        let pass = max(task.pass, own)
        if own < pass { try database.run("update entry set pass = ? where id = ?", .int(pass), .int(task.entry)) }

        // 标志在里面的，只有列完自己才看得见，所以每个文件夹都自己判一次。用户自己添加的那一层从不略过。
        let listing = Listing(items), rule = isTop || spot.isCache ? nil : filter.caches.rule(at: spot.path, signs: signs(of: spot.path, isPlaceholder: false, inside: listing))
        if rule?.id != known {
            if rule != nil, known == nil { try detach(from: task.entry, at: spot.relative, tree: tree, owed: task.isDeep ? pass : nil, database) }
            try set(rule?.id, for: task.entry, database)
        }
        if let rule, !rule.keepsTopFiles { try empty(task.entry, volume: volume, database); return items.count + 1 }
        let isDeep = task.isDeep || rule?.id != known, scope = CacheScope(isCache: spot.isCache, parent: rule?.id)
        // 单独添加过的，不论规则怎么说都不略过；自己正是缓存的有它自己的一棵树，这里不收。
        let added = Dictionary(roots.values.compactMap { root in root.volume == volume ? Relative.split(root.relative).flatMap { $0.parent == spot.relative ? ($0.name, root.key) : nil } : nil }, uniquingKeysWith: { first, _ in first })

        var kids: [String: Kid] = [:], fresh: [(DiskItem, Int64, Bool, CacheRule.ID?)] = []
        for (name, kid) in try database.all("select name, id, kind, inode, mtime, size, pass, (select rule from skipped where entry = id) from entry where parent = ?", .int(task.entry), read: { row in
            (row.text(0), Kid(id: row.int(1), kind: row.int(2), inode: UInt64(bitPattern: row.int(3)), modified: row.int(4), size: row.int(5), pass: row.int(6), rule: row.text(7).isEmpty ? nil : row.text(7)))
        }) { kids[name] = kid }
        let count = items.count + kids.count
        for item in items {
            let path = spot.path.joined(item.name), isFolder = item.kind == .folder, own = isFolder ? added[item.name] : nil
            let verdict = filter.verdict(item.name, at: path, isFolder: isFolder, isHidden: item.isHidden, in: scope)
            guard verdict.isListed || verdict.isEntered, own.map({ !caches.contains($0) }) ?? true else { continue }
            let kid = kids[item.name].flatMap { kid in
                (kid.kind == Schema.Kind.folder || kid.kind == Schema.Kind.passage) == isFolder && (kid.kind == Schema.Kind.link) == (item.kind == .link)
                    && (!isFolder || !spot.plan.hasStableIDs || kid.inode == item.inode) ? kid : nil
            }
            let (rule, isDoubtful) = verdict.isEntered && !spot.isCache && own == nil ? judge(item, at: path, known: kid?.rule, beside: listing) : (nil, false)
            let kind = isFolder ? (verdict.isListed && rule == nil ? Schema.Kind.folder : Schema.Kind.passage) : item.kind == .link ? Schema.Kind.link : Schema.Kind.file
            let enters = verdict.isEntered && isReachable(item, at: path, spot.plan) && rule.map { CacheRule.named($0)?.keepsTopFiles == true } ?? true
            guard let kid else { fresh.append((item, kind, enters, rule)); continue }
            kids[item.name] = nil
            let isChanged = kid.kind != kind || kid.modified != item.modified || kid.size != item.size && !isFolder || spot.plan.hasStableIDs && kid.inode != item.inode
            if kid.pass < pass {
                try rename(kid.id, item, kind: kind, pass: pass, database)
            } else if isChanged {
                try database.run("update entry set kind = ?, inode = ?, mtime = ?, size = ? where id = ?", .int(kind), .int(Int64(bitPattern: item.inode)), .int(item.modified), .int(item.size), .int(kid.id))
            }
            if kid.kind != kind, let owner = roots[tree]?.id { change(owner) { $0.count += (kind == Schema.Kind.passage ? 0 : 1) - (kid.kind == Schema.Kind.passage ? 0 : 1) } }
            let isChangedRule = rule != kid.rule
            if isChangedRule {
                if rule != nil { try detach(from: kid.id, at: spot.relative.joined(item.name), tree: tree, owed: isDeep ? pass : nil, database) }
                try set(rule, for: kid.id, database)
            }
            if isDoubtful { try put(kid.id, deep: true, pass: pass, database) }
            else if isDeep || isChangedRule, isFolder { if enters { try put(kid.id, deep: true, pass: pass, database) } else { try empty(kid.id, volume: volume, database) } }
        }
        // 先暂存、后认领：同一个目录里改名，也不会变成删掉再整棵重扫。
        for kid in kids.values { try discard(kid.id, volume: volume, database) }
        for (item, kind, enters, rule) in fresh {
            let id = try adopt(item, kind: kind, isEntered: enters, at: spot.relative.joined(item.name), parent: task.entry, tree: tree, volume: volume,
                          isStable: spot.plan.hasStableIDs, pass: pass, ancestors: spot.ancestors, database)
            if let rule { try set(rule, for: id, database) }
        }
        return count + 1
    }
    /// 规则不许进的、云端占位的、挂在里面的别的盘，都不往里走。
    private func isEntered(_ item: DiskItem, _ name: String, at path: String, _ plan: RootPlan) -> Bool {
        isReachable(item, at: path, plan) && filter.verdict(name, at: path, isFolder: true, isHidden: item.isHidden).isEntered
    }
    private func isReachable(_ item: DiskItem, at path: String, _ plan: RootPlan) -> Bool {
        // 把整块启动盘加进来时，数据卷的内容在 `/Users` 这些地方已经有了，不从系统的挂载目录再走一遍。
        !item.isPlaceholder && (item.device == plan.device || item.device == plan.item?.device) && path != "/System/Volumes"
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
        // 不往里走的，读不读得了都不必说；真读不了的随后再记。
        try database.run("delete from unreadable where entry = ?", .int(id))
    }
    /// 连同里面的一切换一棵树、换一个上级。`tree` 为负是暂存。
    private func relocate(_ id: Int64, tree: Int64, parent: Int64, kind: Int64?, keepsWork: Bool, _ database: Database) throws {
        guard let (oldTree, oldParent, oldKind) = try database.first("select tree, parent, kind from entry where id = ?", .int(id), read: { ($0.int(0), $0.int(1), $0.int(2)) }) else { return }
        let kind = kind ?? oldKind, isFolder = oldKind == Schema.Kind.folder || oldKind == Schema.Kind.passage
        func shows(_ kind: Int64, under parent: Int64) -> Int64 { parent > 0 && kind != Schema.Kind.passage ? 1 : 0 }
        var inside: Int64 = 0
        if isFolder {
            tops = nil
            // 换了地方，照原处判的不算数。
            try database.run("delete from skipped where entry = ?", .int(id))
        }
        if isFolder, oldTree != tree {
            try database.run("delete from temp.moved")
            try database.run("insert into temp.moved with recursive sub(id) as (values(?) union select e.id from entry e join sub on e.parent = sub.id) select id from sub", .int(id))
            inside = try database.first("select count(*) from temp.moved m cross join entry e on e.id = m.id where e.kind <> 3 and e.id <> ?", .int(id)) { $0.int(0) } ?? 0
            try database.run("update entry set tree = ? where id in (select id from temp.moved)", .int(tree))
            if !keepsWork {
                try database.run("delete from pending where entry in (select id from temp.moved)")
                try database.run("delete from unreadable where entry in (select id from temp.moved)")
                try database.run("delete from skipped where entry in (select id from temp.moved)")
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
        // 行编号会重用，删行之前记号要先清。
        try forgetLimbo(database)
        return try database.run("delete from entry where id in (select id from entry where tree < 0 limit 2000)") == 2000
    }
    /// 进了暂存的不再带着略过的记号。
    private func forgetLimbo(_ database: Database) throws { try database.run("delete from skipped where (select tree from entry where id = skipped.entry) < 0") }
    /// 队列里没有它的了，就算核对完一遍。
    private func finish(busy: Set<Int64>, _ database: Database) throws {
        for root in roots.values where !busy.contains(root.id) && (root.mode != Schema.Mode.normal || touched.contains(root.id)) && plans[root.key]?.isWorkable == true {
            // 重建时没核对到的，是断了线、走不到的旧行。
            if root.mode == Schema.Mode.rebuilding, root.entry != 0 {
                let stray = try database.run("update entry set tree = ?, parent = -1 where tree = ? and pass < ? and parent > 0", .int(-root.volume), .int(root.id), .int(root.pass))
                if stray > 0 { try forgetLimbo(database); change(root.id) { $0.count = 0 }; try recount(root.id, database) }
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

    /// 每个根目录里读不了的都有哪些行。套着的两边都算。
    private func unreadableEntries(_ database: Database) throws -> [Int64: [Int64]] {
        let tops = try located(database).roots, list = tops.keys.map(String.init).joined(separator: ",")
        var found: [Int64: [Int64]] = [:]
        for (top, entry) in try database.all("""
            with recursive up(id, entry) as (select entry, entry from unreadable union select e.parent, up.entry from entry e join up on e.id = up.id where e.parent > 0)
            select id, entry from up where id in (\(list)) order by entry
            """, read: { ($0.int(0), $0.int(1)) }) { for root in tops[top] ?? [] { found[root, default: []].append(entry) } }
        return found
    }
    /// 库里只记了读不了，原因现看；只看前 5 个。
    private func unreadable(except busy: Set<Int64>, _ database: Database) throws -> [Int64: RootStatus.Unreadable] {
        var seen: [Int64: RootStatus.Unreadable.Folder] = [:], found: [Int64: RootStatus.Unreadable] = [:]
        for (root, entries) in try unreadableEntries(database) where !busy.contains(root) {
            let folders = try entries.prefix(5).compactMap { entry in
                if let folder = seen[entry] { return folder }
                guard let path = try spot(of: entry, database)?.path else { return RootStatus.Unreadable.Folder?.none }
                // 现在又进得去的，是当时没列完，或刚放开还没重扫：都是再试一次就好。
                let folder = RootStatus.Unreadable.Folder(path: path, reason: disk.obstacle(path) ?? .failed)
                seen[entry] = folder
                return folder
            }
            found[root] = RootStatus.Unreadable(count: entries.count, folders: folders)
        }
        return found
    }
    /// 权限给回来没有通知。写着的那几个里有一个进得去了，这个根目录里读不了的就都重看：一次授权往往放开好几个。
    /// 只在对账时做：打得开、却总是列不完的，每次汇报都重看就停不下来。
    private func retryUnreadable(_ database: Database) throws {
        for entries in try unreadableEntries(database).values {
            guard try entries.prefix(5).contains(where: { entry in try spot(of: entry, database).map { disk.canEnter($0.path) } ?? false }) else { continue }
            for entry in entries { try put(entry, deep: true, database) }
        }
    }

    private func report(_ database: Database, isFull: Bool) throws -> StoreReport {
        var facts: [UUID: RootFacts]?, skipped: [CacheRule.ID: Int]?
        if isFull {
            let busy = try covers(of: "pending", database)
            try finish(busy: busy, database)
            let unreadable = try unreadable(except: busy, database)
            let size = Schema.bytes(in: folder), all = max(1, roots.values.reduce(0) { $0 + ($1.entry != 0 ? $1.count : 0) })
            facts = [:]
            for root in roots.values {
                let isRebuilding = root.mode == Schema.Mode.rebuilding
                facts![root.key] = RootFacts(mode: root.mode, count: Int(isRebuilding ? try below(root.id, pass: root.pass, database) : root.count), total: isRebuilding ? root.total.map(Int.init) : nil,
                                             bytes: Int64(Double(size) * Double(min(root.count, all)) / Double(all)), checkedAt: root.checkedAt.map(Date.init(timeIntervalSince1970:)),
                                             isBusy: busy.contains(root.id), unreadable: unreadable[root.id])
            }
            skipped = Dictionary(uniqueKeysWithValues: try database.all("select rule, count(*) from skipped group by rule") { ($0.text(0), Int($0.int(1))) })
            reported = ContinuousClock().now
        }
        let hasWork = try next(database) != nil || database.first("select 1 from entry where tree < 0 limit 1", read: { $0.int(0) }) != nil
            || roots.values.contains { root in (root.mode != Schema.Mode.normal || touched.contains(root.id)) && plans[root.key]?.isWorkable == true }
            || (plans.values.contains(where: \.isWorkable) && NameIndex.needsBackfill(database))
        stamp += 1
        defer { lost = [] }
        return StoreReport(stamp: stamp, hasWork: hasWork, roots: facts, skipped: skipped, lost: lost)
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
    /// - Parameter key: 哪个根目录的监听。返回 nil 是没有要管的，没写库。
    func take(_ batch: FeedBatch, for key: UUID) throws -> StoreReport? {
        guard let feed = plans[key] else { return nil }
        let wasOpen = opened != nil, isLost = batch.events.contains(where: \.isRootChange), last = max(heard[key] ?? 0, batch.last)
        let found: (entries: [Int64: Bool], checksRoots: Bool)
        do { found = try affected(by: batch, in: feed) } catch { close(); throw error }
        if found.entries.isEmpty, !found.checksRoots {
            if !wasOpen { close() }
            heard[key] = last
            guard isLost else { return nil }
            stamp += 1
            return StoreReport(stamp: stamp, hasWork: false, roots: nil, lost: [key])
        }
        var report = try write { database in
            if found.checksRoots { try classify(database) }
            for (entry, isDeep) in found.entries { try put(entry, deep: isDeep, database) }
            hear(last, for: key)
            return try self.report(database, isFull: true)
        }
        // 写成了才算听到。写不进去的那一批不能记，否则以后从它后面接着听，里面的改动就永远漏了。
        heard[key] = nil
        if isLost { report.lost.insert(key) }
        if !report.hasWork, !wasOpen { close() }
        return report
    }
    /// 一条路径在库里走到哪里。
    private enum Way {
        case known(Int64)
        /// 略过的；第一层照收的那种另说。
        case skipped(Int64, keepsTop: Bool)
        /// 照规则该略过，库里还没记。
        case stray(Int64)
        /// 库里没有，这是认得的最近一级。
        case unknown(Int64)
        /// 不许进，或在略过的里面。
        case closed
    }
    /// 这一批事件牵连到哪些行（值：要不要连同里面），以及要不要重看已添加的目录自己是不是缓存。只读库。
    private func affected(by batch: FeedBatch, in feed: RootPlan) throws -> (entries: [Int64: Bool], checksRoots: Bool) {
        let places = plans.values.filter { $0.volume == feed.volume && $0.reach == .ok && $0.path != nil }.sorted { $0.relative.utf8.count > $1.relative.utf8.count }
        var found: [Int64: Bool] = [:], checksRoots = false, asked: Set<String> = []
        // 每一批现看，同一个目录只看一次、只判一次；不留到下一批，就不会认错。
        var looks: [String: DiskLook] = [:], ways: [String: Way] = [:]
        func look(_ path: String) -> DiskLook {
            if let known = looks[path] { return known }
            let look = disk.look(path)
            looks[path] = look
            return look
        }
        func put(_ entry: Int64, _ isDeep: Bool) { found[entry] = found[entry] ?? false || isDeep }
        /// 不在任何已添加目录里的是 nil。
        func way(_ relative: String) throws -> Way? {
            guard let base = places.first(where: { Relative.parts(relative, below: $0.relative) != nil }) else { return nil }
            let names = Relative.parts(relative, below: base.relative)!
            var path = base.path!
            for (index, name) in names.enumerated() {
                path = path.joined(name)
                switch ways[path] {
                case .closed: return .closed
                case .skipped where index < names.count - 1: return .closed
                case .some: continue
                case nil: break
                }
                // 索引自己写库也会有事件；不拦下，把个人目录整个加进来时会没完没了。
                // 带隐藏标志的（最常见的是「资源库」）也在这里拦：它里面一直在变，放过去就会不停地写库。
                if path == ownFolder || !filter.verdict(name, at: path, isFolder: true, isHidden: { if case .found(let item) = look(path) { item.isHidden } else { false } }()).isEntered { ways[path] = .closed; return .closed }
            }
            let database = try database()
            guard let root = root(base.key), var current = try located(database).entry[root.id] else { return .closed }
            path = base.path!
            for (index, name) in names.enumerated() {
                path = path.joined(name)
                let way: Way
                if let known = ways[path] { way = known } else {
                    if let entry = try database.child(name, of: current) {
                        if let rule = try rule(of: entry, database) { way = .skipped(entry, keepsTop: CacheRule.named(rule)?.keepsTopFiles == true) } else {
                            let isPlaceholder = if case .found(let item) = look(path) { item.isPlaceholder } else { false }
                            way = !caches.contains(base.key) && filter.caches.rule(at: path, signs: signs(of: path, isPlaceholder: isPlaceholder)) != nil ? .stray(entry) : .known(entry)
                        }
                    // 库里没有的：云端占位、不许进的不管；没见过的、已经不在的，都从认得的那一级找。
                    } else if case .found(let item) = look(path), item.kind == .folder, !isEntered(item, name, at: path, base) { way = .closed } else { way = .unknown(current) }
                    ways[path] = way
                }
                if index == names.count - 1 { return way }
                switch way {
                case .known(let entry): current = entry
                case .skipped, .closed: return .closed
                case .stray, .unknown: return way
                }
            }
            return .known(current)
        }
        /// - Parameter isItself: 标志变了，或系统丢了细节：略过着的也要自己再判一次。
        func add(_ path: String, deep: Bool = false, isItself: Bool = false) throws {
            guard asked.insert("\(deep) \(isItself) \(path)").inserted else { return }
            switch try way(path) {
            case .known(let entry): put(entry, deep)
            case .skipped(let entry, let keepsTop): if isItself || keepsTop { put(entry, deep) }
            // 轮到它时标志可能又没了，这条改动就得靠它连里面一起重看。
            case .stray(let entry): put(entry, true)
            case .unknown(let entry): put(entry, false)
            case .closed: break
            case nil:
                // 丢了细节的那一段比监听的目录还大。
                if deep, Relative.parts(feed.relative, below: path) != nil { try add(feed.relative, deep: true) }
            }
        }
        /// 「旁边」的标志变了，上一级却答不了的下级：它们还要看里面。
        func addInner(_ folder: String, _ sign: String) throws {
            guard asked.insert("\(sign)/\(folder)").inserted, case .known(let entry)? = try way(folder), let base = places.first(where: { Relative.parts(folder, below: $0.relative) != nil }) else { return }
            let path = Relative.parts(folder, below: base.relative)!.reduce(base.path!) { $0.joined($1) }
            for (id, name) in try database().all("select id, name from entry where parent = ? and kind in (1, 3)", .int(entry), read: { ($0.int(0), $0.text(1)) })
            where filter.caches.candidates(at: path.joined(name)).contains(where: { $0.cases.contains { $0.looksInside && $0.signs.contains { $0.beside.contains { SignPaths.fits(sign, $0) } } } }) { put(id, false) }
        }
        for event in batch.events where !event.isRootChange {
            let parts = event.path.split(separator: "/", omittingEmptySubsequences: true)
            // 先认标志，再看路径里有没有略过的：里面刚出现的标志，正是它说了算。
            for length in 1...2 where parts.count >= length {
                let sign = parts.suffix(length).joined(separator: "/").lowercased(), folder = parts.dropLast(length).joined(separator: "/")
                if SignPaths.isInside(sign) {
                    try add(folder, isItself: true)
                    if let (parent, _) = Relative.split(folder) { try add(parent) }
                    if places.contains(where: { $0.relative == folder }) { checksRoots = true }
                }
                if SignPaths.isBeside(sign) {
                    try add(folder)
                    try addInner(folder, sign)
                    if places.contains(where: { Relative.split($0.relative)?.parent == folder }) { checksRoots = true }
                }
            }
            if event.isDeep {
                checksRoots = true
                // 里面有自己一棵树的，外层重看时走不到。这会儿做不了的也排上：事件号照样会记成听到了。
                for root in roots.values where root.entry != 0 && plans[root.key]?.volume == feed.volume && Relative.parts(root.relative, below: event.path) != nil { put(root.entry, true) }
            }
            if event.isFolder || event.isDeep { try add(event.path, deep: event.isDeep, isItself: event.isDeep) }
            if let (parent, _) = Relative.split(event.path) { try add(parent) }
        }
        return (found, checksRoots)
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

/// 哪些文件名是标志。两段的，开头一段也算：整个文件夹移进来时只有它自己的事件。都不分大小写。
private enum SignPaths {
    private static let signs = CacheRule.all.flatMap(\.cases).flatMap(\.signs)
    private static let beside = known(signs.flatMap(\.beside))
    /// 里面有 `.git` 的从不略过，它也算。
    private static let inside = known([".git"] + signs.flatMap { $0.inside + $0.insideAbsent + ($0.tag.map { [$0.file] } ?? []) })
    private static let suffixes = signs.flatMap(\.insideAbsent).filter { $0.hasPrefix("*") }.map { $0.dropFirst().lowercased() }
    private static func known(_ paths: [String]) -> Set<String> { Set(paths.flatMap { [$0.lowercased(), $0.prefix { $0 != "/" }.lowercased()] }) }

    static func isBeside(_ path: String) -> Bool { beside.contains(path) }
    static func isInside(_ path: String) -> Bool { inside.contains(path) || !path.contains("/") && suffixes.contains(where: path.hasSuffix) }
    static func fits(_ path: String, _ sign: String) -> Bool { sign.lowercased() == path || sign.lowercased().hasPrefix(path + "/") }
}
private extension String {
    /// 相对卷根的位置可以是空的。
    func joined(_ name: String) -> String { isEmpty ? name : self == "/" ? "/" + name : self + "/" + name }
}
