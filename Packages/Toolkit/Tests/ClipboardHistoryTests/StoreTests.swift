@testable import ClipboardHistory
import Foundation
import Testing

private let now = Date(timeIntervalSince1970: 1_798_000_000), day: TimeInterval = 86400, mib = 1 << 20

@Suite struct 配额 {
    private let limits = HistorySettings().limits
    private func item(_ id: Int64, _ bytes: Int, daysAgo: Double = 0, favorite: Bool = false) -> Quota.Item {
        Quota.Item(id: id, bytes: bytes, copiedAt: now - daysAgo * day, isFavorite: favorite)
    }

    @Test func 默认档位() { #expect(limits == Quota.Limits(keep: 7 * day, count: 500, bytes: 200 * mib)) }
    @Test func 收藏占着就不存_原记录一条不动_A31() {
        let items = [item(1, 190 * mib, favorite: true), item(2, 5 * mib)]
        #expect(Quota.plan(bytes: 15 * mib, among: items, limits, now: now) == .refuse(.favoritesFillBytes))
        // 正好放得下时淘汰普通的那条。
        #expect(Quota.plan(bytes: 10 * mib, among: items, limits, now: now) == .store(removing: [2]))
        #expect(Quota.plan(bytes: 5 * mib, among: items, limits, now: now) == .store(removing: []))
    }
    @Test func 太大与条数占满说得出原因() {
        #expect(Quota.plan(bytes: 200 * mib + 1, among: [], limits, now: now) == .refuse(.tooLarge))
        #expect(Quota.plan(bytes: 200 * mib, among: [], limits, now: now) == .store(removing: []))
        let favorites = (1...500).map { item(Int64($0), 1, favorite: true) }
        #expect(Quota.plan(bytes: 1, among: favorites, limits, now: now) == .refuse(.favoritesFillCount))
    }
    @Test func 从最旧的普通项起淘汰_过期的先走_收藏不动() {
        let few = Quota.Limits(keep: 7 * day, count: 3, bytes: 100)
        let items = [item(1, 10, daysAgo: 30, favorite: true), item(2, 10, daysAgo: 8), item(3, 10, daysAgo: 3), item(4, 10, daysAgo: 2)]
        #expect(Quota.plan(bytes: 10, among: items, few, now: now) == .store(removing: [2, 3]))
        #expect(Quota.plan(bytes: 85, among: items, few, now: now) == .store(removing: [2, 3, 4]))
        #expect(Quota.excess(among: items, few, now: now) == [2])
    }
    @Test func 重复的只算净增量_不会为自己让位() {
        let few = Quota.Limits(keep: 7 * day, count: 2, bytes: 100)
        let items = [item(1, 60, daysAgo: 1), item(2, 40)]
        #expect(Quota.plan(bytes: 60, replacing: 1, among: items, few, now: now) == .store(removing: []))
        #expect(Quota.plan(bytes: 70, replacing: 1, among: items, few, now: now) == .store(removing: [2]))
        // 已经在库里的收藏，条数占满时再复制一次也只是更新时间。
        let full = [item(1, 60, favorite: true), item(2, 40, favorite: true)]
        #expect(Quota.plan(bytes: 60, replacing: 1, among: full, few, now: now) == .store(removing: []))
        // 早已过期、还没来得及清的那一行，更新之后留下。
        #expect(Quota.plan(bytes: 60, replacing: 1, among: [item(1, 60, daysAgo: 9)], few, now: now) == .store(removing: []))
    }
    @Test func 越界的设置收敛到最近的档位() {
        var settings = HistorySettings()
        settings.keepDays = 12; settings.maxCount = -1; settings.maxMegabytes = 9999
        #expect((settings.normalized.keepDays, settings.normalized.maxCount, settings.normalized.maxMegabytes) == (7, 100, 500))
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
        #expect(try await store.trim(Quota.Limits(keep: 7 * day, count: 2, bytes: limits.bytes), now: now + 11) == 1)   // 用户改上限时连超出的一起删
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
        try await store.wipe(reopening: true)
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
    @Test func 开库时清掉写到一半的和没有主的文件() async throws {
        var store = try await open()
        _ = try await store.ingest(await image(), limits, now: now, generation: 0)
        await store.close()
        for path in ["tmp/半截", "blobs/77.png", "thumbs/77.jpg"] { try Data().write(to: folder.appending(path: path)) }
        store = try await open()
        #expect(list("tmp") == [] && list("blobs") == ["1.png"] && list("thumbs") == ["1.jpg"])
    }
    @Test func 坏掉或更新版本的库打不开也不动它() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "history.sqlite"), garbage = Data(repeating: 7, count: 8192)
        try garbage.write(to: file)
        await #expect(throws: StoreError.unreadable) { _ = try await self.open() }
        #expect(try Data(contentsOf: file) == garbage)
        try FileManager.default.removeItem(at: file)
        let newer = try Database(file)
        try newer.execute("PRAGMA user_version = 9")
        await #expect(throws: StoreError.unreadable) { _ = try await self.open() }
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
