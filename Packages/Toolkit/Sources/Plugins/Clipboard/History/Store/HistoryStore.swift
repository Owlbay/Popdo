import CoreGraphics
import Foundation
import Synchronization

/// 暂停、清除、关闭、删除时在主线程加一。入库提交前核对，变了就回滚，迟到的东西因此写不回来（HIS-08）。
final class Generation: Sendable {
    private let value = Mutex(0)
    var current: Int { value.withLock { $0 } }
    func advance() { value.withLock { $0 += 1 } }
}

/// 只给测试用：让开库、建库或升级的某一步、改名、提交失败，停在提交前、清到期之前，或在让出时插进别的事。
struct StoreFaults: Sendable {
    var open: @Sendable () throws(StoreError) -> Void = {}
    var upgrade: @Sendable (_ step: Int) throws(StoreError) -> Void = { _ in }
    var rename: @Sendable () throws(StoreError) -> Void = {}
    var commit: @Sendable () throws(StoreError) -> Void = {}
    var beforeCommit: @Sendable () -> Void = {}
    var beforeSweep: @Sendable () -> Void = {}
    /// 跨批的几件事让出存储的地方。
    enum Pause: Sendable { case batch, reclaim, orphans }
    var pause: @Sendable (Pause) async -> Void = { _ in }
    /// 能叫停的查询与整理，每次问要不要停之前。
    var whileRunning: @Sendable () -> Void = {}
    /// 先照常找多久，还没找完才去顺着读库文件。
    var trial = Duration.milliseconds(25)
    /// 顺着读库文件，读这一块之前。
    var preread: @Sendable (_ place: Int64) throws(StoreError) -> Void = { _ in }
    /// 磁盘余量，nil 是看真的。
    var freeSpace: Int?
    var log: (@Sendable (String) -> Void)?
}

/// 顺着读库文件读到了哪里。每次开面板一个：换了词就停在半路，下一次从那里接着读；读到头或读不成就不再读。
final class Preread: Sendable {
    private let place = Mutex<Int64?>(0)
    /// 下一块从哪里读，nil 是不用读了。
    var next: Int64? { get { place.withLock { $0 } } set { place.withLock { $0 = newValue } } }
}

/// 列表里的一行，不带正文与原件。
struct HistoryRow: Identifiable, Equatable, Sendable {
    var id: Int64, kind: HistoryKind, title: String, copiedAt: Date, isFavorite: Bool
    /// 一次复制了不止一个文件。
    var isGroup = false
}
/// 预览栏要的。
struct HistoryDetail: Equatable, Sendable {
    var id: Int64, kind: HistoryKind, copiedAt: Date
    /// 前 10000 字。
    var text = ""
    /// 全文除空白外的字数。
    var characters = 0
    var files: [URL] = []
    var width = 0, height = 0
    /// 图片原件的大小。
    var bytes = 0
}
/// 放回剪贴板要的全部数据。
enum Payload: Equatable, Sendable {
    case text(String, rich: [String: Data])
    /// 原件没了就是 nil。
    case image(type: String, URL?)
    case files([URL])
}
public struct HistorySummary: Equatable, Sendable {
    public var count = 0, bytes = 0, favorites = 0
    /// 库在，但打不开。
    public var isUnreadable = false
    public init(count: Int = 0, bytes: Int = 0, favorites: Int = 0, isUnreadable: Bool = false) {
        self.count = count; self.bytes = bytes; self.favorites = favorites; self.isUnreadable = isUnreadable
    }
}
/// 占了多少。
struct Usage: Equatable, Sendable {
    /// 各类型的条数与内容的字节；没有记录的类型不在里面。
    var kinds: [HistoryKind: Quota.Sum] = [:]
    var favorites = 0
    /// 历史在磁盘上实际占的：图片原件与缩略图，加库里在用的页。日志与还没归还的空页不算。
    var bytes = 0
    /// 其中搜索用的副本与索引：在用的页减去库里存的内容。
    var index = 0
    /// 库在，但打不开。
    var isUnreadable = false
    var count: Int { kinds.values.reduce(0) { $0 + $1.count } }
    /// 只算内容，与容量上限同一种算法。
    var summary: HistorySummary { HistorySummary(count: count, bytes: kinds.values.reduce(0) { $0 + $1.bytes }, favorites: favorites, isUnreadable: isUnreadable) }
}
/// 清理条件。nil 是不限；一个类型都没有就什么也不选。
struct Cleanup: Equatable, Sendable {
    var kinds: Set<HistoryKind> = [], olderThanDays: Int?, largerThanMegabytes: Int?, includesFavorites = false
}
/// 一次预览的结果，也是删除的依据：只删这里面的。用完就放掉，十万条约 1.6 MB。
struct CleanupPlan: Sendable {
    fileprivate(set) var bytes = 0
    /// 普通项在前，从 `plain` 起是收藏：是不是收藏不用每条另存。
    fileprivate var items: [(id: Int64, time: Double)] = [], plain = 0
    var count: Int { items.count }
}
/// 跨批的删除怎么和外面打交道。
struct Pace: Sendable {
    /// 用户点的「停止」：做完手上这一批就停。
    var halt = Halt()
    /// 每批之后问一次，有人在等这个库就先让出来。
    var isAwaited: @MainActor @Sendable () -> Bool = { false }
    /// 每批之后报一次：看过几条，真删了几条。
    var onBatch: @MainActor @Sendable (_ seen: Int, _ removed: Int) -> Void = { _, _ in }
}
enum IngestOutcome: Equatable, Sendable {
    case stored(Int64)
    /// 不支持的内容。
    case skipped
    case refused(Quota.Refusal)
    /// 提交前代次变了。
    case superseded
}

