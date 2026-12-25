@testable import ClipboardHistory
import Contracts
import Foundation
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 记录 {
    @Test func 混合复制各得一条() async throws {
        let rig = try Rig(), history = try await rig.start()
        await rig.copy("周四前把二期报价发给采购\n附上交付日期")
        await rig.copy("https://docs.example.invalid/spec/upload-limit")
        rig.feed.copy(PasteboardSnapshot(files: [URL(filePath: "/a/报价单.pdf"), URL(filePath: "/a/b.txt"), URL(filePath: "/a/c.txt")])); await rig.tick()
        rig.feed.copy(Rig.image(), types: ["public.png", "public.tiff"]); await rig.tick()
        let rows = try await history.rows([], nil, onlyFavorites: false)
        #expect(Set(rows.map(\.title)) == ["40 × 20", "报价单.pdf 等 3 个", "https://docs.example.invalid/spec/upload-limit", "周四前把二期报价发给采购"])
        #expect(rows.sorted { $0.id < $1.id }.map(\.kind) == [.text, .url, .files, .image])
        #expect(rows.first { $0.kind == .files }?.isGroup == true)
        #expect(await history.detail(3)?.0.files.map(\.lastPathComponent) == ["报价单.pdf", "b.txt", "c.txt"])
    }
    @Test func 要跳过的不读数据() async throws {
        let rig = try Rig { $0.excluded = [ExcludedApp(bundleID: "com.example.vault", name: "密码")] }, history = try await rig.start()
        for mark in Screening.marks.union([Screening.remote]) { rig.feed.copy(PasteboardSnapshot(text: "机密"), types: [mark, "public.utf8-plain-text"]); await rig.tick() }
        rig.feed.copy(PasteboardSnapshot(text: "声明的来源在名单里"), source: "com.example.vault"); await rig.tick()
        rig.front.switchTo(nil); await rig.tick()
        rig.feed.copy("来源不明"); await rig.tick()
        rig.front.switchTo("com.example.vault"); await rig.tick()
        rig.feed.copy("名单里的应用"); await rig.tick()
        #expect(rig.feed.board.withLock { $0.dataReads } == 0)
        #expect(try await rig.titles(history) == [] && rig.fakes.notices.shown.isEmpty)
    }
    @Test func 复制后立刻切到名单里的应用就跳过_切到别的照记() async throws {
        let rig = try Rig { $0.excluded = [ExcludedApp(bundleID: "com.example.vault", name: "密码")] }, history = try await rig.start()
        rig.feed.copy("刚复制就切走"); rig.front.switchTo("com.example.vault"); await rig.settle()
        #expect(try await rig.titles(history) == [])
        rig.front.switchTo("com.example.editor"); await rig.tick()
        rig.feed.copy("切到浏览器"); rig.front.switchTo("com.example.browser"); await rig.settle()
        #expect(try await rig.titles(history) == ["切到浏览器"])
    }
    @Test func 读到一半又变了_放弃旧的记下新的() async throws {
        let rig = try Rig(), history = try await rig.start()
        rig.feed.board.withLock { $0.interruption = PasteboardSnapshot(text: "新的") }
        await rig.copy("旧的")
        #expect(try await rig.titles(history) == [])
        await rig.tick()
        #expect(try await rig.titles(history) == ["新的"])
    }
    @Test func 正在入库时又来几次只记最后一次() async throws {
        let stop = Stop(), rig = try Rig(), history = try await rig.start(StoreFaults(beforeCommit: { stop.wait() }))
        rig.feed.copy("一"); rig.clock.tick()
        #expect(await eventually { stop.hasArrived })
        rig.feed.copy("二"); rig.clock.tick()
        rig.feed.copy("三"); rig.clock.tick()
        stop.open(); stop.open()
        await rig.settle()
        #expect(try await Set(rig.titles(history)) == ["一", "三"])
    }
    @Test func 停着的时候的变化恢复后不补() async throws {
        let rig = try Rig(), history = try await rig.start()
        await rig.copy("开始前就在剪贴板里的不算，这条算")
        try history.setPaused(true, from: .menu)
        #expect(rig.clock.timers.isEmpty && rig.front.observers == 0 && rig.labels == [])
        await rig.copy("暂停期间")
        rig.bench.events.send(.locked); rig.bench.events.send(.unlocked)
        #expect(history.state == .paused)   // 解锁不清掉用户的暂停
        try history.setPaused(false, from: .menu)
        await rig.tick()
        for (stopping, starting) in [(SystemEvent.locked, SystemEvent.unlocked), (.willSleep, .didWake)] {
            rig.bench.events.send(stopping)
            #expect(rig.clock.timers.isEmpty && history.state == .locked)
            await rig.copy("锁屏期间")
            rig.bench.events.send(starting)
            await rig.tick()
        }
        rig.feed.board.withLock { $0.access = .denied }
        await rig.copy("被拒期间")
        #expect(history.state == .noAccess && rig.clock.timers.isEmpty)
        rig.feed.board.withLock { $0.access = .allowed }
        rig.front.switchTo("com.example.browser")
        await rig.tick()
        #expect(try await rig.titles(history) == ["开始前就在剪贴板里的不算，这条算"])
        await rig.copy("恢复之后")
        #expect(try await rig.titles(history).count == 2)
    }
    /// 说「正在记录」时采样器一定在跑，反过来也一样。
    private func agrees(_ history: HistoryComponent) -> Bool {
        let says = history.holdings.first?.detail == "正在记录" && history.activities.first?.state == .listening
        return says == (history.sampler?.isRunning == true) && says == (history.state == .recording)
    }
    @Test func 在系统设置里放行后回来就接着记_此前不说在记录() async throws {
        let rig = try Rig()
        rig.feed.board.withLock { $0.access = .denied }
        let history = try await rig.start()
        #expect(history.state == .noAccess && agrees(history) && rig.clock.timers.isEmpty)
        await history.allowAccess()
        rig.front.switchTo("com.apple.systempreferences")
        rig.feed.board.withLock { $0.access = .allowed }
        #expect(history.state == .noAccess && agrees(history))      // 还停在系统设置里，没有在记，也不说在记
        rig.feed.copy("放行之前复制的")
        rig.front.switchTo("com.example.editor")
        #expect(history.state == .recording && agrees(history))
        await rig.copy("回来以后的")
        #expect(try await rig.titles(history) == ["回来以后的"])
        // 收回时也一样，不必等下一次复制。
        rig.feed.board.withLock { $0.access = .denied }
        rig.front.switchTo("com.example.browser")
        #expect(history.state == .noAccess && agrees(history) && rig.clock.timers.isEmpty)
    }
    @Test(arguments: [StoreError.full, .failed]) func 库没开成就不采样也不说在记录_切换应用时再试(error: StoreError) async throws {
        let isBroken = Flag(), rig = try Rig(), history = try rig.make(StoreFaults(open: { () throws(StoreError) in if isBroken.isOn { throw error } }))
        await #expect(throws: error.shown) { _ = try await history.perform(Invocation(action: "clipboard.history.watch", source: .resume)) }
        #expect(history.state == .notOpened(isFull: error == .full) && agrees(history))
        #expect(rig.clock.timers.isEmpty && history.holdings.isEmpty && history.activities.isEmpty && rig.labels == [])
        rig.front.switchTo("com.example.browser"); await rig.settle()
        #expect(history.state == .notOpened(isFull: error == .full) && rig.clock.timers.isEmpty)
        isBroken.isOn = false
        rig.front.switchTo("com.example.editor"); await rig.settle()
        #expect(history.state == .recording && agrees(history))
        await rig.copy("腾出空间以后")
        #expect(try await rig.titles(history) == ["腾出空间以后"])
    }
    /// 记录已经没了，不能说「没有清除」；只是不在记录。失败在开库之前，或建到一半。
    @Test(arguments: [false, true]) func 全部清除后没能重新建库_算已清除_状态照实说(isMidway: Bool) async throws {
        let isBroken = Flag(false), fail: @Sendable () throws(StoreError) -> Void = { () throws(StoreError) in if isBroken.isOn { throw .full } }
        let policy = Policy(keep: nil, count: 1000, megabytes: nil), rig = try Rig { $0.policy = policy }
        let history = try await rig.start(isMidway ? StoreFaults(upgrade: { _ throws(StoreError) in try fail() }) : StoreFaults(open: fail))
        await rig.copy("一")
        rig.feed.copy(Rig.image()); await rig.tick()
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        model.appear()
        #expect(await eventually { model.usage?.count == 2 })
        isBroken.isOn = true
        rig.fakes.prompts.answer = { _ in Answer(button: "all") }
        model.clear()
        #expect(await eventually { history.state == .notOpened(isFull: true) && model.usage?.count == 0 })
        await rig.settle()
        #expect(model.problem == nil && model.stuck == nil && model.state == .notOpened(isFull: true) && model.clearsInStatus)
        #expect(agrees(history) && rig.clock.timers.isEmpty && rig.files("") == [])
        // 已经是空的，再从菜单清除就没有可问的。
        #expect(try await history.summary() == HistorySummary() && rig.fakes.prompts.asked.count == 1)
        _ = try await history.perform(Invocation(action: "clipboard.history.clear", source: .settings))
        #expect(rig.fakes.prompts.asked.count == 1 && history.state == .notOpened(isFull: true))
        isBroken.isOn = false
        rig.bench.events.send(.unlocked); await rig.settle()
        #expect(history.state == .recording && agrees(history) && history.settings.policy == policy)
        #expect(try await history.usage().count == 0)
        await rig.copy("二")
        #expect(try await history.usage().count == 1)
        context.close()
    }
    @Test func 睡眠醒来还锁着就不记() async throws {
        let rig = try Rig(), history = try await rig.start()
        rig.bench.events.send(.locked); rig.bench.events.send(.willSleep); rig.bench.events.send(.didWake)
        #expect(history.state == .locked)
        rig.bench.events.send(.unlocked)
        #expect(history.state == .recording)
        await rig.settle()
    }
    @Test func 没变就不读() async throws {
        let rig = try Rig(); _ = try await rig.start()
        for _ in 0..<100 { rig.clock.tick() }
        await rig.settle()
        #expect(rig.feed.board.withLock { ($0.headerReads, $0.dataReads) } == (0, 0))
        #expect(rig.labels == ["记录剪贴板"] && rig.bench.ledger.entries().allSatisfy { $0.bytes == 0 })
    }
    @Test func 过了七天普通项消失_收藏留下() async throws {
        let rig = try Rig(), history = try await rig.start()
        await rig.copy("普通"); await rig.copy("收藏的")
        try await history.setFavorite(2, true)
        rig.clock.advance(days: 8)
        await rig.tick()
        #expect(try await rig.titles(history) == ["收藏的"])
        #expect(try await history.use("数一数") { store throws(StoreError) in try await store.sweep(HistorySettings().limits, now: .distantPast) } == 0)
        #expect(try await history.summary() == HistorySummary(count: 1, bytes: 9, favorites: 1))
    }
    /// 只剩一条收藏时没有下一个到期时刻；取消它就又有了。
    @Test func 取消收藏后从那时起算_到期照样删() async throws {
        let rig = try Rig(), history = try await rig.start()
        await rig.copy("收藏过的")
        try await history.setFavorite(1, true)
        rig.clock.advance(days: 8); await rig.tick()
        try await history.setFavorite(1, false)
        rig.clock.advance(days: 6); await rig.tick()
        #expect(try await rig.titles(history) == ["收藏过的"])
        rig.clock.advance(days: 2); await rig.tick()
        #expect(try Database(rig.folder.appending(path: "history.sqlite")).query("SELECT count(*) FROM entry") { $0.int(0) } == [0])
    }
    @Test func 收藏占满时不存_原记录不动_只提示一次() async throws {
        let rig = try Rig { $0.policy.count = 100 }, history = try await rig.start()
        for index in 0..<100 { await rig.copy("第\(index)条") }
        for id in Int64(1)...100 { try await history.use("收藏") { store throws(StoreError) in try await store.setFavorite(id, true, HistorySettings().limits, now: .distantPast) } }
        await rig.copy("放不下一"); await rig.copy("放不下二")
        #expect(try await rig.titles(history).count == 100)
        #expect(rig.fakes.notices.shown.map { [$0.title, $0.detail, $0.button] } == [["已复制，但没有存进历史", "收藏占满了 100 条", "管理收藏"]])
        #expect(rig.fakes.notices.press("管理收藏"))
        #expect(rig.panel?.model.onlyFavorites == true && rig.fakes.notices.visible.isEmpty)
        // 腾出一条又存得下了；再满时重新提示。
        try await history.delete(1)
        await rig.copy("放得下"); try await history.setFavorite(try await history.rows(["放得下"], nil, onlyFavorites: false)[0].id, true)
        await rig.copy("又放不下")
        #expect(rig.fakes.notices.shown.count == 2)
    }
    /// 前两条的字节数直接改成 190 与 5 MiB，新图真有 15 MiB。
    @Test func 收藏占满容量时放不下新图_普通的那条还在_A31() async throws {
        let rig = try Rig(), history = try await rig.start()
        rig.feed.copy(Rig.image()); await rig.tick()
        rig.feed.copy(Rig.image(shade: 0.5)); await rig.tick()
        try await history.setFavorite(1, true)
        let database = try Database(rig.folder.appending(path: "history.sqlite"))
        for (id, size) in [(Int64(1), Int64(190)), (2, 5)] { try database.run("UPDATE entry SET bytes = ? WHERE id = ?", .int(size << 20), .int(id)) }
        rig.feed.copy(PasteboardSnapshot(image: PasteboardImage(type: "public.png", data: Rig.png(shade: 1) + Data(count: 15 << 20)))); await rig.tick()
        #expect(try await Set(history.rows([], nil, onlyFavorites: false).map(\.id)) == [1, 2])
        #expect(rig.files("blobs") == ["1.png", "2.png"] && rig.files("thumbs") == ["1.jpg", "2.jpg"] && rig.files("tmp") == [])
        #expect(rig.fakes.notices.shown.map { [$0.title, $0.detail, $0.button] } == [["已复制，但没有存进历史", "收藏占满了 200 MB", "管理收藏"]])
    }
    @Test func 收藏超额时取消一条不会当场删掉() async throws {
        let rig = try Rig { $0.policy.megabytes = 100 }, history = try await rig.start()
        for text in ["一", "二", "三"] { await rig.copy(text) }
        let database = try Database(rig.folder.appending(path: "history.sqlite"))
        try database.run("UPDATE entry SET bytes = ?, favorite = 1", .int(60 << 20))
        try await history.setFavorite(1, false)
        let desk = HistoryDesk(live: history, preferences: rig.preferences, folder: rig.folder)
        #expect(await desk.summary()?.count == 3)
        try await desk.apply { $0.excluded = [ExcludedApp(bundleID: "com.example.vault", name: "密码")] }   // 没动上限，也就没问过用户
        #expect(try await rig.titles(history).count == 3)
    }
    @Test func 写入失败说原因_磁盘满能去清除() async throws {
        let rig = try Rig(), history = try await rig.start(StoreFaults(commit: { () throws(StoreError) in throw .full }))
        await rig.copy("存不下"); await rig.copy("还是存不下")
        let shown = rig.fakes.notices.shown
        #expect(shown.map { [$0.title, $0.detail, $0.button] } == [["没有存进历史", "磁盘已满", "清除历史…"]] && shown[0].stays)
        #expect(rig.fakes.notices.press("清除历史…"))
        #expect(rig.fakes.reveal.targets == [.feature("clipboard", anchor: "clear")])
        #expect(try await rig.titles(history) == [])
    }
    @Test func 迟到的写入作废() async throws {
        typealias Act = @MainActor (Rig, HistoryComponent) async throws -> Void
        let acts: [(String, Act)] = [
            ("暂停", { _, history in try history.setPaused(true, from: .menu) }),
            ("清除", { _, history in try await history.clear(.everything) }),
            ("只清普通项", { _, history in try await history.clear(.unfavorited) }),
            ("删除", { _, history in try await history.delete(1) }),
            ("关闭", { rig, _ in try? await rig.bench.runtime.disable([Rig.id]) }),
        ]
        for (name, act) in acts {
            // 第一条放行，第二条停在提交前。
            let stop = Stop(), rig = try Rig(), history = try await rig.start(StoreFaults(beforeCommit: { stop.wait() }))
            stop.open()
            rig.feed.copy(Rig.image()); await rig.tick()
            rig.feed.copy(Rig.image(shade: 1)); rig.clock.tick()
            #expect(await eventually { stop.count == 2 })
            let acting = Task { try await act(rig, history) }
            for _ in 0..<5 { await Task.yield() }
            stop.open()
            try await acting.value
            await rig.settle()
            try? await rig.bench.runtime.release(Rig.id)
            let store = HistoryStore(folder: rig.folder)
            try await store.open()
            let rows = try await store.rows([], nil, onlyFavorites: false, HistorySettings().limits, now: rig.clock.now)
            #expect(!rows.contains { $0.id == 2 }, "\(name)")
            #expect(rig.files("blobs") == rows.map { "\($0.id).png" } && rig.files("thumbs") == rows.map { "\($0.id).jpg" } && rig.files("tmp") == [], "\(name)")
            await store.close()
        }
    }
}
