@testable import ClipboardHistory
import Foundation
import Synchronization
import Testing

private let now = Date(timeIntervalSince1970: 1_798_000_000), day: TimeInterval = 86400
private let unlimited = Policy(keep: nil, count: nil, megabytes: nil)

/// 让出存储时插进来的一件事，只做一次。
private final class Cue: Sendable {
    private let body = Mutex<(@Sendable () async throws -> Void)?>(nil), failure = Mutex<(any Error)?>(nil)
    func next(_ work: @escaping @Sendable () async throws -> Void) { body.withLock { $0 = work } }
    func run() async {
        let work = body.withLock { body in defer { body = nil }; return body }
        do { try await work?() } catch { failure.withLock { $0 = error } }
    }
    /// 做过了，而且做成了。
    var isDone: Bool { body.withLock { $0 == nil } && failure.withLock { $0 == nil } }
}
/// 记下执行过的每一句。
private final class Log: Sendable {
    private let lines = Mutex<[String]>([])
    var all: [String] { lines.withLock { $0 } }
    func add(_ sql: String) { lines.withLock { $0.append(sql) } }
    func clear() { lines.withLock { $0 = [] } }
    /// 每个事务各删了几条。
    var batches: [Int] { all.filter { $0.hasPrefix("DELETE FROM entry WHERE id IN") }.map { $0.split(separator: ",").count } }
}

