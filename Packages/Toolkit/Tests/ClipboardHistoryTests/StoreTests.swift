@testable import ClipboardHistory
import Foundation
import Synchronization
import Testing

private let now = Date(timeIntervalSince1970: 1_798_000_000), day: TimeInterval = 86400, mib = 1 << 20

@Suite struct 配额 {
    private let limits = HistorySettings().limits
    private func item(_ id: Int64, _ bytes: Int, daysAgo: Double = 0, favorite: Bool = false, kind: HistoryKind = .text) -> Quota.Item {
        Quota.Item(id: id, kind: kind, bytes: bytes, copiedAt: now - daysAgo * day, isFavorite: favorite)
    }
    private enum Plan: Equatable { case store(removing: [Int64]), refuse(Quota.Refusal) }
    private func totals(_ items: [Quota.Item], _ limits: Quota.Limits) -> Quota.Totals {
        items.filter { !Quota.isExpired($0, limits, now: now) }.reduce(into: Quota.Totals()) {
            let place = $1.isFavorite ? \Quota.Totals.favorites : \.plain
            $0[keyPath: place].count += 1; $0[keyPath: place].bytes += $1.bytes
        }
    }
    /// 像存储那样先看汇总，超了再取最旧的。
    private func plan(bytes: Int, replacing duplicate: Int64? = nil, among items: [Quota.Item], _ limits: Quota.Limits) -> Plan {
        let old = items.first { $0.id == duplicate }, others = items.filter { $0.id != duplicate }, rest = totals(items, limits).excluding(old, limits, now: now)
        #expect(rest == totals(others, limits))
        if let reason = Quota.refusal(bytes: bytes, replacing: old, rest, limits) { return .refuse(reason) }
        return .store(removing: excess(among: others, limits, reserving: Quota.Sum(count: 1, bytes: bytes)))
    }
    private func excess(among items: [Quota.Item], _ limits: Quota.Limits, reserving extra: Quota.Sum = Quota.Sum()) -> [Int64] {
        let kept = items.filter { !Quota.isExpired($0, limits, now: now) }
        let found = Quota.excess(totals(items, limits), limits, reserving: extra) { kept.filter { !$0.isFavorite }.sorted { ($0.copiedAt, $0.id) < ($1.copiedAt, $1.id) } }
        #expect(found.isDone)
        return items.filter { Quota.isExpired($0, limits, now: now) }.map(\.id) + found.items.map(\.id)
    }

    @Test func 默认档位() { #expect(limits == Quota.Limits(keep: 7 * day, count: 500, bytes: 200 * mib)) }
    @Test func 收藏占着就不存_原记录一条不动_A31() {
        let items = [item(1, 190 * mib, favorite: true), item(2, 5 * mib)]
        #expect(plan(bytes: 15 * mib, among: items, limits) == .refuse(.favoritesFillBytes))
        // 正好放得下时淘汰普通的那条。
        #expect(plan(bytes: 10 * mib, among: items, limits) == .store(removing: [2]))
        #expect(plan(bytes: 5 * mib, among: items, limits) == .store(removing: []))
    }
    @Test func 太大与条数占满说得出原因() {
        #expect(plan(bytes: 200 * mib + 1, among: [], limits) == .refuse(.tooLarge))
        #expect(plan(bytes: 200 * mib, among: [], limits) == .store(removing: []))
        let favorites = (1...500).map { item(Int64($0), 1, favorite: true) }
        #expect(plan(bytes: 1, among: favorites, limits) == .refuse(.favoritesFillCount))
    }
    @Test func 从最旧的普通项起淘汰_过期的先走_收藏不动() {
        let few = Quota.Limits(keep: 7 * day, count: 3, bytes: 100)
        let items = [item(1, 10, daysAgo: 30, favorite: true), item(2, 10, daysAgo: 8), item(3, 10, daysAgo: 3), item(4, 10, daysAgo: 2)]
        #expect(plan(bytes: 10, among: items, few) == .store(removing: [2, 3]))
        #expect(plan(bytes: 85, among: items, few) == .store(removing: [2, 3, 4]))
        #expect(excess(among: items, few) == [2])
    }
    @Test func 重复的只算净增量_不会为自己让位() {
        let few = Quota.Limits(keep: 7 * day, count: 2, bytes: 100)
        let items = [item(1, 60, daysAgo: 1), item(2, 40)]
        #expect(plan(bytes: 60, replacing: 1, among: items, few) == .store(removing: []))
        #expect(plan(bytes: 70, replacing: 1, among: items, few) == .store(removing: [2]))
        // 已经在库里的收藏，条数占满时再复制一次也只是更新时间。
        let full = [item(1, 60, favorite: true), item(2, 40, favorite: true)]
        #expect(plan(bytes: 60, replacing: 1, among: full, few) == .store(removing: []))
        // 早已过期、还没来得及清的那一行，更新之后留下。
        #expect(plan(bytes: 60, replacing: 1, among: [item(1, 60, daysAgo: 9)], few) == .store(removing: []))
    }
    @Test func 越界的设置收敛到最近的档位() {
        var settings = HistorySettings()
        settings.policy = Policy(keep: 12, count: -1, megabytes: 9999)
        #expect(settings.normalized.policy == Policy(keep: 7, count: 500, megabytes: 5120))
        #expect(Policy(keep: nil, count: nil, megabytes: nil).normalized == Policy(keep: nil, count: nil, megabytes: nil))
    }
    @Test func 不限的那一项不淘汰也不拒绝() {
        let none = Policy(keep: nil, count: nil, megabytes: nil).limits, old = (1...600).map { item(Int64($0), 1 << 30, daysAgo: 1100, favorite: $0 % 2 == 0) }
        #expect(plan(bytes: 1 << 40, among: old, none) == .store(removing: []))
        #expect(excess(among: old, none) == [])
        // 只有一项有限时，只按那一项淘汰，也只为它拒绝。
        #expect(excess(among: old, Policy(keep: nil, count: 500, megabytes: nil).limits).count == 100)
        #expect(plan(bytes: 1, among: old, Policy(keep: nil, count: 100, megabytes: nil).limits) == .refuse(.favoritesFillCount))
        #expect(plan(bytes: 2 << 30, among: [], Policy(keep: nil, count: nil, megabytes: 1024).limits) == .refuse(.tooLarge))
    }
    @Test func 各类型按自己的时间到期_超额时跨类型从最旧的删() {
        var policy = Policy(keep: nil, count: 2, megabytes: nil)
        policy[.image] = 30
        let items = [item(1, 1, daysAgo: 400), item(2, 1, daysAgo: 31, kind: .image), item(3, 1, daysAgo: 29, kind: .image), item(4, 1, daysAgo: 5, kind: .files)]
        #expect(items.filter { Quota.isExpired($0, policy.limits, now: now) }.map(\.id) == [2])
        #expect(excess(among: items, policy.limits) == [2, 1])
    }
    @Test func 只取来一批时说没删完_普通项一条不剩就算删完() {
        let few = Quota.Limits(keep: 7 * day, count: 2, bytes: nil), items = (1...6).map { item(Int64($0), 1, daysAgo: 6 - Double($0) / 10) }, all = totals(items, few)
        #expect(Quota.isOver(all, few))
        let part = Quota.excess(all, few) { Array(items.prefix(3)) }, whole = Quota.excess(all, few) { items }
        #expect(part.items.map(\.id) == [1, 2, 3] && !part.isDone && whole.items.map(\.id) == [1, 2, 3, 4] && whole.isDone)
        // 收藏自己就超过上限：删光普通的也不会再少了。
        let favorites = totals(items.map { item($0.id, 1, favorite: $0.id > 1) }, few), last = Quota.excess(favorites, few) { [items[0]] }
        #expect(last.items.map(\.id) == [1] && last.isDone)
        #expect(!Quota.isOver(totals(items.map { item($0.id, 1, favorite: true) }, few), few))
        #expect(Quota.excess(Quota.Totals(plain: .init(), favorites: favorites.favorites), few) { [items[0]] }.items.isEmpty)
    }
}

@Suite struct 策略的存盘 {
    private func read(_ json: String) throws -> HistorySettings { try JSONDecoder().decode(HistorySettings.self, from: Data(json.utf8)) }
    private func old(_ json: String) throws -> HistorySettings { try .migrated(from: 1, Data(json.utf8)) }