/// 全部 SQLite 与文件操作，哈希、转码、缩略图也在这里，都不占主线程。
/// 不带 `async` 的方法里都没有等待点，因此一次入库不会和一次删除交错。
/// 带 `async` 的几个（清到期与超额、清普通项、按名单清理、核对图片文件）是跨批的：每一批是一个没有等待点的整体，自成一个事务，
/// 批与批之间让出存储，这时可能插进新的入库、收藏、删除、清空或关库。所以每批都按那时的库重新取；手里有名单的，删之前逐条核对。
/// 到期与超额只认库里的策略；带 `limits` 的几个方法，不给就用它，给了是测试要用小数字。
actor HistoryStore {
    let folder: URL
    private let blobs: Blobs, generation: Generation, faults: StoreFaults
    private var database: Database?
    /// 开库之后就是库里的那一份。
    private(set) var policy = Policy()
    /// 停用时设：分批做的几件事做完手上这一批就停，剩下的以后接着做。设了就不再用这个存储。
    nonisolated let stopping = Halt()
    /// 正在清到期与超额的有几处。
    private var sweeps = 0
    private static let file = "history.sqlite"
    /// 一个事务最多删几条，归还空页时一次最多还几页。都要短，别的操作排在后面等。
    static let batch = 500, pages = 1000
    /// 顺着读库文件时一块多大。
    static let block = 4 << 20

    init(folder: URL, generation: Generation = Generation(), faults: StoreFaults = StoreFaults()) {
        self.folder = folder; self.generation = generation; self.faults = faults
        blobs = Blobs(folder)
    }
    /// 只看有没有留下库，不打开。
    static func exists(in folder: URL) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: file).path) }

    /// 盘上的库还没升到现在的格式：这时不能存新格式的偏好，退回旧版会按默认值删记录。只看文件头，不开库；认不出是库的不算。
    static func isOld(in folder: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: folder.appending(path: file)), let head = try? file.read(upToCount: 64),
              head.count == 64, head.starts(with: Data("SQLite format 3\0".utf8)) else { return false }
        return head[60..<64].reduce(0) { $0 << 8 | Int64($1) } < Schema.version
    }

    // MARK: 开与关

    /// - Parameter seed: 偏好里的策略，只在建库和升级时写进去；nil 是没有或读不出来。
    /// - Returns: 库里的策略。
    @discardableResult func open(_ seed: Policy? = nil) throws(StoreError) -> Policy {
        if database != nil { return policy }
        try faults.open()
        try blobs.prepare()
        let place = folder.appending(path: Self.file)
        // 先按权限建好空文件，SQLite 给旁边两个文件用同样的权限。
        if !FileManager.default.fileExists(atPath: place.path) { FileManager.default.createFile(atPath: place.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        let database = try Database(place)
        database.log = faults.log
        try Schema.prepare(database, seed: seed, step: faults.upgrade)
        let policy = try Schema.policy(in: database)
        self.database = database; self.policy = policy
        return policy
    }
    var isOpen: Bool { database != nil }
    func close() {
        try? checkpoint()
        database = nil
    }
    /// 关库，把整个目录删干净。库坏了也做得成。抛错是没删干净。
    /// - Parameter policy: 重新建一个库，沿用这份策略；nil 就不建。
    /// - Returns: 删干净了，却没能重新建好的原因。
    @discardableResult func wipe(reopening policy: Policy? = nil) throws(StoreError) -> StoreError? {
        database = nil
        try empty()
        guard let policy else { return nil }
        do throws(StoreError) { try open(policy); return nil } catch {
            // 建到一半的不留，不然看着像还有历史。
            try? empty()
            return error
        }
    }
    private func empty() throws(StoreError) {
        for item in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            do { try FileManager.default.removeItem(at: item) } catch { throw .failed }
        }
    }
    private func opened() throws(StoreError) -> Database {
        guard let database else { throw .closed }
        return database
    }
    private func pragma(_ name: String) throws(StoreError) -> Int { try opened().query("PRAGMA \(name)") { Int($0.int(0)) }.first ?? 0 }
    /// 删掉的内容不留在日志里。
    private func checkpoint() throws(StoreError) { _ = try database?.query("PRAGMA wal_checkpoint(TRUNCATE)") { _ in () } }
    private func transaction<T>(_ work: (Database) throws(StoreError) -> T) throws(StoreError) -> T {
        let database = try opened()
        try database.execute("BEGIN IMMEDIATE")
        do throws(StoreError) {
            let result = try work(database)
            try database.execute("COMMIT")
            return result
        } catch {
            try? database.execute("ROLLBACK")
            throw error
        }
    }

    // MARK: 入库

    /// - Parameters:
    ///   - seen: 看到这次复制时的代次。
    ///   - free: 磁盘余量，nil 是读不到。
    func ingest(_ draft: Draft, _ limits: Quota.Limits? = nil, now: Date, generation seen: Int, free: Int? = nil) throws(StoreError) -> IngestOutcome {
        let database = try opened(), limits = limits ?? policy.limits, kind = Database.Value.int(draft.kind.rawValue), hash = Database.Value.blob(draft.hash)
        let old = try database.query("SELECT id, bytes, copied_at, favorite, ext FROM entry WHERE kind = ? AND hash = ?", [kind, hash]) {
            (item: Self.item(draft.kind, $0, isFavorite: $0.int(3) != 0), ext: $0.text(4))
        }.first
        var staged: Blobs.Staged?, bytes = 0, title = "", search = "", body: String?, rich: [String: Data] = [:], files: [URL] = []
        switch draft {
        case .text(let text, let extra), .url(let text, let extra):
            title = Snapshot.title(of: text); search = Snapshot.fold(text); body = text; rich = extra
            bytes = extra.values.reduce(text.utf8.count) { $0 + $1.count }
        case .files(let urls):
            files = urls
            title = Snapshot.title(of: urls); search = Snapshot.fold(urls.map(\.lastPathComponent).joined(separator: "\n"))
            bytes = urls.reduce(0) { $0 + $1.path.utf8.count + $1.lastPathComponent.utf8.count }
        case .image(let image):
            if let old, blobs.original(old.item.id, old.ext ?? "") != nil { bytes = old.item.bytes; break }
            guard let ready = try blobs.stage(image) else { return .skipped }
            staged = ready
            title = "\(ready.width) × \(ready.height)"; bytes = ready.bytes
        }
        defer { if let staged { blobs.discard(staged) } }

        let others = try totals(limits, now: now).excluding(old?.item, limits, now: now)
        if let reason = Quota.refusal(bytes: bytes, replacing: old?.item, others, limits) { return .refused(reason) }
        // 只更新时间的不占地方，不受限；原件没了、要重新写一份的照算。
        let growth = staged == nil ? bytes - (old?.item.bytes ?? 0) : bytes
        if let free, growth > 0, Quota.isLow(free, storing: growth) {
            // 读余量的时候可能已经暂停或清空了。
            guard generation.current == seen else { return .superseded }
            let usage = try usage(now: now)
            return .refused(.diskLow(canClean: usage.count > 0 && usage.bytes >= Quota.reserve + growth - free))
        }
        // 最多顺带删一批：刚改紧上限时，不能让这一次复制在一个事务里删掉几万条。还超就先存下，由后台接着删。
        let expired = try expired(limits, now: now, atMost: Self.batch).filter { $0.id != old?.item.id }
        let excess = try Quota.excess(others, limits, reserving: Quota.Sum(count: 1, bytes: bytes)) { () throws(StoreError) in
            try oldest(limits, now: now, atMost: Self.batch - expired.count).filter { $0.id != old?.item.id }
        }
        let removing = expired + excess.items
        var placed: Int64?
        do throws(StoreError) {
            let id = try transaction { database throws(StoreError) -> Int64 in
                try drop(removing, in: database)
                try mark(unfinished: !excess.isDone, in: database)
                let id: Int64
                if let old {
                    id = old.item.id
                    try database.run("UPDATE entry SET copied_at = ?, bytes = ? WHERE id = ?", .real(now.timeIntervalSince1970), .int(Int64(bytes)), .int(id))
                    if let staged { try database.run("UPDATE entry SET ext = ? WHERE id = ?", .text(staged.ext), .int(id)) }
                    try database.run("DELETE FROM rich WHERE entry_id = ?", .int(id))
                } else {
                    try database.run("INSERT INTO entry(kind, hash, title, search, body, bytes, copied_at, created_at, width, height, ext) VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                                     kind, hash, .text(title), .text(search), body.map { .text($0) } ?? .null, .int(Int64(bytes)),
                                     .real(now.timeIntervalSince1970), .real(now.timeIntervalSince1970),
                                     staged.map { .int(Int64($0.width)) } ?? .null, staged.map { .int(Int64($0.height)) } ?? .null, staged.map { .text($0.ext) } ?? .null)
                    id = database.lastID
                    for (index, file) in files.enumerated() {
                        try database.run("INSERT INTO file VALUES(?,?,?,?)", .int(id), .int(Int64(index)), .text(file.path), .text(file.lastPathComponent))
                    }
                }
                for (type, data) in rich { try database.run("INSERT INTO rich VALUES(?,?,?)", .int(id), .text(type), .blob(data)) }
                if let staged {
                    try faults.rename()
                    placed = id
                    try blobs.place(staged, as: id)
                }
                faults.beforeCommit()
                guard generation.current == seen else { throw .superseded }
                try faults.commit()
                return id
            }
            removeFiles(of: removing)
            return .stored(id)
        } catch {
            placed.map(blobs.remove)
            if error == .superseded { return .superseded }
            throw error
        }
    }

    // MARK: 查询

    /// 一页，新的在前。
    /// - Parameters:
    ///   - words: 折叠过的词，一行要全都含有。
    ///   - last: 从它后面接着取，给上一页的最后一行。按时间与编号接，不按第几行：中途有新记录插进来也不重复、不漏。
    ///   - count: 最多几行，nil 是全部。
    ///   - halt: 设了就停下，抛 `.interrupted`。
    ///   - preread: 给了而且带搜索词，一时没找完就先把库文件顺着读一遍再找。常见的词马上就凑够一页，不必读。
    func rows(_ words: [String] = [], _ kind: HistoryKind? = nil, onlyFavorites: Bool = false, _ limits: Quota.Limits? = nil, now: Date,
              after last: HistoryRow? = nil, atMost count: Int? = nil, halt: Halt? = nil, preread: Preread? = nil) throws(StoreError) -> [HistoryRow] {
        let limits = limits ?? policy.limits
        var parts: [(sql: String, values: [Database.Value])] = []
        if kind == nil, !onlyFavorites {
            // 顺着时间索引走，凑够一页就停。
            let keep = limits.keep.keys
            parts = [(keep.isEmpty ? "1" : keep.map { _ in "NOT (favorite = 0 AND kind = ? AND copied_at < ?)" }.joined(separator: " AND "),
                      keep.flatMap { [.int($0.rawValue), .real(cutoff($0, limits, now: now))] })]
        } else {
            // 挑了类型或只看收藏：每种类型的普通项与收藏各是汇总索引里现成按时间排好的一段，几段边走边合。
            // 顺着时间索引挑的话，不足一页的类型要把全表看完。
            for kind in kind.map({ [$0] }) ?? HistoryKind.allCases {
                for isFavorite in onlyFavorites ? [true] : [false, true] {
                    parts.append(("kind = ? AND favorite = ? AND copied_at >= ?",
                                  [.int(kind.rawValue), .int(isFavorite ? 1 : 0), .real(isFavorite ? -.infinity : cutoff(kind, limits, now: now))]))
                }
            }
        }
        var rest = "", restValues: [Database.Value] = []
        if let last { rest += " AND (copied_at, id) < (?, ?)"; restValues += [.real(last.copiedAt.timeIntervalSince1970), .int(last.id)] }
        for word in words { rest += " AND instr(search, ?) > 0"; restValues.append(.text(word)) }
        let sql = parts.map { "SELECT id, kind, title, copied_at, favorite, EXISTS(SELECT 1 FROM file WHERE entry_id = id AND position = 1) FROM entry WHERE \($0.sql)\(rest)" }
            .joined(separator: " UNION ALL ")
        let values = parts.flatMap { $0.values + restValues } + [.int(Int64(count ?? -1))]
        let isStopped = halt.map { halt in { [faults] in faults.whileRunning(); return halt.isSet || Task.isCancelled } }
        func find(until isStopped: (() -> Bool)?) throws(StoreError) -> [HistoryRow] {
            try opened().query(sql + " ORDER BY copied_at DESC, id DESC LIMIT ?", values, until: isStopped) { row in
                HistoryRow(id: row.int(0), kind: HistoryKind(rawValue: row.int(1)) ?? .text, title: row.text(2) ?? "",
                           copiedAt: Date(timeIntervalSince1970: row.real(3)), isFavorite: row.int(4) != 0, isGroup: row.int(5) != 0)
            }
        }
        guard !words.isEmpty, let preread, preread.next != nil else { return try find(until: isStopped) }
        let end = ContinuousClock.now + faults.trial
        var isOver = false
        do throws(StoreError) {
            return try find {
                if isStopped?() == true { return true }
                isOver = .now >= end
                return isOver
            }
        } catch { guard error == .interrupted, isOver else { throw error } }
        try self.preread(preread, until: isStopped)
        return try find(until: isStopped)
    }
    /// 库文件不在系统缓存里时（重启后第一次），逐条比对要零碎地读遍它，慢十倍。读不成就算了，照常查。
    private func preread(_ preread: Preread, until isStopped: (() -> Bool)?) throws(StoreError) {
        let database = try opened()
        while let place = preread.next {
            if isStopped?() == true { throw .interrupted }
            let hasMore = (try? faults.preread(place)) != nil && database.skim(from: place, Self.block)
            preread.next = hasMore ? place + Int64(Self.block) : nil
        }
    }
    func detail(_ id: Int64) throws(StoreError) -> HistoryDetail? {
        let database = try opened()
        let found = try database.query("SELECT kind, copied_at, body, width, height, ext FROM entry WHERE id = ?", [.int(id)]) { row in
            let body = row.text(2) ?? ""
            return (HistoryDetail(id: id, kind: HistoryKind(rawValue: row.int(0)) ?? .text, copiedAt: Date(timeIntervalSince1970: row.real(1)),
                                  text: String(body.prefix(10000)), characters: body.reduce(0) { $1.isWhitespace ? $0 : $0 + 1 },
                                  width: row.optionalInt(3) ?? 0, height: row.optionalInt(4) ?? 0), row.text(5))
        }.first
        guard let found else { return nil }
        var detail = found.0
        if detail.kind == .files { detail.files = try files(of: id) }
        if let ext = found.1, let original = blobs.original(id, ext) { detail.bytes = (try? original.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        return detail
    }
    func thumbnail(_ id: Int64, fitting pixels: Int) -> CGImage? { blobs.thumbnail(id, fitting: pixels) }
    func payload(_ id: Int64) throws(StoreError) -> Payload? {
        let database = try opened()
        guard let (kind, body, ext) = try database.query("SELECT kind, body, ext FROM entry WHERE id = ?", [.int(id)], { ($0.int(0), $0.text(1), $0.text(2)) }).first else { return nil }
        switch HistoryKind(rawValue: kind) {
        case .image:
            let type = ["jpg": "public.jpeg", "heic": "public.heic"][ext ?? ""] ?? "public.png"
            return .image(type: type, blobs.original(id, ext ?? ""))
        case .files: return .files(try files(of: id))
        default:
            let rich = try database.query("SELECT type, data FROM rich WHERE entry_id = ?", [.int(id)]) { ($0.text(0) ?? "", $0.data(1)) }
            return .text(body ?? "", rich: Dictionary(rich) { $1 })
        }
    }
    private func files(of id: Int64) throws(StoreError) -> [URL] {
        try opened().query("SELECT path FROM file WHERE entry_id = ? ORDER BY position", [.int(id)]) { URL(filePath: $0.text(0) ?? "") }
    }
    func summary(_ limits: Quota.Limits? = nil, now: Date) throws(StoreError) -> HistorySummary {
        let totals = try totals(limits ?? policy.limits, now: now)
        return HistorySummary(count: totals.count, bytes: totals.bytes, favorites: totals.favorites.count)
    }
    /// 不为此遍历图片目录：图片的字节入库时就记下了。
    func usage(now: Date) throws(StoreError) -> Usage {
        var usage = Usage(), files = 0, content = 0
        for part in try sums(policy.limits, now: now) where part.sum.count > 0 {
            usage.kinds[part.kind, default: Quota.Sum()].count += part.sum.count; usage.kinds[part.kind]?.bytes += part.sum.bytes
            if part.isFavorite { usage.favorites += part.sum.count }
        }
        // 到期了还没删掉的，照样占着磁盘。
        for part in try sums(Quota.Limits(keep: [:], count: nil, bytes: nil), now: now) { if part.kind == .image { files += part.sum.bytes } else { content += part.sum.bytes } }
        let pages = try (pragma("page_count") - pragma("freelist_count")) * pragma("page_size")
        usage.bytes = files + pages; usage.index = max(0, pages - content)
        return usage
    }
    /// 符合条件的有哪些。到期了还没清的不算：列表里已经看不见，会自己清掉。
    func preview(_ cleanup: Cleanup, now: Date) throws(StoreError) -> CleanupPlan {
        var plan = CleanupPlan()
        let before = cleanup.olderThanDays.map { now.addingTimeInterval(-Double($0) * 86400).timeIntervalSince1970 } ?? .infinity
        for isFavorite in cleanup.includesFavorites ? [false, true] : [false] {
            for kind in HistoryKind.allCases where cleanup.kinds.contains(kind) {
                let found = try opened().query("SELECT id, copied_at, bytes FROM entry WHERE kind = ? AND favorite = ? AND copied_at >= ? AND copied_at < ? AND bytes > ? ORDER BY copied_at", [
                    .int(kind.rawValue), .int(isFavorite ? 1 : 0), .real(isFavorite ? -.infinity : cutoff(kind, policy.limits, now: now)), .real(before),
                    .int(Int64(cleanup.largerThanMegabytes.map { $0 << 20 } ?? -1)),
                ]) { (item: (id: $0.int(0), time: $0.real(1)), bytes: Int($0.int(2))) }
                plan.items += found.map(\.item); plan.bytes += found.reduce(0) { $0 + $1.bytes }
            }
            if !isFavorite { plan.plain = plan.items.count }
        }
        return plan
    }
    /// 最早到期的那一条何时到期。
    func nextExpiry(_ limits: Quota.Limits? = nil) throws(StoreError) -> Date? {
        var first: Date?
        for (kind, keep) in (limits ?? policy.limits).keep {
            guard let oldest = try items(kind, "ORDER BY copied_at LIMIT 1", []).first else { continue }
            first = min(first ?? .distantFuture, oldest.copiedAt.addingTimeInterval(keep))
        }
        return first
    }

    // MARK: 从覆盖索引得出

    /// 这个时刻之前复制的就到期了；不限时没有这样的时刻。
    private func cutoff(_ kind: HistoryKind, _ limits: Quota.Limits, now: Date) -> Double {
        limits.keep[kind].map { now.addingTimeInterval(-$0).timeIntervalSince1970 } ?? -.infinity
    }
    /// 没到期的普通项与全部收藏，按类型分开。
    private func sums(_ limits: Quota.Limits, now: Date) throws(StoreError) -> [(kind: HistoryKind, isFavorite: Bool, sum: Quota.Sum)] {
        let database = try opened()
        var sums: [(kind: HistoryKind, isFavorite: Bool, sum: Quota.Sum)] = []
        for kind in HistoryKind.allCases {
            for isFavorite in [false, true] {
                sums += try database.query("SELECT count(*), sum(bytes) FROM entry WHERE kind = ? AND favorite = ? AND copied_at >= ?",
                                           [.int(kind.rawValue), .int(isFavorite ? 1 : 0), .real(isFavorite ? -.infinity : cutoff(kind, limits, now: now))]) {
                    (kind, isFavorite, Quota.Sum(count: Int($0.int(0)), bytes: Int($0.int(1))))
                }
            }
        }
        return sums
    }
    private func totals(_ limits: Quota.Limits, now: Date) throws(StoreError) -> Quota.Totals {
        try sums(limits, now: now).reduce(into: Quota.Totals()) {
            let place = $1.isFavorite ? \Quota.Totals.favorites : \.plain
            $0[keyPath: place].count += $1.sum.count; $0[keyPath: place].bytes += $1.sum.bytes
        }
    }
    private static func item(_ kind: HistoryKind, _ row: Database.Row, isFavorite: Bool = false) -> Quota.Item {
        Quota.Item(id: row.int(0), kind: kind, bytes: Int(row.int(1)), copiedAt: Date(timeIntervalSince1970: row.real(2)), isFavorite: isFavorite)
    }
    /// 一种类型的普通项。
    private func items(_ kind: HistoryKind, _ rest: String, _ values: [Database.Value]) throws(StoreError) -> [Quota.Item] {
        try opened().query("SELECT id, bytes, copied_at FROM entry WHERE kind = ? AND favorite = 0 \(rest)", [.int(kind.rawValue)] + values) { Self.item(kind, $0) }
    }
    /// 到期的普通项，最多这么多条。
    private func expired(_ limits: Quota.Limits, now: Date, atMost count: Int) throws(StoreError) -> [Quota.Item] {
        var found: [Quota.Item] = []
        for kind in limits.keep.keys where found.count < count {
            found += try items(kind, "AND copied_at < ? LIMIT ?", [.real(cutoff(kind, limits, now: now)), .int(Int64(count - found.count))])
        }
        return found
    }
    /// 没到期的普通项，跨类型从最旧的起，最多这么多条；nil 是全部。
    private func oldest(_ limits: Quota.Limits, now: Date, atMost count: Int?) throws(StoreError) -> [Quota.Item] {
        var found: [Quota.Item] = []
        for kind in HistoryKind.allCases {
            found += try items(kind, "AND copied_at >= ? ORDER BY copied_at, id LIMIT ?", [.real(cutoff(kind, limits, now: now)), .int(Int64(count ?? -1))])
        }
        found.sort { ($0.copiedAt, $0.id) < ($1.copiedAt, $1.id) }
        return count.map { Array(found.prefix($0)) } ?? found
    }

    // MARK: 没删完的记号

    private func isUnfinished() throws(StoreError) -> Bool { try opened().query("SELECT unfinished FROM policy") { $0.int(0) != 0 }.first ?? false }
    private func mark(unfinished: Bool, in database: Database) throws(StoreError) {
        let value = Database.Value.int(unfinished ? 1 : 0)
        try database.run("UPDATE policy SET unfinished = ? WHERE unfinished <> ?", value, value)
    }
    /// 超出上限的没删完，又没有哪一处正在接着删。
    var needsSweep: Bool { get throws(StoreError) { sweeps == 0 ? try isUnfinished() : false } }

    // MARK: 修改

    /// 只改策略，不删东西。改紧之后还有要淘汰的，在同一个事务里记下没删完：删到一半退出了，以后也会接着删。
    /// 改松时只留原来的记号，不新记：别的上限可能早就超了（取消过收藏），那些不能因为改松反而被删。
    /// - Returns: 接着要删几条。
    @discardableResult func adopt(_ policy: Policy, now: Date) throws(StoreError) -> Int {
        let limits = policy.limits, wasUnfinished = try isUnfinished(), removes = wasUnfinished || policy.isTighter(than: self.policy)
        let isOver = removes ? Quota.isOver(try totals(limits, now: now), limits) : false
        try transaction { database throws(StoreError) in
            try Schema.save(policy, in: database)
            try mark(unfinished: isOver, in: database)
        }
        self.policy = policy
        return removes ? (try? impact(of: limits, now: now).removed) ?? 0 : 0
    }

    /// 从历史里复制了它：只更新时间。
    func touch(_ id: Int64, now: Date) throws(StoreError) {
        try opened().run("UPDATE entry SET copied_at = ? WHERE id = ?", .real(now.timeIntervalSince1970), .int(id))
    }
    /// 取消收藏时已经过了保存时间的，从现在起重新算；否则按一下键它当场就没了，找不回来。
    func setFavorite(_ id: Int64, _ isFavorite: Bool, _ limits: Quota.Limits? = nil, now: Date) throws(StoreError) {
        let limits = limits ?? policy.limits
        // 该删的其实已经删完、只是记号还没清的，先清掉：不然取消的这一条会被当成没删完的，当场没了。
        var isFinished = false
        if !isFavorite, try isUnfinished() { isFinished = !Quota.isOver(try totals(limits, now: now), limits) }
        try transaction { database throws(StoreError) in
            if isFinished { try mark(unfinished: false, in: database) }
            try database.run("UPDATE entry SET favorite = ? WHERE id = ?", .int(isFavorite ? 1 : 0), .int(id))
            if isFavorite { return }
            for (kind, keep) in limits.keep {
                try database.run("UPDATE entry SET copied_at = ? WHERE id = ? AND kind = ? AND copied_at < ?", .real(now.timeIntervalSince1970), .int(id),
                                 .int(kind.rawValue), .real(now.addingTimeInterval(-keep).timeIntervalSince1970))
            }
        }
    }
    func delete(_ ids: [Int64]) throws(StoreError) {
        if ids.isEmpty { return }
        try transaction { database throws(StoreError) in for id in ids { try database.run("DELETE FROM entry WHERE id = ?", .int(id)) } }
        ids.forEach(blobs.remove)
        try checkpoint()
    }
    /// 撤回 `at` 那一刻新记的一条。收藏过、又复制过或从历史里用过的，已经是用户要的，不动。
    func retract(_ id: Int64, at: Date) throws(StoreError) -> Bool {
        let time = Database.Value.real(at.timeIntervalSince1970)
        let ids = try opened().query("SELECT id FROM entry WHERE id = ? AND favorite = 0 AND created_at = ? AND copied_at = ?", [.int(id), time, time]) { $0.int(0) }
        try delete(ids)
        return !ids.isEmpty
    }
    /// 按这组上限会删掉几条普通项；收藏是不是已经超过它。
    func impact(of limits: Quota.Limits, now: Date) throws(StoreError) -> (removed: Int, favoritesExceed: Bool) {
        let all = try totals(Quota.Limits(keep: [:], count: nil, bytes: nil), now: now), kept = try totals(limits, now: now)
        let excess = try Quota.excess(kept, limits) { () throws(StoreError) in try oldest(limits, now: now, atMost: nil) }
        return (all.count - kept.count + excess.items.count,
                Quota.exceeds(kept.favorites.count, limits.count) || Quota.exceeds(kept.favorites.bytes, limits.bytes))
    }

    // MARK: 分批删

    private func drop(_ items: [Quota.Item], in database: Database) throws(StoreError) {
        if items.isEmpty { return }
        try database.execute("DELETE FROM entry WHERE id IN (\(items.map { "\($0.id)" }.joined(separator: ", ")))")
    }
    /// 用户挑的那几条，自成一个事务。
    private func drop(_ items: [Quota.Item]) throws(StoreError) { try transaction { database throws(StoreError) in try drop(items, in: database); try faults.commit() } }
    /// 提交之后才删文件。别的类型没有文件，不必去碰磁盘。
    private func removeFiles(of items: [Quota.Item]) { for item in items where item.kind == .image { blobs.remove(item.id) } }
    private var isStopped: Bool { stopping.isSet || Task.isCancelled }

    /// 一批接一批，直到 `step` 一条也没得看。每批之后让出存储。
    /// - Parameters:
    ///   - ignoresCancel: 只在停用时停，发起它的任务被取消不算。
    ///   - step: 做一批，自成一个事务，返回看过几条、真删了几条。
    private func inBatches(ignoresCancel: Bool = false, _ pace: Pace? = nil, _ step: () throws(StoreError) -> (seen: Int, removed: Int)) async -> (done: Int, error: StoreError?) {
        var done = 0
        do throws(StoreError) {
            while !(ignoresCancel ? stopping.isSet : isStopped), pace?.halt.isSet != true, case let count = try step(), count.seen > 0 {
                done += count.removed
                await pace?.onBatch(count.seen, count.removed)
                await faults.pause(.batch)
                if await pace?.isAwaited() == true { break }
                await Task.yield()
            }
        } catch { return (done, error) }
        return (done, nil)
    }
    /// 归还空页，截断日志。停下、做完、出错都要做。归还也分批、批与批之间让出；被停用的只还一批，剩下的下次清理时再还。
    /// 有人等着库也先还一批再让：什么都没做就让，关着时两份删除会互相让个没完。
    private func tidy(after done: Int, _ pace: Pace? = nil) async {
        func free() -> Int { (try? pragma("freelist_count")) ?? 0 }
        var hasChanged = done > 0, left = free()
        while left > 0, (try? database?.query("PRAGMA incremental_vacuum(\(Self.pages))") { _ in () }) != nil {
            let now = free()
            // 旧版升上来、还没整理过的库还不了。
            guard now < left else { break }
            left = now; hasChanged = true
            if isStopped { break }
            await faults.pause(.reclaim)
            if left > 0, await pace?.isAwaited() == true { break }
            await Task.yield()
        }
        if hasChanged { try? checkpoint() }
    }

    /// 清到期的；有「没删完」的记号时，再接着删超出上限的。没有记号就不管超额，留到下次入库时淘汰：收藏超额时取消一条收藏，它不能当场就没了。
    /// 跨批。策略与记号每批重新看，中途改松了就照新的来。被取消或叫停时做完手上这一批就返回，剩下的以后接着清。
    /// - Returns: 删了几条。
    @discardableResult func sweep(_ limits: Quota.Limits? = nil, now: Date, batch: Int = HistoryStore.batch, _ pace: Pace? = nil) async throws(StoreError) -> Int {
        faults.beforeSweep()
        sweeps += 1
        let (done, error) = await inBatches(pace) { () throws(StoreError) in
            let limits = limits ?? policy.limits, expired = try expired(limits, now: now, atMost: batch)
            if !expired.isEmpty {
                try transaction { database throws(StoreError) in try drop(expired, in: database) }
                removeFiles(of: expired)
                return (expired.count, expired.count)
            }
            guard try isUnfinished() else { return (0, 0) }
            let excess = try Quota.excess(try totals(limits, now: now), limits) { () throws(StoreError) in try oldest(limits, now: now, atMost: batch) }
            try transaction { database throws(StoreError) in
                try drop(excess.items, in: database)
                try mark(unfinished: !excess.isDone, in: database)
            }
            removeFiles(of: excess.items)
            return (excess.items.count, excess.items.count)
        }
        // 与最后一次看记号之间没有等待点：之后才记下的，入库那边会看到没有人在删。
        sweeps -= 1
        await tidy(after: done, pace)
        if let error { throw error }
        return done
    }
    /// 删掉此刻的全部普通项。跨批：先记下是哪些，每批删之前再核对还是普通项、没有又复制过，中途新来的、新收藏的都不会被带进去。
    /// 只有停用能让它停在半路，不能让关闭功能等它删完几万条。没有记号，不会接着删，剩下多少设置区会照实说。
    /// 磁盘写满时删行也写不下日志，就先删这一批图片的文件腾地方。图片排在最前面，免得头一批全是文字，什么也腾不出来。
    func clearUnfavorited() async throws(StoreError) {
        var rest = try items(.image, "", [])
        for kind in HistoryKind.allCases where kind != .image { rest += try items(kind, "", []) }
        let (done, error) = await inBatches(ignoresCancel: true) { () throws(StoreError) in
            let batch = Array(rest.prefix(Self.batch))
            if batch.isEmpty { return (0, 0) }
            let now = try opened().query("SELECT id, copied_at FROM entry WHERE favorite = 0 AND id IN (\(batch.map { "\($0.id)" }.joined(separator: ", ")))") {
                ($0.int(0), Date(timeIntervalSince1970: $0.real(1)))
            }
            let times = Dictionary(uniqueKeysWithValues: now), same = batch.filter { times[$0.id] == $0.copiedAt }
            do throws(StoreError) { try drop(same) } catch {
                guard error == .full, same.contains(where: { $0.kind == .image }) else { throw error }
                removeFiles(of: same)
                try drop(same)
            }
            removeFiles(of: same)
            rest.removeFirst(batch.count)
            return (batch.count, same.count)
        }
        await tidy(after: done)
        if let error { throw error }
    }
    /// 只删名单里的，而且到那一刻复制时间与是不是收藏都没变。跨批：又复制过的、新加收藏的、取消收藏的，还有清空之后重新用了旧编号的，都不会被带进去。
    /// 停下的不会以后接着删：用户下次未必还想删。
    /// - Parameter start: 从名单的第几条起；中途让出过库的，接着上次看到的地方。
    func clean(_ plan: CleanupPlan, from start: Int = 0, _ pace: Pace = Pace()) async throws(StoreError) {
        var place = start
        let (done, error) = await inBatches(pace) { () throws(StoreError) in
            let batch = place..<min(place + Self.batch, plan.count)
            if batch.isEmpty { return (0, 0) }
            let times = Dictionary(uniqueKeysWithValues: batch.map { (plan.items[$0].id, (time: plan.items[$0].time, isFavorite: $0 >= plan.plain)) })
            let same = try opened().query("SELECT id, bytes, copied_at, favorite, kind FROM entry WHERE id IN (\(times.keys.map(String.init).joined(separator: ", ")))") { row -> Quota.Item? in
                guard let old = times[row.int(0)], old.time == row.real(2), old.isFavorite == (row.int(3) != 0) else { return nil }
                return Self.item(HistoryKind(rawValue: row.int(4)) ?? .text, row, isFavorite: old.isFavorite)
            }.compactMap(\.self)
            try drop(same)
            removeFiles(of: same)
            place = batch.upperBound
            return (batch.count, same.count)
        }
        await tidy(after: done, pace)
        if let error { throw error }
    }

    // MARK: 开库之后的整理

    /// 删掉库里已经没有的图片文件（上次提交之后、删文件之前退出了）。要逐个列出两个目录，设置区短暂开库时不做。
    /// 跨批：每批现查库里有没有，中途新存的图不会被当成没有主的。
    /// 只有图片算主人：没提交就退出时留下的文件，编号没用掉，之后会落到别的内容头上。
    func removeOrphans() async throws(StoreError) {
        for place in blobs.places {
            var names = (try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? []
            while !isStopped, !names.isEmpty {
                let batch = names.suffix(Self.batch).map { ($0, id: Int64(($0 as NSString).deletingPathExtension)) }
                names.removeLast(batch.count)
                // 加号让它仍按编号取，不去把全部图片行走一遍。
                let known = Set(try opened().query("SELECT id FROM entry WHERE +kind = \(HistoryKind.image.rawValue) AND id IN (\(batch.compactMap { $0.id.map(String.init) }.joined(separator: ", ")))") { $0.int(0) })
                for (name, id) in batch where id.map(known.contains) != true { try? FileManager.default.removeItem(at: place.appending(path: name)) }
                await faults.pause(.orphans)
                await Task.yield()
            }
        }
    }
    /// 旧版升上来的库改成能归还空间的格式，要整个重写一遍。重写时存储一直占着，所以要随时停得下来：停下就和没做过一样，下次再来。
    /// 空余磁盘不够另放一份、再经日志写回来，就不做。
    func rewrite(_ halt: Halt) throws(StoreError) {
        let database = try opened()
        guard try pragma("auto_vacuum") != 2, !halt.isSet, !isStopped else { return }
        let size = try pragma("page_count") * pragma("page_size")
        if let free = faults.freeSpace ?? blobs.freeSpace, free < size * 2 { return }
        try database.execute("PRAGMA auto_vacuum = INCREMENTAL")
        _ = try database.query("VACUUM", until: { [faults, stopping] in faults.whileRunning(); return halt.isSet || stopping.isSet || Task.isCancelled }) { _ in () }
        try checkpoint()
    }
}