/// 几千条以上时的删除、整理与分页。
@Suite final class 规模 {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "HistoryStore-\(UUID().uuidString)")
    private let cue = Cue(), log = Log()
    deinit { try? FileManager.default.removeItem(at: folder) }

    private var file: URL { folder.appending(path: "history.sqlite") }
    private func raw(_ sql: String) throws -> [Int64] { try Database(file).query(sql) { $0.int(0) } }
    private func list(_ name: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: name).path)) ?? []).sorted() }
    private func size(_ suffix: String = "") throws -> Int { try FileManager.default.attributesOfItem(atPath: file.path + suffix)[.size] as? Int ?? 0 }
    /// 编号从 1 起，越小越旧，相隔一分钟，最新的在 `daysAgo` 天前。
    private func fill(_ count: Int, daysAgo: Double = 0, kind: HistoryKind = .text, body: Int = 100) throws {
        try Database(file).execute("""
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < \(count))
            INSERT INTO entry(kind, hash, title, search, body, bytes, copied_at, created_at, ext)
            SELECT \(kind.rawValue), randomblob(32), '第' || i || '条', '内容' || i || '号' || hex(zeroblob(\(body / 2))), '内容', 10,
              \(now.timeIntervalSince1970 - daysAgo * day) - (\(count) - i) * 60.5, 0, 'png' FROM n
            """)
    }
    /// 有这些记录、按这份策略开着的存储。开库之后让出时先叫 `cue`。
    private func store(_ count: Int, _ policy: Policy = unlimited, daysAgo: Double = 0, kind: HistoryKind = .text, body: Int = 100, _ edit: (inout StoreFaults) -> Void = { _ in }) async throws -> HistoryStore {
        let empty = HistoryStore(folder: folder)
        try await empty.open(policy)
        await empty.close()
        try fill(count, daysAgo: daysAgo, kind: kind, body: body)
        var faults = StoreFaults(pause: { [cue] in if $0 != .reclaim { await cue.run() } }, log: { [log] in log.add($0) })
        edit(&faults)
        let store = HistoryStore(folder: folder, faults: faults)
        try await store.open()
        return store
    }
    private func count(_ store: HistoryStore) async throws -> Int { try await store.summary(now: now).count }
    private static func text(_ text: String) -> Draft { .text(text, rich: [:]) }

    // MARK: 分批删，途中插进别的

    @Test(arguments: ["到期", "超额", "清普通项"]) func 途中复制的收藏的都留下_一批不超过五百条(how: String) async throws {
        let store = try await store(1600, daysAgo: how == "到期" ? 40 : 0)
        cue.next {
            for id in [Int64(1000), 1100] { try await store.setFavorite(id, true, now: now) }
            #expect(try await store.ingest(Self.text("途中复制的"), now: now, generation: 0) == .stored(1601))
        }
        switch how {
        case "清普通项": try await store.clearUnfavorited()
        case "到期":
            try await store.adopt(Policy(keep: 30, count: nil, megabytes: nil), now: now)
            // 途中那次复制自己也顺带删了一批。
            #expect(try await store.sweep(now: now) == 1098)
        default:
            try await store.adopt(Policy(keep: nil, count: 100, megabytes: nil), now: now)
            // 收藏的两条占着名额。
            #expect(try await store.sweep(now: now) == 1001)
        }
        #expect(cue.isDone && log.batches.count >= 4 && log.batches.max() == 500)
        let kept = try await store.rows(now: now)
        #expect(kept.first?.title == "途中复制的" && kept.filter(\.isFavorite).map(\.id) == [1100, 1000] && kept.count == (how == "超额" ? 100 : 3))
        #expect(try raw("SELECT unfinished FROM policy") == [0])
    }
    /// 新库的编号从头来，旧名单上的编号正好是新记录的。
    @Test(arguments: [false, true]) func 途中整个清空_之后新存的一条不少(isClearing: Bool) async throws {
        let store = try await store(1600), policy = Policy(keep: nil, count: 100, megabytes: nil)
        try await store.adopt(policy, now: now)
        cue.next {
            try await store.wipe(reopening: policy)
            for index in 0..<3 { _ = try await store.ingest(Self.text("清空之后\(index)"), now: now + Double(index), generation: 0) }
        }
        if isClearing { try await store.clearUnfavorited() } else { #expect(try await store.sweep(now: now) == 500) }
        #expect(cue.isDone)
        #expect(try await store.rows(now: now).map(\.id) == [3, 2, 1])
    }
    @Test func 途中又复制过或取消收藏的_不被清普通项带走() async throws {
        let store = try await store(1600)
        try await store.setFavorite(1500, true, now: now)
        cue.next { try await store.touch(1400, now: now + 1); try await store.setFavorite(1500, false, now: now) }
        try await store.clearUnfavorited()
        #expect(try await store.rows(now: now).map(\.id) == [1400, 1500])
    }
    @Test(arguments: [false, true]) func 途中关库_已删的算数_其余完整_再开接着删(isStopping: Bool) async throws {
        let store = try await store(1600)
        try await store.adopt(Policy(keep: nil, count: 100, megabytes: nil), now: now)
        if isStopping {
            // 停用：做完手上这一批就停。
            cue.next { store.stopping.set() }
            #expect(try await store.sweep(now: now) == 500)
            #expect(try size("-wal") == 0)
            await store.close()
        } else {
            cue.next { await store.close() }
            await #expect(throws: StoreError.closed) { try await store.sweep(now: now) }
        }
        #expect(try raw("SELECT count(*) FROM entry") == [1100] && raw("SELECT unfinished FROM policy") == [1])
        #expect(try Database(file).query("PRAGMA integrity_check") { $0.text(0) } == ["ok"])
        let again = HistoryStore(folder: folder)
        try await again.open()
        #expect(try await again.sweep(now: now) == 1000)
        #expect(try await count(again) == 100 && raw("SELECT unfinished FROM policy") == [0])
        #expect(try await again.rows(now: now).last?.id == 1501)
    }
    /// 停用不能等它删完几万条；只是任务被取消就照样删完，没有记号可以接着删。
    @Test(arguments: ["停用", "关库", "取消"]) func 清普通项途中停下_已删的算数_其余完整(how: String) async throws {
        let store = try await store(1600)
        cue.next {
            switch how {
            case "停用": store.stopping.set()
            case "关库": await store.close()
            default: withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        let clearing = Task { try await store.clearUnfavorited() }
        if how == "关库" { await #expect(throws: StoreError.closed) { try await clearing.value } } else { try await clearing.value }
        #expect(try cue.isDone && raw("SELECT count(*) FROM entry") == [how == "取消" ? 0 : 1100])
        #expect(try size("-wal") == 0 && Database(file).query("PRAGMA integrity_check") { $0.text(0) } == ["ok"])
    }
    @Test func 途中改松了就不再删() async throws {
        let store = try await store(1600)
        try await store.adopt(Policy(keep: nil, count: 100, megabytes: nil), now: now)
        cue.next { try await store.adopt(Policy(keep: nil, count: 5000, megabytes: nil), now: now) }
        #expect(try await store.sweep(now: now) == 500)
        #expect(try await count(store) == 1100 && raw("SELECT unfinished FROM policy") == [0])
    }
    /// 删到一半出错，删掉的也不留在日志里。
    @Test func 途中删不动了_截断日志再报错() async throws {
        let store = try await store(1600, Policy(keep: 30, count: nil, megabytes: nil), daysAgo: 40), file = file
        cue.next { try Database(file).execute("CREATE TRIGGER jam BEFORE DELETE ON entry BEGIN SELECT RAISE(ABORT, 'x'); END") }
        await #expect(throws: StoreError.failed) { try await store.sweep(now: now) }
        #expect(try size("-wal") == 0 && raw("SELECT count(*) FROM entry") == [1100])
    }
    @Test func 图片与缩略图随各批一起删_不该删的还在() async throws {
        let store = try await store(1100, Policy(keep: 30, count: nil, megabytes: nil), daysAgo: 40, kind: .image)
        for id in 1...1100 { for name in ["blobs/\(id).png", "thumbs/\(id).jpg"] { try Data().write(to: folder.appending(path: name)) } }
        try await store.setFavorite(7, true, now: now)
        let folder = folder
        cue.next {
            // 第一批提交之后，它的文件已经没了，后面的还在。
            let left = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "blobs").path).count
            #expect(left == 600)
        }
        #expect(try await store.sweep(now: now) == 1099)
        #expect(cue.isDone && list("blobs") == ["7.png"] && list("thumbs") == ["7.jpg"])
    }

    // MARK: 没删完的记号

    @Test func 改紧途中复制_一个事务最多删五百条_先存下再接着删() async throws {
        let store = try await store(2100)
        try await store.adopt(Policy(keep: nil, count: 100, megabytes: nil), now: now)
        log.clear()
        #expect(try await store.ingest(Self.text("改紧之后"), now: now, generation: 0) == .stored(2101))
        #expect(log.batches == [500])
        #expect(try await count(store) == 1601)
        #expect(try await store.needsSweep)
        // 正在接着删的时候不用再叫一次。
        cue.next { let needs = try await store.needsSweep; #expect(!needs) }
        #expect(try await store.sweep(now: now) == 1501)
        #expect(cue.isDone && log.batches.max() == 500)
        #expect(try await store.needsSweep == false)
        #expect(try await store.rows(now: now).first?.title == "改紧之后")
        #expect(try await count(store) == 100)
    }
    @Test func 到期的多于一批时复制_也只带走一批() async throws {
        let store = try await store(1200, Policy(keep: 30, count: 100, megabytes: nil), daysAgo: 40)
        #expect(try await store.ingest(Self.text("新的"), now: now, generation: 0) == .stored(1201))
        #expect(try log.batches == [500] && raw("SELECT count(*) FROM entry") == [701])
        #expect(try await store.rows(now: now).map(\.title) == ["新的"])
    }
    /// 上限以内、或普通项一条不剩，都算删完。之后取消一条收藏，它不能当场没了。
    @Test func 收藏已超过新上限_删完再取消收藏_维护不删() async throws {
        let store = try await store(120)
        for id in Int64(1)...110 { try await store.setFavorite(id, true, now: now) }
        try await store.adopt(Policy(keep: nil, count: 100, megabytes: nil), now: now)
        #expect(try raw("SELECT unfinished FROM policy") == [1])
        #expect(try await store.sweep(now: now) == 10)
        #expect(try raw("SELECT unfinished FROM policy") == [0])
        for id in Int64(1)...20 { try await store.setFavorite(id, false, now: now) }
        #expect(try await store.sweep(now: now) == 0)
        #expect(try await count(store) == 110)
    }
    /// 还没轮到删，剩下的普通项就全被收藏或删掉了：记号留着，取消收藏时先清掉。
    @Test func 记号还在时取消收藏_已经没有要删的就不删它() async throws {
        let store = try await store(102)
        for id in Int64(1)...101 { try await store.setFavorite(id, true, now: now) }
        try await store.adopt(Policy(keep: nil, count: 100, megabytes: nil), now: now)
        try await store.setFavorite(102, true, now: now)
        #expect(try raw("SELECT unfinished FROM policy") == [1])
        try await store.setFavorite(1, false, now: now)
        #expect(try await store.sweep(now: now) == 0)
        #expect(try await count(store) == 102)
    }
    /// 别的上限早就超了（取消过收藏），改松不能反而把它们删掉。
    @Test func 改松时_原来没有记号的不新记_一条不少() async throws {
        let store = try await store(150, Policy(keep: 7, count: 100, megabytes: 200))
        #expect(try await store.adopt(Policy(keep: nil, count: 100, megabytes: 200), now: now) == 0)
        #expect(try raw("SELECT unfinished FROM policy") == [0])
        #expect(try await store.sweep(now: now) == 0)
        #expect(try await count(store) == 150)
        // 有一项紧了就照紧的算。
        #expect(try await store.adopt(Policy(keep: nil, count: 500, megabytes: 100), now: now) == 0)
        #expect(try await store.adopt(Policy(keep: nil, count: 100, megabytes: nil), now: now) == 50)
        #expect(try raw("SELECT unfinished FROM policy") == [1])
    }
    @Test func 没删完时改松_还超的接着删完() async throws {
        let store = try await store(2100)
        #expect(try await store.adopt(Policy(keep: nil, count: 100, megabytes: nil), now: now) == 2000)
        #expect(try await store.adopt(Policy(keep: nil, count: 1000, megabytes: nil), now: now) == 1100)
        #expect(try await store.sweep(now: now) == 1100)
        #expect(try await count(store) == 1000 && raw("SELECT unfinished FROM policy") == [0])
    }
    @Test func 有一项变紧才算改紧() {
        let old = Policy(keep: 30, count: 500, megabytes: nil)
        var mixed = old
        mixed.keepAll(nil); mixed[.image] = 7
        #expect([Policy(keep: 7, count: 500, megabytes: nil), Policy(keep: 30, count: 100, megabytes: nil), Policy(keep: 30, count: 500, megabytes: 20480), mixed].allSatisfy { $0.isTighter(than: old) })
        #expect([old, Policy(keep: 90, count: 500, megabytes: nil), Policy(keep: nil, count: nil, megabytes: nil), Policy(keep: 30, count: 1000, megabytes: nil)].allSatisfy { !$0.isTighter(than: old) })
    }

    // MARK: 归还空间

    @Test func 删完库文件变小_日志截断() async throws {
        let store = try await store(3000, body: 4000), before = try size()
        try await store.adopt(Policy(keep: nil, count: 100, megabytes: nil), now: now)
        try await store.sweep(now: now)
        #expect(try size() < before / 5 && size("-wal") == 0 && raw("PRAGMA freelist_count") == [0])
        #expect(log.all.filter { $0.hasPrefix("PRAGMA incremental_vacuum") }.count > 1)
    }
    @Test func 归还空页途中复制_不耽误() async throws {
        let isReclaiming = Cue(), store = try await store(3000, body: 4000) { $0.pause = { if $0 == .reclaim { await isReclaiming.run() } } }
        try await store.adopt(Policy(keep: nil, count: 100, megabytes: nil), now: now)
        isReclaiming.next { _ = try await store.ingest(Self.text("途中复制的"), now: now, generation: 0) }
        try await store.sweep(now: now)
        #expect(isReclaiming.isDone && log.batches.last == 1)
        #expect(try await store.rows(now: now).first?.title == "途中复制的")
        #expect(try Database(file).query("PRAGMA integrity_check") { $0.text(0) } == ["ok"])
    }
    @Test(arguments: ["复制", "清空", "关库"]) func 核对图片文件途中插进别的_有主的不删(how: String) async throws {
        let store = try await store(1), folder = folder, image = Draft.image(PasteboardImage(type: "public.png", data: Sample.png()))
        #expect(try await store.ingest(image, now: now, generation: 0) == .stored(2))
        // 编号 3 起都没有主；途中新存的那张正好叫 3，或清空之后叫 1。
        for id in 3...1300 { try Data("旧".utf8).write(to: folder.appending(path: "blobs/\(id).png")) }
        cue.next {
            switch how {
            case "复制": break
            case "清空": try await store.wipe(reopening: unlimited)
            default: await store.close(); return
            }
            _ = try await store.ingest(.image(PasteboardImage(type: "public.png", data: Sample.png(shade: 1))), now: now, generation: 0)
        }
        if how == "关库" {
            await #expect(throws: StoreError.closed) { try await store.removeOrphans() }
            #expect(list("blobs").contains("2.png") && list("thumbs") == ["2.jpg"])
            return
        }
        try await store.removeOrphans()
        let ids = how == "复制" ? [2, 3] : [1]
        #expect(cue.isDone && list("blobs") == ids.map { "\($0).png" })
        #expect(list("thumbs") == ids.map { "\($0).jpg" })
        #expect(try Data(contentsOf: folder.appending(path: "blobs/\(ids.last!).png")) == Sample.png(shade: 1))
    }

    /// 图片就位了还没提交就断电：库里没有这一行，编号也没用掉。先开始记录、后核对，这个编号会先给了别的内容。
    @Test func 没提交的图片留下文件_编号被文字用了也清掉() async throws {
        let store = try await store(1), image = Draft.image(PasteboardImage(type: "public.png", data: Sample.png()))
        for name in ["blobs/2.png", "thumbs/2.jpg", "blobs/3.png"] { try Data("旧".utf8).write(to: folder.appending(path: name)) }
        #expect(try await store.ingest(Self.text("先复制的"), now: now, generation: 0) == .stored(2))
        #expect(try await store.ingest(image, now: now, generation: 0) == .stored(3))
        try await store.removeOrphans()
        #expect(list("blobs") == ["3.png"] && list("thumbs") == ["3.jpg"])
        #expect(try Data(contentsOf: folder.appending(path: "blobs/3.png")) == Sample.png())
        #expect(try await store.rows(now: now).map(\.id) == [3, 2, 1])
    }

    // MARK: 整库重写

    /// 旧版升上来的库，删过一些，还不能归还空间。
    private func old(_ faults: StoreFaults = StoreFaults()) async throws -> HistoryStore {
        _ = try OldStore(in: folder)
        try fill(3000, body: 2000)
        let store = HistoryStore(folder: folder, faults: faults)
        try await store.open(unlimited)
        return store
    }
    private func dump() throws -> [String] { try Database(file).query("SELECT id || quote(hash) || title || search || body || copied_at || favorite FROM entry ORDER BY id") { $0.text(0) ?? "" } }

    @Test func 整库重写之后删了就变小_记录逐条不变() async throws {
        let store = try await old(), before = try dump()
        #expect(try raw("PRAGMA auto_vacuum") == [0])
        try await store.rewrite(Halt())
        #expect(try raw("PRAGMA auto_vacuum") == [2] && raw("PRAGMA user_version") == [2] && dump() == before && size("-wal") == 0)
        let size = try size()
        try await store.clearUnfavorited()
        #expect(try self.size() < size / 5)
        #expect(try await store.ingest(Self.text("新的"), now: now, generation: 0) == .stored(3001))
    }
    @Test(arguments: ["叫停", "停用", "取消"]) func 整库重写被打断_数据完整_下次重写成功(how: String) async throws {
        let looks = Mutex(0), halt = Halt(), holder = Mutex<HistoryStore?>(nil)
        let store = try await old(StoreFaults(whileRunning: {
            // 已经写了一阵才停。
            guard looks.withLock({ $0 += 1; return $0 == 20 }) else { return }
            switch how {
            case "叫停": halt.set()
            case "停用": holder.withLock { $0?.stopping.set() }
            default: withUnsafeCurrentTask { $0?.cancel() }
            }
        }))
        holder.withLock { $0 = store }
        let before = try dump(), rewriting = Task { try await store.rewrite(halt) }
        await #expect(throws: StoreError.interrupted) { try await rewriting.value }
        #expect(looks.withLock { $0 } == 20)
        // 被打断的那个存储照样能用。
        #expect(try await store.ingest(Self.text("打断之后"), now: now, generation: 0) == .stored(3001))
        await store.close()
        #expect(try Database(file).query("PRAGMA integrity_check") { $0.text(0) } == ["ok"])
        #expect(try raw("PRAGMA auto_vacuum") == [0])
        #expect(try Array(dump().dropLast()) == before)
        let again = HistoryStore(folder: folder)
        try await again.open()
        try await again.rewrite(Halt())
        #expect(try raw("PRAGMA auto_vacuum") == [2])
        #expect(try Array(dump().dropLast()) == before)
    }
    @Test func 磁盘放不下两份就不重写() async throws {
        let log = log, bytes = 1 << 20, store = try await old(StoreFaults(freeSpace: bytes, log: { log.add($0) }))
        #expect(try size() + size("-wal") > bytes)
        try await store.rewrite(Halt())
        #expect(try raw("PRAGMA auto_vacuum") == [0] && !log.all.contains("VACUUM"))
        #expect(try await count(store) == 3000)
    }

    // MARK: 磁盘写满时只删未收藏的

    /// 有的图片，有的文字，各有一条收藏；图片都有文件。`free` 个文件没了才写得下。
    private func full(_ free: Int, texts: Int, images: Int, error: StoreError = .full) async throws -> HistoryStore {
        let folder = folder, log = log, total = images
        let store = try await store(texts + images) {
            $0.commit = { () throws(StoreError) in
                let left = (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "blobs").path).count) ?? 0
                if total - left < free { throw error }
            }
            $0.log = { log.add($0) }
        }
        try Database(file).execute("UPDATE entry SET kind = 3 WHERE id > \(texts); UPDATE entry SET favorite = 1 WHERE id IN (1, \(texts + 1))")
        for id in texts + 1..<texts + images + 1 { for name in ["blobs/\(id).png", "thumbs/\(id).jpg"] { try Data().write(to: folder.appending(path: name)) } }
        return store
    }
    /// 文字比图片多、也比图片旧：照样先从图片腾地方。
    @Test func 写满时只删未收藏的_先删图片的文件_收藏的一个不动() async throws {
        let store = try await full(400, texts: 1200, images: 700)
        try await store.clearUnfavorited()
        #expect(try raw("SELECT id FROM entry ORDER BY id") == [1, 1201] && list("blobs") == ["1201.png"] && list("thumbs") == ["1201.jpg"])
        #expect(log.batches.max() == 500)
    }
    @Test(arguments: ["全是文字", "腾出来还不够"]) func 写满时只删未收藏的_腾不出地方_报磁盘已满_一条不少(how: String) async throws {
        let images = how == "全是文字" ? 1 : 20, store = try await full(.max, texts: 600, images: images)
        await #expect(throws: StoreError.full) { try await store.clearUnfavorited() }
        #expect(try raw("SELECT count(*) FROM entry") == [Int64(600 + images)] && list("blobs").contains("601.png") && list("thumbs").contains("601.jpg"))
    }
    /// 别的原因没删成时，行还在，文件不能先没了。
    @Test func 不是写满就不先删文件() async throws {
        let store = try await full(.max, texts: 1, images: 20, error: .failed)
        await #expect(throws: StoreError.failed) { try await store.clearUnfavorited() }
        #expect(try raw("SELECT count(*) FROM entry") == [21] && list("blobs").count == 20 && list("thumbs").count == 20)
    }
    /// 删光之后没能重新建好：不算没删成，建到一半的也不留。
    @Test(arguments: [false, true]) func 全部删除后建不成新库_说出原因_目录是空的(isMidway: Bool) async throws {
        let isFull = Mutex(false), fail: @Sendable () throws(StoreError) -> Void = { () throws(StoreError) in if isFull.withLock({ $0 }) { throw .full } }
        let store = try await store(3) { if isMidway { $0.upgrade = { _ throws(StoreError) in try fail() } } else { $0.open = fail } }
        isFull.withLock { $0 = true }
        #expect(try await store.wipe(reopening: unlimited) == .full)
        #expect(list("") == [])
        isFull.withLock { $0 = false }
        #expect(try await store.open(unlimited) == unlimited)
        #expect(try await count(store) == 0)
    }

    // MARK: 查找前顺着读库文件

    /// 库有十几兆，分几块读；`act` 在读每一块之前叫。
    private func large(trial: Duration = .zero, _ act: @escaping @Sendable (Int64) throws(StoreError) -> Void) async throws -> HistoryStore { try await store(3000, body: 5000) { $0.preread = act; $0.trial = trial } }
    private static let block = Int64(HistoryStore.block)

    @Test func 带搜索词才顺着读_从头读到尾_只读一遍() async throws {
        let places = Mutex<[Int64]>([]), store = try await large { place in places.withLock { $0.append(place) } }, preread = Preread()
        _ = try await store.rows(now: now, atMost: 200, preread: preread)
        #expect(places.withLock { $0 } == [])
        #expect(try await store.rows(["内容7号"], now: now, atMost: 200, preread: preread).map(\.id) == [7])
        let size = try Int64(size()), expected = Array(stride(from: 0, through: size, by: HistoryStore.block))
        #expect(places.withLock { $0 } == expected && expected.count >= 4, "\(size)")
        _ = try await store.rows(["内容8号"], now: now, atMost: 200, preread: preread)
        #expect(places.withLock { $0.count } == expected.count)
        // 没给的（不是面板来的）不读。
        _ = try await store.rows(["内容8号"], now: now, atMost: 200)
        #expect(places.withLock { $0.count } == expected.count)
    }
    /// 常见的词马上就凑够一页，为它读一遍整个库反而慢。
    @Test func 照常找得完就不读_先找的时候叫停也不读() async throws {
        let places = Mutex<[Int64]>([]), looks = Mutex(0), halt = Halt(), preread = Preread()
        let store = try await store(3000, body: 5000) {
            $0.trial = .seconds(600)
            $0.preread = { place in places.withLock { $0.append(place) } }
            $0.whileRunning = { if looks.withLock({ $0 += 1; return $0 }) == 2 { halt.set() } }
        }
        await #expect(throws: StoreError.interrupted) { try await store.rows(["没有的"], now: now, atMost: 200, halt: halt, preread: preread) }
        #expect(try await store.rows(["内容"], now: now, atMost: 200, preread: preread).count == 200)
        #expect(try await store.rows(["内容7号"], now: now, atMost: 200, halt: Halt(), preread: preread).map(\.id) == [7])
        #expect(places.withLock { $0 } == [] && preread.next == 0)
        #expect(StoreFaults().trial == .milliseconds(25))
    }
    @Test func 读到一半叫停_马上停_下一次从那里接着读() async throws {
        let places = Mutex<[Int64]>([]), halt = Halt(), store = try await large { place in places.withLock { $0.append(place) }; if place == Self.block { halt.set() } }, preread = Preread()
        log.clear()
        await #expect(throws: StoreError.interrupted) { try await store.rows(["内容7号"], now: now, atMost: 200, halt: halt, preread: preread) }
        #expect(places.withLock { $0 } == [0, Self.block] && log.all.isEmpty)       // 没有接着去查
        #expect(try await store.rows(["内容7号"], now: now, atMost: 200, halt: Halt(), preread: preread).map(\.id) == [7])
        #expect(places.withLock { Array($0.prefix(3)) } == [0, Self.block, Self.block * 2])
    }
    @Test func 读不成就照常查_也不再读() async throws {
        let places = Mutex<[Int64]>([]), store = try await large { place throws(StoreError) in places.withLock { $0.append(place) }; if place == Self.block { throw .failed } }, preread = Preread()
        for _ in 0..<2 { #expect(try await store.rows(["内容7号"], now: now, atMost: 200, halt: Halt(), preread: preread).map(\.id) == [7]) }
        #expect(places.withLock { $0 } == [0, Self.block])
    }

    // MARK: 分页

    /// 一页一页取到底。
    private func pages(_ store: HistoryStore, _ size: Int, _ words: [String] = [], _ kind: HistoryKind? = nil, favorites: Bool = false, between: (Int) async throws -> Void = { _ in }) async throws -> [[Int64]] {
        var pages: [[Int64]] = [], last: HistoryRow?
        while true {
            let page = try await store.rows(words, kind, onlyFavorites: favorites, now: now, after: last, atMost: size)
            if page.isEmpty { return pages }
            pages.append(page.map(\.id)); last = page.last
            try await between(pages.count)
        }
    }
    @Test func 接着取时插进新记录_不重复也不漏() async throws {
        let store = try await store(1000)
        let found = try await pages(store, 200) { page in
            _ = try await store.ingest(Self.text("第\(page)页之后"), now: now + Double(page), generation: 0)
            if page == 2 { try await store.delete([700, 300]) }      // 一条已经取过，一条还没有
        }
        #expect(found.map(\.count) == [200, 200, 200, 200, 199])
        let expected = (Int64(1)...1000).reversed().filter { $0 != 300 }, all = found.flatMap { $0 }
        #expect(all == expected)
    }
    @Test func 同一刻复制的跨页_各种筛选都与一次取全一样() async throws {
        let store = try await store(300)
        try Database(file).execute("UPDATE entry SET copied_at = \(now.timeIntervalSince1970 - 100.25) WHERE id > 90; UPDATE entry SET kind = 2 WHERE id % 3 = 0; UPDATE entry SET favorite = 1 WHERE id % 5 = 0")
        let everything = try await store.rows(now: now)
        for (words, kind, favorites) in [([], nil, false), ([], .url, false), (["1"], .url, false), ([], nil, true), ([], .text, true), (["1"], nil, false), (["1", "2"], .url, true)] as [([String], HistoryKind?, Bool)] {
            let all = try await store.rows(words, kind, onlyFavorites: favorites, now: now), found = try await pages(store, 7, words, kind, favorites: favorites)
            #expect(found.flatMap { $0 } == all.map(\.id) && all.count > 1, "\(words) \(favorites)")
            #expect(words.isEmpty ? all == everything.filter { (kind == nil || $0.kind == kind) && (!favorites || $0.isFavorite) }
                : all.allSatisfy { (kind == nil || $0.kind == kind) && (!favorites || $0.isFavorite) })
            #expect(all.map(\.id) == all.sorted { ($0.copiedAt, $0.id) > ($1.copiedAt, $1.id) }.map(\.id))
        }
    }
    @Test func 按类型到期还没清的_列表搜索统计都没有() async throws {
        var policy = unlimited
        policy[.url] = 30
        let store = try await store(10, policy, daysAgo: 40)
        try Database(file).execute("UPDATE entry SET kind = 2 WHERE id <= 4; UPDATE entry SET favorite = 1 WHERE id = 1")
        #expect(try await store.rows(now: now).map(\.id) == [10, 9, 8, 7, 6, 5, 1])
        #expect(try await store.rows(["内容"], .url, now: now).map(\.id) == [1])
        #expect(try await store.summary(now: now) == HistorySummary(count: 7, bytes: 70, favorites: 1))
        #expect(try raw("SELECT count(*) FROM entry") == [10])
    }

    // MARK: 十万条

    /// U07。看查询计划，不看耗时。
    @Test func 十万条时入库统计清理都不扫全表_查询能打断() async throws {
        let stop = Stop(), looks = Mutex(0), isWatched = Mutex(false)
        let store = try await store(100_000, Policy(keep: 90, count: 100, megabytes: nil), body: 40) {
            $0.whileRunning = { if isWatched.withLock({ $0 }), looks.withLock({ $0 += 1; return $0 == 5 }) { stop.wait() } }
        }
        try Database(file).execute("UPDATE entry SET kind = 1 + id % 4; UPDATE entry SET favorite = 1 WHERE id % 5000 = 0")
        log.clear()
        #expect(try await store.ingest(Self.text("新的"), now: now, generation: 0) == .stored(100_001))
        _ = try await store.ingest(Self.text("新的"), now: now + 1, generation: 0)
        _ = try await store.needsSweep
        _ = try await store.nextExpiry()
        _ = try await store.summary(now: now)
        let plan = Set(log.all.filter { ["SELECT", "UPDATE", "DELETE"].contains($0.prefix(6)) }), database = try Database(file)
        #expect(plan.count > 5 && plan.contains { $0.hasPrefix("DELETE") } && plan.contains { $0.contains("sum(bytes)") })
        for sql in plan {
            let steps = try database.query("EXPLAIN QUERY PLAN " + sql) { $0.text(3) ?? "" }
            #expect(!steps.contains { $0.hasPrefix("SCAN entry") }, "\(sql.prefix(120)) \(steps)")
            if sql.contains("bytes") && sql.hasPrefix("SELECT") && !sql.contains("hash") { #expect(steps.contains { $0.contains("COVERING INDEX entry_usage") }, "\(sql) \(steps)") }
        }
        // 挑类型、只看收藏时，不足一页也不看别的类型：顺着汇总索引取，不顺着时间把全表看完。
        log.clear()
        let last = try #require(try await store.rows(now: now, atMost: 1).last)
        for (kind, favorites) in [(HistoryKind.image, false), (.image, true), (nil, true)] as [(HistoryKind?, Bool)] {
            for last in [nil, last] { _ = try await store.rows([], kind, onlyFavorites: favorites, now: now, after: last, atMost: 200) }
        }
        #expect(log.all.count == 7)
        for sql in log.all.dropFirst() {
            let steps = try database.query("EXPLAIN QUERY PLAN " + sql) { $0.text(3) ?? "" }.filter { $0.contains(" entry ") }
            #expect(!steps.isEmpty && steps.allSatisfy { $0.hasPrefix("SEARCH entry USING INDEX entry_usage (kind=? AND favorite=? AND copied_at>?") }, "\(steps)")
        }
        // 核对图片文件按编号取，不把全部图片行走一遍。
        log.clear()
        try Data("图".utf8).write(to: folder.appending(path: "blobs/999999.png"))
        try await store.removeOrphans()
        let check = try #require(log.all.first { $0.contains("id IN") })
        #expect(try database.query("EXPLAIN QUERY PLAN " + check) { $0.text(3) ?? "" }.allSatisfy { $0.contains("INTEGER PRIMARY KEY") })
        // 找不到的词要看完全部，看到一半换了词。
        isWatched.withLock { $0 = true }
        let halt = Halt(), searching = Task { try await store.rows(["没有这个词"], now: now, atMost: 200, halt: halt) }
        for _ in 0..<10_000 where !stop.hasArrived { try await Task.sleep(for: .milliseconds(1)) }
        #expect(stop.hasArrived)
        let copying = Task { try await store.ingest(Self.text("搜索时复制的"), now: now + 2, generation: 0) }
        halt.set()
        stop.open()
        await #expect(throws: StoreError.interrupted) { try await searching.value }
        #expect(try await copying.value == .stored(100_002))
        #expect(looks.withLock { $0 } == 5)
        // 叫晚了也伤不到别的。
        halt.set()
        #expect(try await store.rows(["搜索时"], now: now, atMost: 200, halt: Halt()).map(\.title) == ["搜索时复制的"])
    }
}