    @Test func 存了读回来不变_不限写成零() throws {
        var settings = HistorySettings(policy: Policy(keep: nil, count: 10000, megabytes: nil), isPaused: true, consentedAt: now)
        settings.policy[.image] = 365
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(HistorySettings.self, from: data) == settings)
        let policy = try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["policy"] as? [String: Int])
        #expect(policy == ["keep_text": 0, "keep_url": 0, "keep_image": 365, "keep_files": 0, "max_count": 10000, "max_megabytes": 0])
    }
    @Test func 缺项负数与不是数字的是默认值_零才是不限_越界取最近的() throws {
        let odd = try read(#"{"policy":{"keep_text":0,"keep_url":-3,"keep_image":"三十","keep_files":40,"max_megabytes":1},"excluded":[],"isPaused":false}"#).policy
        #expect((odd[.text], odd[.url], odd[.image], odd[.files], odd.count, odd.megabytes) == (nil, 7, 7, 30, 500, 100))
        #expect(try read(#"{"policy":{"keep_text":99999,"max_count":99999,"max_megabytes":99999},"excluded":[],"isPaused":false}"#).policy.stored == [365, 7, 7, 7, 10000, 20480])
        // 整份都没有也不是不限；同意照样在。
        let bare = try read(#"{"excluded":[],"isPaused":true,"consentedAt":1000}"#)
        #expect(bare.policy == Policy() && bare.isPaused && bare.consentedAt == Date(timeIntervalSinceReferenceDate: 1000))
    }
    @Test func 版本1的偏好_一个时间变成四份_同意暂停名单都在() throws {
        let settings = try old(#"{"keepDays":30,"maxCount":1000,"maxMegabytes":100,"excluded":[{"bundleID":"com.example.vault","name":"密码"}],"isPaused":true,"consentedAt":1000}"#)
        #expect(settings == HistorySettings(policy: Policy(keep: 30, count: 1000, megabytes: 100), excluded: [ExcludedApp(bundleID: "com.example.vault", name: "密码")],
                                            isPaused: true, consentedAt: Date(timeIntervalSinceReferenceDate: 1000)))
        #expect(try old(#"{"maxCount":-1,"maxMegabytes":0,"excluded":[],"isPaused":false}"#) == HistorySettings(policy: Policy(megabytes: nil)))
        #expect(try old(#"{"keepDays":12,"maxCount":800,"maxMegabytes":9999,"excluded":[],"isPaused":false}"#).policy == Policy(keep: 7, count: 1000, megabytes: 5120))
        #expect(throws: (any Error).self) { try HistorySettings.migrated(from: 0, Data("{}".utf8)) }
    }
}

