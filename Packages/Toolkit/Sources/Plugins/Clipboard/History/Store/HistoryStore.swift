import CoreGraphics
import Foundation
import Synchronization

/// 暂停、清除、关闭、删除时在主线程加一。入库提交前核对，变了就回滚，迟到的东西因此写不回来（HIS-08）。
final class Generation: Sendable {
    private let value = Mutex(0)
    var current: Int { value.withLock { $0 } }
    func advance() { value.withLock { $0 += 1 } }
}

/// 只给测试用：让开库、改名、提交失败，或停在提交前。
struct StoreFaults: Sendable {
    var open: @Sendable () throws(StoreError) -> Void = {}
    var rename: @Sendable () throws(StoreError) -> Void = {}
    var commit: @Sendable () throws(StoreError) -> Void = {}
    var beforeCommit: @Sendable () -> Void = {}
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
enum IngestOutcome: Equatable, Sendable {
    case stored(Int64)
    /// 不支持的内容。
    case skipped
    case refused(Quota.Refusal)
    /// 提交前代次变了。
    case superseded
}

/// 全部 SQLite 与文件操作，哈希、转码、缩略图也在这里，都不占主线程。
/// 每个方法里都没有等待点，因此一次入库不会和一次删除交错。
actor HistoryStore {
    private let folder: URL, blobs: Blobs, generation: Generation, faults: StoreFaults
    private var database: Database?
    private static let file = "history.sqlite"

    init(folder: URL, generation: Generation = Generation(), faults: StoreFaults = StoreFaults()) {
        self.folder = folder; self.generation = generation; self.faults = faults
        blobs = Blobs(folder)
    }
    /// 只看有没有留下库，不打开。
    static func exists(in folder: URL) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: file).path) }

    // MARK: 开与关

    func open() throws(StoreError) {
        if database != nil { return }
        try faults.open()
        try blobs.prepare()
        let place = folder.appending(path: Self.file)
        // 先按权限建好空文件，SQLite 给旁边两个文件用同样的权限。
        if !FileManager.default.fileExists(atPath: place.path) { FileManager.default.createFile(atPath: place.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        let database = try Database(place)
        try Schema.prepare(database)
        blobs.removeOrphans(keeping: Set(try database.query("SELECT id FROM entry") { $0.int(0) }))
        self.database = database
    }
    var isOpen: Bool { database != nil }
    func close() {
        try? checkpoint()
        database = nil
    }
    /// 关库，把整个目录删干净。库坏了也做得成。
    func wipe(reopening: Bool) throws(StoreError) {
        database = nil
        for item in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            do { try FileManager.default.removeItem(at: item) } catch { throw .failed }
        }
        if reopening { try open() }
    }
    private func opened() throws(StoreError) -> Database {
        guard let database else { throw .closed }
        return database
    }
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

    /// - Parameter generation: 看到这次复制时的代次。
    func ingest(_ draft: Draft, _ limits: Quota.Limits, now: Date, generation seen: Int) throws(StoreError) -> IngestOutcome {
        let database = try opened(), kind = Database.Value.int(draft.kind.rawValue), hash = Database.Value.blob(draft.hash)
        let old = try database.query("SELECT id, bytes, ext FROM entry WHERE kind = ? AND hash = ?", [kind, hash]) {
            (id: $0.int(0), bytes: Int($0.int(1)), ext: $0.text(2))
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
            if let old, blobs.original(old.id, old.ext ?? "") != nil { bytes = old.bytes; break }
            guard let ready = try blobs.stage(image) else { return .skipped }
            staged = ready
            title = "\(ready.width) × \(ready.height)"; bytes = ready.bytes
        }
        defer { if let staged { blobs.discard(staged) } }

        let removing: [Int64]
        switch Quota.plan(bytes: bytes, replacing: old?.id, among: try items(), limits, now: now) {
        case .refuse(let reason): return .refused(reason)
        case .store(let ids): removing = ids
        }
        var placed: Int64?
        do throws(StoreError) {
            let id = try transaction { database throws(StoreError) -> Int64 in
                for id in removing { try database.run("DELETE FROM entry WHERE id = ?", .int(id)) }
                let id: Int64
                if let old {
                    id = old.id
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
            removing.forEach(blobs.remove)
            return .stored(id)
        } catch {
            placed.map(blobs.remove)
            if error == .superseded { return .superseded }
            throw error
        }
    }

    // MARK: 查询

    /// - Parameter words: 折叠过的词，一行要全都含有。
    func rows(_ words: [String] = [], _ kind: HistoryKind? = nil, onlyFavorites: Bool = false, _ limits: Quota.Limits, now: Date) throws(StoreError) -> [HistoryRow] {
        var sql = "SELECT id, kind, title, copied_at, favorite, EXISTS(SELECT 1 FROM file WHERE entry_id = id AND position = 1) FROM entry WHERE (favorite = 1 OR copied_at >= ?)"
        var values = [Database.Value.real(now.addingTimeInterval(-limits.keep).timeIntervalSince1970)]
        if let kind { sql += " AND kind = ?"; values.append(.int(kind.rawValue)) }
        if onlyFavorites { sql += " AND favorite = 1" }
        for word in words { sql += " AND instr(search, ?) > 0"; values.append(.text(word)) }
        return try opened().query(sql + " ORDER BY copied_at DESC, id DESC", values) { row in
            HistoryRow(id: row.int(0), kind: HistoryKind(rawValue: row.int(1)) ?? .text, title: row.text(2) ?? "",
                       copiedAt: Date(timeIntervalSince1970: row.real(3)), isFavorite: row.int(4) != 0, isGroup: row.int(5) != 0)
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
    func summary(_ limits: Quota.Limits, now: Date) throws(StoreError) -> HistorySummary {
        try items().filter { !Quota.isExpired($0, limits, now: now) }.reduce(into: HistorySummary()) {
            $0.count += 1; $0.bytes += $1.bytes; $0.favorites += $1.isFavorite ? 1 : 0
        }
    }
    /// 最早到期的那一条何时到期。
    func nextExpiry(_ limits: Quota.Limits) throws(StoreError) -> Date? {
        try items().filter { !$0.isFavorite }.map(\.copiedAt).min()?.addingTimeInterval(limits.keep)
    }
    private func items() throws(StoreError) -> [Quota.Item] {
        try opened().query("SELECT id, bytes, copied_at, favorite FROM entry") {
            Quota.Item(id: $0.int(0), bytes: Int($0.int(1)), copiedAt: Date(timeIntervalSince1970: $0.real(2)), isFavorite: $0.int(3) != 0)
        }
    }

    // MARK: 修改

    /// 从历史里复制了它：只更新时间。
    func touch(_ id: Int64, now: Date) throws(StoreError) {
        try opened().run("UPDATE entry SET copied_at = ? WHERE id = ?", .real(now.timeIntervalSince1970), .int(id))
    }
    /// 取消收藏时已经过了保存时间的，从现在起重新算；否则按一下键它当场就没了，找不回来。
    func setFavorite(_ id: Int64, _ isFavorite: Bool, _ limits: Quota.Limits, now: Date) throws(StoreError) {
        let database = try opened()
        try database.run("UPDATE entry SET favorite = ? WHERE id = ?", .int(isFavorite ? 1 : 0), .int(id))
        if !isFavorite {
            try database.run("UPDATE entry SET copied_at = ? WHERE id = ? AND copied_at < ?", .real(now.timeIntervalSince1970), .int(id),
                             .real(now.addingTimeInterval(-limits.keep).timeIntervalSince1970))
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
    func clearUnfavorited() throws(StoreError) { try delete(try items().filter { !$0.isFavorite }.map(\.id)) }

    /// 按这组上限会删掉哪几条普通项；收藏是不是已经超过它。
    func impact(of limits: Quota.Limits, now: Date) throws(StoreError) -> (removed: Int, favoritesExceed: Bool) {
        let items = try items(), favorites = items.filter(\.isFavorite)
        return (Quota.excess(among: items, limits, now: now).count,
                favorites.count > limits.count || favorites.reduce(0) { $0 + $1.bytes } > limits.bytes)
    }
    /// 按新上限删：到期的，加上超出上限的普通项。
    @discardableResult func trim(_ limits: Quota.Limits, now: Date) throws(StoreError) -> Int {
        let ids = Quota.excess(among: try items(), limits, now: now)
        try delete(ids)
        return ids.count
    }
    /// 只清到期的。超出上限的留到下次入库时淘汰：收藏超额时取消一条收藏，它不能当场就没了。
    /// - Parameter batch: 每删这么多条查一次取消；维护时要能随时让开。
    @discardableResult func sweep(_ limits: Quota.Limits, now: Date, batch: Int = .max) throws(StoreError) -> Int {
        let ids = try items().filter { Quota.isExpired($0, limits, now: now) }.map(\.id)
        var done = 0
        while done < ids.count, batch == .max || !Task.isCancelled {
            let end = batch == .max ? ids.count : min(done + batch, ids.count)
            try delete(Array(ids[done..<end]))
            done = end
        }
        return done
    }
}
