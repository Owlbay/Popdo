@testable import ClipboardHistory
import Foundation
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