/// 版本 1 升到 2，与策略以库里那份为准。
@Suite final class 库版本2 {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "HistoryStore-\(UUID().uuidString)"), none = Policy(keep: nil, count: nil, megabytes: nil)
    deinit { try? FileManager.default.removeItem(at: folder) }

    private var file: URL { folder.appending(path: "history.sqlite") }
    private func raw(_ sql: String) throws -> Int64? { try Database(file).query(sql) { $0.int(0) }.first }
    /// 原有的表里每一格，连类型一起。
    private func dump() throws -> [String] {
        let columns = ["entry": ["id", "kind", "hash", "title", "search", "body", "bytes", "copied_at", "created_at", "favorite", "width", "height", "ext"],
                       "rich": ["entry_id", "type", "data"], "file": ["entry_id", "position", "path", "name"]]
        return try columns.sorted { $0.key < $1.key }.flatMap { table, names in
            try Database(file).query("SELECT \(names.map { "quote(\($0))" }.joined(separator: " || '|' || ")) FROM \(table) ORDER BY 1") { "\(table) \($0.text(0) ?? "")" }
        }
    }
    private func pictures() -> [String] {
        ["blobs", "thumbs"].flatMap { name in ((try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: name).path)) ?? []).map { "\(name)/\($0)" } }.sorted()
    }
    /// 文本（带格式）、收藏、图片、文件组各一条，都在旧版最高档以内。
    private func makeOld() throws {
        let old = try OldStore(in: folder)
        try old.add("普通的", daysAgo: 29, from: now)
        try old.add("收藏的", daysAgo: 900, from: now, favorite: true)
        let time = now.timeIntervalSince1970 - 86400
        try Database(file).execute("""
            INSERT INTO rich VALUES(1, 'public.rtf', x'7B5C7D');
            INSERT INTO entry(kind, hash, title, search, bytes, copied_at, created_at, width, height, ext) VALUES(3, x'03', '40 × 20', '', 900, \(time), \(time), 40, 20, 'png');
            INSERT INTO entry(kind, hash, title, search, bytes, copied_at, created_at) VALUES(4, x'04', '甲.txt 等 2 个', '甲.txt', 30, \(time), \(time));
            INSERT INTO file VALUES(4, 0, '/a/甲.txt', '甲.txt'); INSERT INTO file VALUES(4, 1, '/a/乙.txt', '乙.txt');
            """)
        for (name, data) in [("blobs/3.png", Sample.png()), ("thumbs/3.jpg", Data([1]))] {
            try FileManager.default.createDirectory(at: folder.appending(path: name).deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: folder.appending(path: name))
        }
    }

    @Test func 新库能归还空间_带着给它的策略() async throws {
        let store = HistoryStore(folder: folder)
        #expect(try await store.open(none) == none)
        #expect(try raw("PRAGMA auto_vacuum") == 2 && raw("PRAGMA user_version") == 2)
        await store.close()
        // 再开时给的不算，库里的才算。
        #expect(try await store.open(Policy(keep: 1)) == none)
        await store.close()
        let plain = HistoryStore(folder: folder.appending(path: "另一个"))
        #expect(try await plain.open() == Policy())
    }
    @Test func 升级后逐条不变_策略等于旧偏好() async throws {
        try makeOld()
        let before = try dump(), files = pictures(), policy = Policy(keep: 30, count: 1000, megabytes: 100)
        #expect(before.count == 7 && files.count == 2 && HistoryStore.isOld(in: folder))
        let store = HistoryStore(folder: folder)
        #expect(try await store.open(policy) == policy)
        #expect(try await store.rows(now: now).map(\.id) == [4, 3, 1, 2])
        #expect(try await store.payload(1) == .text("普通的", rich: ["public.rtf": Data("{\\}".utf8)]))
        await store.close()
        #expect(try dump() == before && pictures() == files && raw("PRAGMA user_version") == 2 && raw("SELECT unfinished FROM policy") == 0)
        #expect(!HistoryStore.isOld(in: folder))
    }
    /// 一步一步往后挪，直到不再失败；每一步停下时库都还是完整的版本 1。
    @Test(arguments: [StoreError.failed, .full]) func 升级停在哪一步都退回版本1_再开就升完(error: StoreError) async throws {
        var step = 0
        while true {
            try? FileManager.default.removeItem(at: folder)
            try makeOld()
            let before = try dump(), files = pictures(), stop = step
            let broken = HistoryStore(folder: folder, faults: StoreFaults(upgrade: { (now) throws(StoreError) in if now == stop { throw error } }))
            do { try await broken.open(Policy(keep: 1)) } catch let found as StoreError {
                #expect(found == error)
                #expect(try dump() == before && pictures() == files && raw("PRAGMA user_version") == 1, "\(step)")
                #expect(try raw("SELECT count(*) FROM sqlite_master WHERE name IN ('policy', 'entry_usage')") == 0 && HistoryStore.isOld(in: folder), "\(step)")
                let store = HistoryStore(folder: folder)
                #expect(try await store.open(Policy(keep: 30)) == Policy(keep: 30))
                await store.close()
                #expect(try dump() == before && pictures() == files && raw("PRAGMA user_version") == 2, "\(step)")
                step += 1
                continue
            }
            break
        }
        #expect(step == 5)     // 建表、建索引、写策略、改版本、提交
    }
    @Test func 建新库停在半路_再开照样建成() async throws {
        let broken = HistoryStore(folder: folder, faults: StoreFaults(upgrade: { (step) throws(StoreError) in if step == 3 { throw .full } }))
        await #expect(throws: StoreError.full) { try await broken.open(none) }
        #expect(try await HistoryStore(folder: folder).open(none) == none)
        #expect(try raw("PRAGMA auto_vacuum") == 2)
    }
    @Test func 不知道原来怎么设的_按旧版最高档升级_一条不少() async throws {
        let old = try OldStore(in: folder)
        for index in 0..<1000 { try old.add("第\(index)条", daysAgo: Double(index) * 0.0299, from: now) }
        let store = HistoryStore(folder: folder)
        #expect(try await store.open() == Policy(keep: 30, count: 1000, megabytes: 500))
        #expect(try await store.sweep(now: now) == 0)
        #expect(try await store.impact(of: store.policy.limits, now: now).removed == 0)
        #expect(try await store.summary(now: now).count == 1000)
    }
    @Test func 库里的策略同一套读法_整行没了不猜() async throws {
        let store = HistoryStore(folder: folder)
        try await store.open(Policy(keep: 30))
        await store.close()
        try Database(file).execute("UPDATE policy SET keep_text = 0, keep_url = -3, keep_image = '三十', keep_files = 40, max_count = NULL, max_megabytes = 99999")
        let odd = try await store.open(none)
        #expect(odd.stored == [0, 7, 7, 30, 500, 20480])
        await store.close()
        try Database(file).execute("DELETE FROM policy")
        await #expect(throws: StoreError.unreadable) { try await store.open(Policy(keep: 1)) }
    }
    @Test func 改了策略再开还在_清空重建也沿用() async throws {
        var store = HistoryStore(folder: folder), policy = Policy(keep: 90, count: nil, megabytes: 1024)
        policy[.image] = nil
        try await store.open()
        try await store.adopt(policy, now: now)
        await store.close()
        store = HistoryStore(folder: folder)
        #expect(try await store.open() == policy)
        try await store.wipe(reopening: policy)
        await store.close()
        #expect(try await store.open() == policy)
    }
    @Test func 三项都不限时存两千条_一条不删() async throws {
        let store = HistoryStore(folder: folder)
        try await store.open(none)
        for index in 0..<2000 { _ = try await store.ingest(.text("第\(index)条", rich: [:]), now: now - Double(1999 - index) * 0.55 * day, generation: 0) }     // 最早的在三年前
        #expect(try await store.sweep(now: now) == 0)
        #expect(try await store.impact(of: store.policy.limits, now: now).removed == 0)
        #expect(try await store.nextExpiry() == nil)
        #expect(try await store.summary(now: now).count == 2000)
        #expect(try await store.rows(now: now).count == 2000)
    }
    @Test func 按类型保存时只删到期的那一类() async throws {
        let store = HistoryStore(folder: folder), image = Draft.image(PasteboardImage(type: "public.png", data: Sample.png()))
        var policy = none
        policy[.image] = 30; policy[.files] = 1
        try await store.open(policy)
        for draft in [.text("文字", rich: [:]), .url("https://a.example", rich: [:]), image, .files([URL(filePath: "/a/甲.txt")])] { _ = try await store.ingest(draft, now: now - 20 * day, generation: 0) }
        #expect(try await store.rows(now: now).map(\.kind) == [.image, .url, .text])      // 到期的还没清，已经看不见
        #expect(try await store.nextExpiry() == now - 19 * day)
        #expect(try await store.sweep(now: now) == 1)
        #expect(try await store.nextExpiry() == now + 10 * day)
        #expect(try await store.sweep(now: now + 11 * day) == 1)
        #expect(try await store.rows(now: now + 4000 * day).map(\.title) == ["https://a.example", "文字"])
        // 收藏过期的图，取消收藏时从现在重新算；不限的那类时间不动。
        _ = try await store.ingest(image, now: now, generation: 0)
        for id in [Int64(1), 5] { try await store.setFavorite(id, true, now: now); try await store.setFavorite(id, false, now: now + 100 * day) }
        #expect(try await store.rows(now: now + 100 * day).map(\.copiedAt) == [now + 100 * day, now - 20 * day, now - 20 * day])
    }
}

/// 每个测试一个真的 SQLite 与目录，结束删除。
@Suite final class 存储 {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "HistoryStore-\(UUID().uuidString)")
    private let limits = HistorySettings().limits
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func open(_ faults: StoreFaults = StoreFaults(), _ generation: Generation = Generation()) async throws -> HistoryStore {
        let store = HistoryStore(folder: folder, generation: generation, faults: faults)
        try await store.open()
        return store
    }
    private func text(_ text: String, rich: [String: Data] = [:]) -> Draft { .text(text, rich: rich) }
    private func image(shade: CGFloat = 0) async -> Draft { .image(PasteboardImage(type: "public.png", data: Sample.png(shade: shade))) }
    private func list(_ name: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: name).path)) ?? []).sorted() }
    private func titles(_ store: HistoryStore, _ query: String = "", _ kind: HistoryKind? = nil, favorites: Bool = false, at time: Date = now) async throws -> [String] {
        try await store.rows(RowText.words(query), kind, onlyFavorites: favorites, limits, now: time).map(\.title)
    }

    @Test func 目录只有自己能看_不进备份() async throws {
        let store = try await open()
        _ = try await store.ingest(await image(), limits, now: now, generation: 0)
        func mode(_ path: String) throws -> Int { try #require(try FileManager.default.attributesOfItem(atPath: folder.appending(path: path).path)[.posixPermissions] as? Int) }
        #expect(try ["", "blobs", "thumbs", "tmp"].map(mode) == [0o700, 0o700, 0o700, 0o700])
        #expect(try ["history.sqlite", "history.sqlite-wal", "blobs/1.png", "thumbs/1.jpg"].map(mode) == [0o600, 0o600, 0o600, 0o600])
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }
    @Test func 关了再开还在() async throws {
        var store = try await open()
        _ = try await store.ingest(text("第一条"), limits, now: now, generation: 0)
        await store.close()
        await #expect(throws: StoreError.closed) { try await store.payload(1) }
        store = try await open()
        #expect(try await titles(store) == ["第一条"])
    }
    @Test func 同样内容只更新时间与富文本_收藏保留() async throws {
        let store = try await open(), rtf = Data("rtf".utf8)
        _ = try await store.ingest(text("甲", rich: ["public.html": Data("<b>".utf8)]), limits, now: now, generation: 0)
        try await store.setFavorite(1, true, limits, now: now)
        _ = try await store.ingest(text("乙"), limits, now: now + 1, generation: 0)
        #expect(try await store.ingest(text("甲", rich: ["public.rtf": rtf]), limits, now: now + 2, generation: 0) == .stored(1))
        #expect(try await titles(store) == ["甲", "乙"])
        #expect(try await store.payload(1) == .text("甲", rich: ["public.rtf": rtf]))
        #expect(try await titles(store, favorites: true) == ["甲"])
        // 「甲」3 字节加 RTF 3 字节，「乙」3 字节。
        #expect(try await store.summary(limits, now: now) == HistorySummary(count: 2, bytes: 9, favorites: 1))
    }
    @Test func 图片存原件与缩略图_重复的不再写文件() async throws {
        let store = try await open(), draft = await image()
        #expect(try await store.ingest(draft, limits, now: now, generation: 0) == .stored(1))
        #expect(try await store.ingest(draft, limits, now: now + 5, generation: 0) == .stored(1))
        #expect((list("blobs"), list("thumbs"), list("tmp")) == (["1.png"], ["1.jpg"], []))
        let detail = try #require(try await store.detail(1))
        let size = Sample.png().count
        #expect((detail.width, detail.height, detail.bytes) == (40, 20, size))
        #expect(detail.copiedAt == now + 5)
        guard case .image("public.png", let original?) = try #require(try await store.payload(1)) else { Issue.record("没有原件"); return }
        #expect(try Data(contentsOf: original) == Sample.png())
    }
    @Test func TIFF转成PNG_大图的缩略图按长边缩小() async throws {
        let store = try await open()
        _ = try await store.ingest(.image(PasteboardImage(type: "public.tiff", data: Sample.tiff(1200, 600))), limits, now: now, generation: 0)
        #expect(list("blobs") == ["1.png"])
        let thumb = try #require(await store.thumbnail(1, fitting: Blobs.thumbnail)), small = try #require(await store.thumbnail(1, fitting: 88))
        #expect((thumb.width, thumb.height, small.width) == (528, 264, 88))
        #expect(try await titles(store) == ["1200 × 600"])
    }
    @Test func 解不开的图片跳过() async throws {
        let store = try await open()
        #expect(try await store.ingest(.image(PasteboardImage(type: "public.png", data: Data("不是图片".utf8))), limits, now: now, generation: 0) == .skipped)
        #expect(try await titles(store) == [])
        #expect(list("tmp") == [])
    }
    @Test func 搜索不分大小写全半角_各词都要有_图片不参与() async throws {
        let store = try await open()
        for (index, draft) in [text("第一行\n二期报价 ABC"), .url("https://wiki.example/报价/模板", rich: [:]), .files([URL(filePath: "/x/报价单.PDF"), URL(filePath: "/x/合同.pdf")]), await image(), text("50% 折扣_a")].enumerated() {
            _ = try await store.ingest(draft, limits, now: now + Double(index), generation: 0)
        }
        #expect(try await titles(store, "报价") == ["报价单.PDF 等 2 个", "https://wiki.example/报价/模板", "第一行"])
        #expect(try await titles(store, "ａｂｃ 二期") == ["第一行"])
        #expect(try await titles(store, "合同") == ["报价单.PDF 等 2 个"])
        // 通配符当普通字。
        #expect(try await titles(store, "%") == ["50% 折扣_a"])
        #expect(try await titles(store, "_") == ["50% 折扣_a"])
        #expect(try await titles(store, "", .image) == ["40 × 20"])
        #expect(try await titles(store, "40") == [])
        #expect(try await titles(store, "", .files) == ["报价单.PDF 等 2 个"])
        #expect(try await titles(store, "", .url).count == 1)
        #expect(try await titles(store, "", .text).count == 2)
    }
    @Test func 文字里的零字节与空串原样存取() async throws {
        let store = try await open(), odd = "前\0后"
        _ = try await store.ingest(text(odd), limits, now: now, generation: 0)
        #expect(try await store.payload(1) == .text(odd, rich: [:]))
    }
    @Test func 过期的马上看不见_清掉后文件也没了() async throws {
        let store = try await open()
        _ = try await store.ingest(await image(), limits, now: now, generation: 0)
        _ = try await store.ingest(await image(shade: 1), limits, now: now, generation: 0)
        try await store.setFavorite(2, true, limits, now: now)
        #expect(try await store.nextExpiry(limits) == now + 7 * day)
        let later = now + 8 * day
        #expect(try await titles(store, at: later).count == 1)
        #expect(try await store.summary(limits, now: later).count == 1)
        #expect(try await store.sweep(limits, now: later) == 1)
        #expect(list("blobs") == ["2.png"] && list("thumbs") == ["2.jpg"])
        #expect(try await store.nextExpiry(limits) == nil)
    }
    @Test func 满五百条淘汰最旧的普通项() async throws {
        let store = try await open()
        for index in 0..<501 { _ = try await store.ingest(text("第\(index)条"), limits, now: now + Double(index), generation: 0) }
        let titles = try await titles(store)
        #expect(titles.count == 500 && titles.last == "第1条" && titles.first == "第500条")
    }
    /// 真的图片与文件，数字等比缩小：1 MiB 当 1 KiB。图片后面补零凑大小，解码不看那一段。
    @Test func 收藏占着放不下新图_旧的一条不动_A31() async throws {
        let store = try await open(), small = Quota.Limits(keep: 7 * day, count: 500, bytes: 200 << 10)
        func picture(_ kib: Int, _ shade: CGFloat) -> Draft { .image(PasteboardImage(type: "public.png", data: Sample.png(shade: shade) + Data(count: kib << 10))) }
        #expect(try await store.ingest(picture(190, 0), small, now: now, generation: 0) == .stored(1))
        try await store.setFavorite(1, true, small, now: now)
        #expect(try await store.ingest(picture(5, 0.5), small, now: now + 1, generation: 0) == .stored(2))
        let before = try await store.summary(small, now: now + 1)
        #expect(before.count == 2 && before.bytes > 195 << 10 && before.bytes < 200 << 10)
        #expect(try await store.ingest(picture(15, 1), small, now: now + 2, generation: 0) == .refused(.favoritesFillBytes))
        #expect(try await store.rows([], nil, small, now: now + 2).map(\.id) == [2, 1])
        #expect(try await store.summary(small, now: now + 2) == before)
        #expect((list("blobs"), list("thumbs"), list("tmp")) == (["1.png", "2.png"], ["1.jpg", "2.jpg"], []))
    }
    @Test func 存下后不到1GB就不存_重复的照存_原样不动() async throws {
        let store = try await open(), gib = 1 << 30
        func put(_ draft: Draft, _ free: Int?, after seconds: Double) async throws -> IngestOutcome { try await store.ingest(draft, limits, now: now + seconds, generation: 0, free: free) }
        #expect(try await put(text("甲"), nil, after: 0) == .stored(1))                              // 读不到就当够用
        #expect(try await put(text("乙乙"), gib + 5, after: 1) == .refused(.diskLow(canClean: true)))    // 6 字节，存下就差 1 字节
        #expect(try await titles(store) == ["甲"])
        #expect(try await put(text("甲"), 0, after: 2) == .stored(1))
        #expect(try await store.rows([], nil, limits, now: now + 2).first?.copiedAt == now + 2)
        #expect(try await put(text("乙乙"), gib + 6, after: 3) == .stored(2))
        // 图片按写到盘上的算，连缩略图；重复的不再写，原件没了要重写的照算。
        let picture = await image(), blobs = Blobs(folder), staged = try #require(try blobs.stage(PasteboardImage(type: "public.png", data: Sample.png()))), size = staged.bytes
        blobs.discard(staged)
        #expect(try await put(picture, gib + size - 1, after: 4) == .refused(.diskLow(canClean: true)) && list("blobs") == [] && list("tmp") == [])
        #expect(try await put(picture, gib + size, after: 5) == .stored(3) && list("blobs") == ["3.png"])
        #expect(try await put(picture, 0, after: 6) == .stored(3))
        try FileManager.default.removeItem(at: folder.appending(path: "blobs/3.png"))
        #expect(try await put(picture, 0, after: 7) == .refused(.diskLow(canClean: false)))
    }
    @Test func 历史占的够补上差额才说能清理() async throws {
        let store = try await open(), gib = 1 << 30
        #expect(try await store.ingest(text("甲"), limits, now: now, generation: 0, free: gib) == .refused(.diskLow(canClean: false)))      // 一条也没有
        _ = try await store.ingest(text("乙"), limits, now: now, generation: 0)
        let own = try await store.usage(now: now).bytes
        for (short, canClean) in [(own, true), (own + 1, false)] {
            #expect(try await store.ingest(text("甲"), limits, now: now, generation: 0, free: gib + 3 - short) == .refused(.diskLow(canClean: canClean)))
        }
    }
    @Test func 收藏超额时取消一条_留到下次入库才淘汰() async throws {
        let store = try await open(), few = Quota.Limits(keep: 7 * day, count: 3, bytes: limits.bytes)
        for index in 0..<4 {
            _ = try await store.ingest(text("第\(index)条"), limits, now: now + Double(index), generation: 0)
            try await store.setFavorite(Int64(index + 1), true, limits, now: now)
        }
        for id in Int64(1)...2 { try await store.setFavorite(id, false, few, now: now + 10) }
        #expect(try await store.sweep(few, now: now + 10) == 0)
        #expect(try await titles(store) == ["第3条", "第2条", "第1条", "第0条"])
        #expect(try await store.ingest(text("新的"), few, now: now + 11, generation: 0) == .stored(5))
        #expect(try await titles(store) == ["新的", "第3条", "第2条"])
        try await store.adopt(Policy(count: 2), now: now + 11)
        #expect(try await store.sweep(now: now + 11) == 1)   // 用户改上限时连超出的一起删
        #expect(try await titles(store) == ["第3条", "第2条"])
    }
    @Test func 取消收藏时早已过期的重新算起() async throws {
        let store = try await open(), later = now + 30 * day
        _ = try await store.ingest(text("发票抬头"), limits, now: now, generation: 0)
        try await store.setFavorite(1, true, limits, now: now)
        try await store.setFavorite(1, false, limits, now: later)
        #expect(try await store.sweep(limits, now: later) == 0)
        #expect(try await titles(store, at: later) == ["发票抬头"])
    }
    @Test func 删除后查不到搜不到_文件也没了_原文件还在() async throws {
        let store = try await open(), original = folder.appending(path: "原件.txt")
        try Data("内容".utf8).write(to: original)
        _ = try await store.ingest(.files([original]), limits, now: now, generation: 0)
        _ = try await store.ingest(await image(), limits, now: now, generation: 0)
        try await store.delete([1, 2])
        #expect(try await titles(store) == [])
        #expect(try await titles(store, "原件") == [])
        #expect(try await store.payload(1) == nil)
        #expect(try await store.detail(2) == nil)
        #expect(await store.thumbnail(2, fitting: 88) == nil)
        #expect(list("blobs") == [] && list("thumbs") == [])
        #expect(FileManager.default.fileExists(atPath: original.path))
    }
    @Test func 删掉的文字在库文件里也找不到() async throws {
        let store = try await open(), secret = "zq9-只此一处-7731"
        _ = try await store.ingest(text(secret, rich: ["public.rtf": Data(secret.utf8)]), limits, now: now, generation: 0)
        try await store.delete([1])
        for name in list("") where name.hasPrefix("history.sqlite") {
            #expect(try Data(contentsOf: folder.appending(path: name)).range(of: Data(secret.utf8)) == nil, "\(name)")
        }
    }
    @Test func 只清普通项时收藏留下_全部清除后目录重建() async throws {
        let store = try await open()
        for shade in [0, 0.5, 1] { _ = try await store.ingest(await image(shade: shade), limits, now: now, generation: 0) }
        try await store.setFavorite(2, true, limits, now: now)
        try await store.clearUnfavorited()
        #expect(list("blobs") == ["2.png"])
        try await store.wipe(reopening: Policy())
        #expect(try await titles(store) == [])
        #expect(list("blobs") == [])
        #expect(try await store.ingest(text("新的"), limits, now: now, generation: 0) == .stored(1))
    }
    @Test func 写到哪一步失败都退回原样() async throws {
        for (error, faults) in [(StoreError.failed, StoreFaults(rename: { () throws(StoreError) in throw .failed })), (.full, StoreFaults(rename: { () throws(StoreError) in throw .full })),
                                (.failed, StoreFaults(commit: { () throws(StoreError) in throw .failed }))] {
            let good = try await open()
            _ = try await good.ingest(await image(shade: 1), Quota.Limits(keep: 7 * day, count: 1, bytes: limits.bytes), now: now, generation: 0)
            let before = (try await titles(good), list("blobs"), list("thumbs"))
            await good.close()
            let store = try await open(faults)
            // 这一条要顶掉原来那条；失败了原来那条得还在。
            await #expect(throws: error) { try await store.ingest(await self.image(), Quota.Limits(keep: 7 * day, count: 1, bytes: limits.bytes), now: now + 1, generation: 0) }
            #expect(try await titles(store) == before.0)
            #expect(list("blobs") == before.1)
            #expect(list("thumbs") == before.2)
            #expect(list("tmp") == [])
            await store.close()
        }
    }
    @Test func 代次变了就作废() async throws {
        let generation = Generation(), stop = Stop(), store = try await open(StoreFaults(beforeCommit: { stop.wait() }), generation), draft = await image()
        let writing = Task { [limits] in try await store.ingest(draft, limits, now: now, generation: 0) }
        while !stop.hasArrived { try await Task.sleep(for: .milliseconds(1)) }
        generation.advance()
        stop.open()
        #expect(try await writing.value == .superseded)
        #expect(try await titles(store) == [])
        #expect(list("blobs") == [])
        #expect(list("thumbs") == [])
        #expect(list("tmp") == [])
    }
    @Test func 开库时清掉写到一半的_没有主的文件到整理时才核对() async throws {
        var store = try await open()
        _ = try await store.ingest(await image(), limits, now: now, generation: 0)
        await store.close()
        for path in ["tmp/半截", "blobs/77.png", "thumbs/77.jpg"] { try Data().write(to: folder.appending(path: path)) }
        store = try await open()
        #expect(list("tmp") == [] && list("blobs") == ["1.png", "77.png"] && list("thumbs") == ["1.jpg", "77.jpg"])
        try await store.removeOrphans()
        #expect(list("blobs") == ["1.png"] && list("thumbs") == ["1.jpg"])
    }
    @Test func 坏掉或更新版本的库打不开也不动它() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "history.sqlite"), garbage = Data(repeating: 7, count: 8192)
        try garbage.write(to: file)
        await #expect(throws: StoreError.unreadable) { _ = try await self.open() }
        #expect(try Data(contentsOf: file) == garbage)
        try FileManager.default.removeItem(at: file)
        try Database(file).execute("PRAGMA user_version = 9")
        let newer = try Data(contentsOf: file)
        await #expect(throws: StoreError.unreadable) { _ = try await self.open() }
        #expect(try Data(contentsOf: file) == newer)
    }
    @Test func 分批清理随时能停下() async throws {
        let store = try await open()
        for index in 0..<120 { _ = try await store.ingest(text("\(index)"), limits, now: now, generation: 0) }
        let cancelled = Task { [limits] in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await store.sweep(limits, now: now + 8 * day, batch: 50)
        }
        #expect(try await cancelled.value == 0)
        #expect(try await store.sweep(limits, now: now + 8 * day, batch: 50) == 120)
    }
}

/// 占用，按条件预览与删除。
@Suite final class 占用与清理 {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "HistoryStore-\(UUID().uuidString)")
    private let next = Mutex<(@Sendable () async throws -> Void)?>(nil)
    deinit { try? FileManager.default.removeItem(at: folder) }

    private let none = Policy(keep: nil, count: nil, megabytes: nil)
    private var file: URL { folder.appending(path: "history.sqlite") }
    private func list(_ name: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: name).path)) ?? []).sorted() }
    private func size(_ path: String) throws -> Int { try FileManager.default.attributesOfItem(atPath: folder.appending(path: path).path)[.size] as? Int ?? 0 }
    /// 第一批之后做一次 `next`。
    private func open(_ policy: Policy? = nil, _ edit: (inout StoreFaults) -> Void = { _ in }) async throws -> HistoryStore {
        var faults = StoreFaults(pause: { [next = Unsafe(self)] in if $0 == .batch { await next.value?.act() } })
        edit(&faults)
        let store = HistoryStore(folder: folder, faults: faults)
        try await store.open(policy ?? none)
        return store
    }
    private struct Unsafe: @unchecked Sendable { weak var value: 占用与清理?; init(_ value: 占用与清理) { self.value = value } }
    private func act() async {
        let work = next.withLock { next in defer { next = nil }; return next }
        do { try await work?() } catch { Issue.record(error) }
    }
    private func midway(_ work: @escaping @Sendable () async throws -> Void) { next.withLock { $0 = work } }
    private static func text(_ text: String) -> Draft { .text(text, rich: [:]) }
    /// 编号从 1 起，越小越旧，相隔一秒。
    private func fill(_ count: Int, _ kind: HistoryKind = .text) throws {
        try Database(file).execute("""
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < \(count))
            INSERT INTO entry(kind, hash, title, search, body, bytes, copied_at, created_at, ext)
            SELECT \(kind.rawValue), randomblob(32), '第' || i || '条', '内容', '内容', 10, \(now.timeIntervalSince1970 - 10000) + i, 0, 'png' FROM n
            """)
    }

    // MARK: 占用

    @Test func 合计等于图片文件加在用的页_不含日志与空页() async throws {
        let store = try await open()
        for index in 0..<200 { _ = try await store.ingest(Self.text("短文字\(index)"), now: now + Double(index), generation: 0) }
        for shade in [0, 1.0] { _ = try await store.ingest(.image(PasteboardImage(type: "public.png", data: Sample.png(shade: shade))), now: now, generation: 0) }
        _ = try await store.ingest(.files([URL(filePath: "/a/甲.txt")]), now: now, generation: 0)
        _ = try await store.ingest(.url("https://a.example", rich: ["public.html": Data(count: 100)]), now: now, generation: 0)
        try await store.setFavorite(1, true, now: now)
        func pages(_ usage: Usage) -> Int { usage.bytes - (usage.kinds[.image]?.bytes ?? 0) }
        let usage = try await store.usage(now: now), logged = try size("history.sqlite-wal")
        #expect(usage.kinds.mapValues(\.count) == [.text: 200, .image: 2, .files: 1, .url: 1] && usage.favorites == 1 && usage.count == 204)
        #expect(try usage.kinds[.image]?.bytes == ["blobs/201.png", "blobs/202.png", "thumbs/201.jpg", "thumbs/202.jpg"].reduce(0) { try $0 + size($1) })
        #expect(usage.kinds[.url]?.bytes == 117)
        // 日志比库还大，算进去就对不上了。
        #expect(pages(usage) < 100_000 && logged > pages(usage) * 2, "\(logged) \(pages(usage))")
        let content = usage.kinds.filter { $0.key != .image }.values.reduce(0) { $0 + $1.bytes }
        #expect(usage.index == pages(usage) - content && usage.index > 0)
        #expect(usage.summary == HistorySummary(count: 204, bytes: content + (usage.kinds[.image]?.bytes ?? 0), favorites: 1))
        #expect(try await store.summary(now: now) == usage.summary)
        // 日志并进库之后数字一样，正好是库文件的大小。
        try await store.delete([204])
        let merged = try await store.usage(now: now)
        #expect(try size("history.sqlite-wal") == 0 && pages(merged) <= size("history.sqlite"))
        // 删掉的留下空页，不算。
        _ = try await store.ingest(Self.text(String(repeating: "长", count: 400_000)), now: now, generation: 0)
        let large = try await store.usage(now: now)
        try await store.delete([205])
        let after = try await store.usage(now: now)
        #expect(try pages(large) - pages(after) > 1_200_000 && size("history.sqlite") - pages(after) > 1_200_000)
    }
    @Test func 到期没清的不算条数_还占着的照实算进合计() async throws {
        let store = try await open(Policy(keep: 7, count: nil, megabytes: nil)), image = Draft.image(PasteboardImage(type: "public.png", data: Sample.png()))
        _ = try await store.ingest(image, now: now - 8 * day, generation: 0)
        let usage = try await store.usage(now: now), files = try size("blobs/1.png") + size("thumbs/1.jpg")
        #expect(usage.count == 0 && usage.kinds.isEmpty && usage.bytes == usage.index + files)
        #expect(try await store.preview(Cleanup(kinds: Set(HistoryKind.allCases)), now: now).count == 0)
    }

    // MARK: 预览与删除对得上

    @Test func 各种条件_预览的条数字节与实际删的一致_不该删的都在() async throws {
        let image = PasteboardImage(type: "public.png", data: Sample.png()), all = Set(HistoryKind.allCases)
        let cases: [(Cleanup, [Int64])] = [
            (Cleanup(), []), (Cleanup(includesFavorites: true), []),
            (Cleanup(kinds: [.text]), [1, 2]), (Cleanup(kinds: [.text], includesFavorites: true), [1, 2, 3]),
            (Cleanup(kinds: [.image]), [5, 6]), (Cleanup(kinds: [.url, .files]), [4, 7]),
            (Cleanup(kinds: all, olderThanDays: 30), [1, 5]), (Cleanup(kinds: all, olderThanDays: 30, includesFavorites: true), [1, 3, 5]),
            (Cleanup(kinds: all, largerThanMegabytes: 1), [2]), (Cleanup(kinds: [.image], largerThanMegabytes: 1), []),
            (Cleanup(kinds: [.text], olderThanDays: 30, largerThanMegabytes: 1), []), (Cleanup(kinds: all, includesFavorites: true), [1, 2, 3, 4, 5, 6, 7]),
        ]
        for (cleanup, expected) in cases {
            let store = try await open()
            try await store.wipe(reopening: none)
            // 3 是收藏；1 正好 1 MB，2 多一个字节，4 正好在 30 天线上。
            for (draft, days) in [(Self.text(String(repeating: "旧", count: mib / 3) + "a"), 40.0), (Self.text(String(repeating: "a", count: mib + 1)), 1), (Self.text("旧收藏"), 50), (.url("https://a.example", rich: [:]), 30),
                                  (.image(image), 60), (.image(PasteboardImage(type: "public.png", data: Sample.png(shade: 1))), 0), (.files([URL(filePath: "/a/甲.txt")]), 2)] as [(Draft, Double)] {
                _ = try await store.ingest(draft, now: now - days * day, generation: 0)
            }
            try await store.setFavorite(3, true, now: now)
            let before = try await store.usage(now: now).summary, plan = try await store.preview(cleanup, now: now)
            #expect(plan.count == expected.count, "\(cleanup)")
            try await store.clean(plan)
            let after = try await store.usage(now: now).summary, left = Set(Int64(1)...7).subtracting(expected)
            #expect(before.count - after.count == plan.count && before.bytes - after.bytes == plan.bytes, "\(cleanup)")
            #expect(try await Set(store.rows(now: now).map(\.id)) == left, "\(cleanup)")
            #expect(list("blobs") == left.filter { [5, 6].contains($0) }.sorted().map { "\($0).png" } && list("thumbs") == left.filter { [5, 6].contains($0) }.sorted().map { "\($0).jpg" })
            #expect(try Database(file).query("SELECT count(*) FROM file") { $0.int(0) } == [left.contains(7) ? 1 : 0])
            await store.close()
        }
    }
    /// 预览之后、删之前改的，与删到一半才改的，都一样。
    @Test(arguments: [false, true], [false, true]) func 预览之后动过的都不删(includesFavorites: Bool, isMidway: Bool) async throws {
        let store = try await open()
        try fill(1600)
        for id in [Int64(1400), 1401] { try await store.setFavorite(id, true, now: now) }
        let plan = try await store.preview(Cleanup(kinds: [.text], includesFavorites: includesFavorites), now: now)
        #expect(plan.count == (includesFavorites ? 1600 : 1598))
        let change: @Sendable () async throws -> Void = {
            #expect(try await store.ingest(Self.text("新的"), now: now, generation: 0) == .stored(1601))
            // 时钟拨回去了，比名单里的都旧。
            #expect(try await store.ingest(Self.text("时钟回拨之后"), now: now - 100 * day, generation: 0) == .stored(1602))
            try await store.touch(1200, now: now)
            try await store.touch(1201, now: now - 200 * day)
            try await store.setFavorite(1300, true, now: now)
            try await store.setFavorite(1400, false, now: now)
        }
        if isMidway { midway(change) } else { try await change() }
        try await store.clean(plan)
        #expect(next.withLock { $0 == nil })
        #expect(try await Set(store.rows(now: now).map(\.id)) == Set([1200, 1201, 1300, 1400, 1601, 1602] + (includesFavorites ? [] : [1401])))
    }
    /// 清空之后编号从头来，旧名单上的编号正好是新记录的。
    @Test func 途中整个清空_新存的不删() async throws {
        let store = try await open(), none = none
        try fill(1600)
        let plan = try await store.preview(Cleanup(kinds: [.text]), now: now)
        midway {
            try await store.wipe(reopening: none)
            for index in 0..<600 { _ = try await store.ingest(Self.text("清空之后\(index)"), now: now + Double(index), generation: 0) }
        }
        try await store.clean(plan)
        #expect(try await store.rows(now: now).count == 600)
    }

    // MARK: 停下、让出、出错

    @Test(arguments: ["停止", "停用", "取消", "让出", "磁盘已满"]) func 途中停下_库与原件缩略图对得上_能从那里接着(how: String) async throws {
        let isFull = Mutex(false), pace = Pace(), reported = Mutex((seen: 0, removed: 0)), isAwaited = Mutex(false)
        let store = try await open { $0.commit = { () throws(StoreError) in if isFull.withLock({ $0 }) { throw .full } } }
        try fill(1200, .image)
        for id in 1...1200 { for name in ["blobs/\(id).png", "thumbs/\(id).jpg"] { try Data().write(to: folder.appending(path: name)) } }
        try await store.setFavorite(3, true, now: now)
        // 名单里有一条之后动过：看过五百条，只删了四百九十九条。
        let plan = try await store.preview(Cleanup(kinds: [.image]), now: now)
        try await store.touch(5, now: now)
        midway {
            switch how {
            case "停止": pace.halt.set()
            case "停用": store.stopping.set()
            case "取消": withUnsafeCurrentTask { $0?.cancel() }
            case "让出": isAwaited.withLock { $0 = true }
            default: isFull.withLock { $0 = true }
            }
        }
        let full = Pace(halt: pace.halt, isAwaited: { isAwaited.withLock { $0 } }, onBatch: { seen, removed in reported.withLock { $0.seen += seen; $0.removed += removed } })
        let cleaning = Task { try await store.clean(plan, full) }
        if how == "磁盘已满" { await #expect(throws: StoreError.full) { try await cleaning.value } } else { try await cleaning.value }
        #expect(reported.withLock { $0 == (500, 499) })
        let left = try Database(file).query("SELECT id FROM entry") { $0.int(0) }
        #expect(left.count == 701 && left.contains(3) && left.contains(5))
        #expect(Set(list("blobs")) == Set(left.map { "\($0).png" }) && Set(list("thumbs")) == Set(left.map { "\($0).jpg" }))
        #expect(try size("history.sqlite-wal") == 0 && Database(file).query("PRAGMA integrity_check") { $0.text(0) } == ["ok"])
        guard how != "停用" else { return }
        isFull.withLock { $0 = false }
        try await store.clean(plan, from: 500)
        #expect(try await Set(store.rows(now: now).map(\.id)) == [3, 5])
        #expect(list("blobs") == ["3.png", "5.png"] && list("thumbs") == ["3.jpg", "5.jpg"])
    }
    @Test func 预览与清理不扫全表() async throws {
        let log = Mutex<[String]>([]), store = try await open { $0.log = { sql in log.withLock { $0.append(sql) } } }
        try fill(1000)
        log.withLock { $0 = [] }
        try await store.clean(store.preview(Cleanup(kinds: Set(HistoryKind.allCases), olderThanDays: 0, largerThanMegabytes: 0, includesFavorites: true), now: now))
        _ = try await store.usage(now: now)
        let plan = Set(log.withLock { $0 }.filter { ["SELECT", "DELETE"].contains($0.prefix(6)) && $0.contains(" entry ") }), database = try Database(file)
        #expect(plan.count >= 5)
        for sql in plan {
            let steps = try database.query("EXPLAIN QUERY PLAN " + sql) { $0.text(3) ?? "" }
            #expect(!steps.contains { $0.hasPrefix("SCAN entry") }, "\(sql.prefix(120)) \(steps)")
            if !sql.contains("id IN") { #expect(steps.contains { $0.contains("COVERING INDEX entry_usage") }, "\(steps)") }
        }
    }
}
