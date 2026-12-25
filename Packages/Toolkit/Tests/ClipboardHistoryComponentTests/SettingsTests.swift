@testable import ClipboardHistory
import Contracts
import Foundation
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 一扇门 {
    private func desk(_ rig: Rig, live: HistoryComponent? = nil) -> HistoryDesk {
        HistoryDesk(live: live, preferences: rig.preferences, folder: rig.fakes.folders.existing(.content, of: Rig.id), now: { [clock = rig.clock] in clock.now })
    }
    /// 开着时记下几条，再关掉。
    private func closed(_ count: Int = 3) async throws -> Rig {
        let rig = try Rig(), history = try await rig.start()
        for index in 0..<count { rig.clock.advance(days: 1); await rig.copy("第\(index)天") }
        try await history.setFavorite(1, true)
        try await rig.bench.runtime.disable([Rig.id])
        return rig
    }
    private func isClosed(_ rig: Rig) -> Bool { rig.isDatabaseClosed && rig.bench.instance(HistoryComponent.self) == nil }

    @Test func 没有数据时不建目录也不开库() async throws {
        let rig = try Rig()
        #expect(await desk(rig).summary() == HistorySummary())
        try await desk(rig).clear(.everything)
        await HistoryDesk.maintain(preferences: rig.preferences, folder: nil, now: rig.clock.now)
        #expect(rig.fakes.folders.existing(.content, of: Rig.id) == nil)
    }
    @Test func 关着也能看能清_做完库是关的() async throws {
        let rig = try await closed()
        #expect(await desk(rig).summary() == HistorySummary(count: 3, bytes: 21, favorites: 1) && isClosed(rig))
        try await desk(rig).clear(.unfavorited)
        #expect(await desk(rig).summary()?.count == 1 && isClosed(rig))
        try await desk(rig).clear(.everything)
        #expect(await desk(rig).summary() == HistorySummary() && rig.files("") == [])
    }
    @Test func 关着时的维护只清到期的() async throws {
        let rig = try await closed()
        rig.clock.advance(days: 6.5)
        await HistoryDesk.maintain(preferences: rig.preferences, folder: rig.folder, now: rig.clock.now)
        #expect(isClosed(rig))
        #expect(await desk(rig).summary() == HistorySummary(count: 2, bytes: 14, favorites: 1))   // 第一天是收藏，第二天到期
        rig.clock.advance(days: 30)
        let cancelled = Task { [folder = rig.folder, now = rig.clock.now] in withUnsafeCurrentTask { $0?.cancel() }; await HistoryDesk.maintain(preferences: rig.preferences, folder: folder, now: now) }
        await cancelled.value
        #expect(isClosed(rig))
    }
    @Test func 调低前说得准会删几条_收藏不删() async throws {
        for isLive in [false, true] {
            let rig = try await closed(5)
            var live: HistoryComponent?
            if isLive { live = try await rig.start() }
            let desk = desk(rig, live: live)
            var new = desk.settings(); new.policy.keepAll(1)
            #expect(try await desk.impact(of: new) == HistoryDesk.Impact(removed: 2, favoritesExceed: false), "\(isLive)")   // 第五天刚记，第四天正好满一天，第二三天过了，第一天是收藏
            let before = try #require(await desk.summary()?.count)
            try await desk.apply { $0.policy.keepAll(1) }
            #expect(await desk.summary()?.count == before - 2 && rig.saved.policy == Policy(keep: 1), "\(isLive)")
            #expect(await desk.summary()?.favorites == 1)
        }
    }
    @Test func 改了设置迟到的旧写入作废_提示也重新算() async throws {
        let stop = Stop(), rig = try Rig(), history = try await rig.start(StoreFaults(beforeCommit: { stop.wait() }))
        rig.feed.copy("按旧上限"); rig.clock.tick()
        #expect(await eventually { stop.hasArrived })
        let applying = Task { try await history.apply { $0.policy.count = 100 } }
        for _ in 0..<5 { await Task.yield() }
        stop.open()
        try await applying.value
        #expect(try await rig.titles(history) == [] && history.settings.policy == Policy(count: 100))
    }
    /// 菜单里点了别的动作，实例已经在，后台恢复还没轮到。
    @Test func 有实例但没开过库_说好要删的照样删() async throws {
        let rig = try Rig()
        let store = HistoryStore(folder: try rig.fakes.folders.make(.content, for: Rig.id))
        try await store.open()
        for index in 0..<103 { _ = try await store.ingest(.text("第\(index)条", rich: [:]), rig.saved.limits, now: rig.clock.now, generation: 0) }
        await store.close()
        let history = try rig.make(), desk = desk(rig, live: history)
        var new = desk.settings(); new.policy.count = 100
        #expect(try await desk.impact(of: new).removed == 3)
        try await desk.apply { $0.policy.count = 100 }
        #expect(history.state == .closed && history.settings.policy == Policy(count: 100) && rig.saved.policy == Policy(count: 100))
        #expect(await desk.summary()?.count == 100 && rig.isDatabaseClosed)
    }
    /// 启动后头几秒：说了要用库，库却还没开好。
    @Test func 正在开库时调低上限_等它开好再改_说好要删的照样删() async throws {
        let stop = Stop(), rig = try Rig()
        let store = HistoryStore(folder: try rig.fakes.folders.make(.content, for: Rig.id))
        try await store.open()
        for index in 0..<103 { _ = try await store.ingest(.text("第\(index)条", rich: [:]), rig.saved.limits, now: rig.clock.now, generation: 0) }
        await store.close()
        let history = try rig.make(StoreFaults(open: { stop.wait() })), desk = desk(rig, live: history), starting = Task { try await history.begin() }
        #expect(await eventually { stop.hasArrived } && history.isReady && !history.isOpen)
        let applying = Task { try await desk.apply { $0.policy.count = 100 } }
        for _ in 0..<5 { await Task.yield() }
        #expect(rig.saved.policy == Policy())      // 库还没开好，先不改
        stop.open()
        try await starting.value; try await applying.value
        #expect(rig.saved.policy == Policy(count: 100) && history.settings.policy == Policy(count: 100))
        #expect(try await rig.titles(history).count == 100)
    }
    @Test func 库没开成时调低上限_什么也不改() async throws {
        let isBroken = Flag(), rig = try Rig(), history = try rig.make(StoreFaults(open: { () throws(StoreError) in if isBroken.isOn { throw .full } }))
        _ = try? await history.begin()
        let desk = desk(rig, live: history)
        await #expect(throws: ActionError.failed(.diskFull, "磁盘已满")) { try await desk.apply { $0.policy.keepAll(1) } }
        #expect(rig.saved.policy == Policy(keep: 7) && history.settings.policy == Policy(keep: 7))
        // 与上限无关的照样能改。
        try await desk.apply { $0.excluded = [ExcludedApp(bundleID: "com.example.vault", name: "密码")] }
        #expect(rig.saved.excluded.count == 1)
        isBroken.isOn = false
        try await desk.apply { $0.policy.keepAll(1) }
        #expect(rig.saved.policy == Policy(keep: 1) && history.isOpen)
    }
    /// 改策略已经交给存储，照样写成，不能说没做成；没删的记着，偏好没来得及写，都在下次开库补上。
    @Test func 改到一半被停用_设置算数_没删的以后接着删() async throws {
        let stop = Stop(), rig = try Rig()
        let history = try await rig.start(StoreFaults(log: { if $0.hasPrefix("UPDATE policy SET keep") { stop.wait() } }))
        for index in 0..<103 { rig.feed.copy("第\(index)条"); await rig.tick() }
        let desk = desk(rig, live: history), applying = Task { try await desk.apply { $0.policy.count = 100 } }
        #expect(await eventually { stop.hasArrived })
        #expect(rig.saved.policy == Policy())       // 库还没写成，偏好不先动
        let closing = Task { try await rig.bench.runtime.disable([Rig.id]) }
        #expect(await eventually { rig.clock.timers.isEmpty })      // 收尾开始了
        stop.open()
        try await applying.value; try await closing.value
        #expect(isClosed(rig))
        let database = try Database(rig.folder.appending(path: "history.sqlite"))
        #expect(try database.query("SELECT max_count, unfinished, (SELECT count(*) FROM entry) FROM policy") { [$0.int(0), $0.int(1), $0.int(2)] } == [[100, 1, 103]])
        await HistoryDesk.maintain(preferences: rig.preferences, folder: rig.folder, now: rig.clock.now)
        #expect(try database.query("SELECT unfinished, (SELECT count(*) FROM entry) FROM policy") { [$0.int(0), $0.int(1)] } == [[0, 100]])
        #expect(rig.saved.policy == Policy(count: 100))
        #expect(await self.desk(rig).summary()?.count == 100)
    }
    @Test func 写不进库就什么都不改() async throws {
        let rig = try Rig(), history = try await rig.start()
        try await history.use("库突然没了") { store throws(StoreError) in await store.close() }
        await #expect(throws: ActionError.self) { try await history.apply { $0.policy.count = 100; $0.isPaused = true } }
        #expect(rig.saved.policy == Policy() && history.settings.policy == Policy() && !rig.saved.isPaused)
    }
    @Test(arguments: [false, true]) func 策略写进库就算生效_没删成也不退回(isLive: Bool) async throws {
        let rig = try await closed(5), database = try Database(rig.folder.appending(path: "history.sqlite"))
        try database.execute("CREATE TRIGGER jam BEFORE DELETE ON entry BEGIN SELECT RAISE(ABORT, 'x'); END")
        let live = isLive ? try await rig.start() : nil
        try await desk(rig, live: live).apply { $0.policy.keepAll(1); $0.isPaused = true }
        #expect(rig.saved.policy == Policy(keep: 1) && rig.saved.isPaused)
        #expect(try database.query("SELECT keep_text FROM policy") { $0.int(0) } == [1])
        #expect(try database.query("SELECT count(*) FROM entry") { $0.int(0) } == [5])
        try database.execute("DROP TRIGGER jam")
        #expect(await desk(rig, live: live).summary()?.count == 3)      // 以后接着删
    }
    @Test func 正在停止时改上限与清除_什么也不动() async throws {
        let stop = Stop(), rig = try Rig(), history = try await rig.start()
        await rig.copy("留着的")
        let blocking = Task { try await history.use("挡住") { _ throws(StoreError) in stop.wait() } }
        #expect(await eventually { stop.hasArrived })
        let closing = Task { try await rig.bench.runtime.disable([Rig.id]) }
        #expect(await eventually { rig.bench.runtime.state(of: Rig.id) == .stopping })
        let desk = desk(rig, live: history), old = rig.saved
        await #expect(throws: ActionError.disabled(Rig.id)) { try await desk.apply { $0.policy.count = 100 } }
        await #expect(throws: ActionError.disabled(Rig.id)) { try await desk.apply { $0.excluded = [] } }
        await #expect(throws: ActionError.disabled(Rig.id)) { try await desk.clear(.everything) }
        await #expect(throws: ActionError.disabled(Rig.id)) { _ = try await desk.impact(of: old) }
        stop.open()
        try await closing.value
        _ = try? await blocking.value
        #expect(rig.saved == old)
        #expect(await self.desk(rig).summary()?.count == 1)
    }
    @Test func 短暂开着库时组件开起来_等它关了再开_排在后面的转给实例() async throws {
        let rig = try await closed()
        await Turn.take(rig.folder)     // 设置区正开着库
        let history = try rig.make(), starting = Task { try await history.begin() }
        for _ in 0..<5 { await Task.yield() }
        #expect(!history.isReady && history.state == .closed)
        let desk = desk(rig, live: history), clearing = Task { try await desk.clear(.everything) }
        for _ in 0..<5 { await Task.yield() }
        Turn.pass(rig.folder)
        try await starting.value
        try await clearing.value
        #expect(history.state == .recording)
        await rig.copy("之后的")
        try await rig.bench.runtime.disable([Rig.id])
        // 清空时没有绕开实例去删它开着的文件，之后记的还在盘上。
        #expect(try await rig.titles(rig.start()) == ["之后的"])
    }
    @Test func 等着开库时被停用_轮到了也不再开() async throws {
        let rig = try await closed()
        await Turn.take(rig.folder)
        let history = try rig.make(), starting = Task { try await history.begin() }
        for _ in 0..<5 { await Task.yield() }
        try await rig.bench.runtime.disable([Rig.id])
        Turn.pass(rig.folder)
        await #expect(throws: ActionError.disabled(Rig.id)) { try await starting.value }
        #expect(!history.isReady && isClosed(rig) && rig.labels == [])
    }
    @Test func 设置读不出来按没同意处理() async throws {
        let rig = try Rig()
        try rig.preferences.save(["乱的"])
        #expect(HistoryDesk.load(rig.preferences) == HistorySettings())
        #expect(!HistoryComponent.wantsResume(ResumeProbe(preferences: rig.preferences) { _ in nil }))
    }
}

@MainActor @Suite struct 开启前确认 {
    @Test func 照画板问一次_同意才记() async throws {
        let rig = try Rig(consented: false), context = rig.bench.settingsContext(for: Rig.id)
        #expect(await !HistoryConsent.confirm(context))
        let question = try #require(rig.fakes.prompts.asked.first)
        #expect(question.rows.map(\.title) == ["记录", "跳过", "保存", "注意"])
        #expect(question.rows.map(\.text) == ["文本、网址、图片、文件", "标为机密、来源不明的内容", "最多 500 条、200 MB", "没标为机密的密码也会记下，复制前先暂停\n连续快速复制可能漏记"])
        #expect(question.choice?.label == "保存" && question.choice?.options.map(\.title) == ["1 天", "7 天", "30 天"] && question.choice?.selected == "7")
        #expect(question.buttons.map(\.title) == ["取消", "开始记录"] && question.buttons.map(\.role) == [.cancel, .primary])
        #expect(rig.feed.board.withLock { $0.headerReads } == 0 && rig.saved.consentedAt == nil)
        rig.fakes.prompts.answer = { _ in Answer(button: "start", choice: "1") }
        #expect(await HistoryConsent.confirm(context))
        #expect(rig.saved.policy == Policy(keep: 1) && rig.saved.consentedAt == rig.clock.now && rig.feed.board.withLock { $0.dataReads } == 1)
        // 关了再开不重问。
        #expect(await HistoryConsent.confirm(context) && rig.fakes.prompts.asked.count == 2)
        context.close()
    }
    @Test func 试读不碰标了机密的() async throws {
        let rig = try Rig(consented: false)
        rig.feed.copy(PasteboardSnapshot(text: "密码"), types: ["org.nspasteboard.ConcealedType"])
        rig.fakes.prompts.answer = { _ in Answer(button: "start", choice: "7") }
        #expect(await HistoryConsent.confirm(rig.bench.settingsContext(for: Rig.id)))
        #expect(rig.feed.board.withLock { $0.dataReads } == 0)
    }
}

@MainActor @Suite struct 设置区 {
    private func settled(_ model: HistorySettingsModel, _ rig: Rig, _ condition: @MainActor () -> Bool) async -> Bool { await rig.settle(); return await eventually(condition) }

    /// 像设置页那样出现过的模型。
    private func appeared(_ context: SettingsContext, counts: Bool = true) -> HistorySettingsModel {
        let model = HistorySettingsModel(context, counts: counts)
        model.appear()
        return model
    }

    /// SwiftUI 每重画一次都会造一个再丢掉。
    @Test func 造模型什么也不做_状态行不为条数开库() async throws {
        let rig = try Rig(), history = try await rig.start()
        await rig.copy("一")
        rig.feed.board.withLock { $0.access = .denied }
        let live = rig.bench.settingsContext(for: Rig.id), unseen = HistorySettingsModel(live)
        await rig.settle()
        #expect(history.state == .recording && unseen.summary == nil && unseen.state == .recording)   // 没有复查权限，也没有统计
        live.close()
        try await rig.bench.runtime.disable([Rig.id])
        rig.clock.advance(days: 30)
        func stored() throws -> Int64? { try Database(rig.folder.appending(path: "history.sqlite")).query("SELECT count(*) FROM entry") { $0.int(0) }.first }
        let context = rig.bench.settingsContext(for: Rig.id), section = HistorySettingsModel(context), status = appeared(context, counts: false)
        for _ in 0..<50 { await Task.yield() }
        #expect(try stored() == 1 && status.summary == nil)
        section.appear()
        #expect(await eventually { section.summary == HistorySummary() })
        #expect(try stored() == 0)      // 出现了才清到期的
        context.close()
    }
    @Test func 询问开着时按了暂停_确认后仍是暂停() async throws {
        let rig = try Rig(), history = try await rig.start()
        await rig.copy("旧的")
        rig.clock.advance(days: 2)
        let context = rig.bench.settingsContext(for: Rig.id), model = appeared(context), window = Gate()
        rig.fakes.prompts.window = window
        rig.fakes.prompts.answer = { _ in Answer(button: "change") }
        model.change(to: "1 天") { $0.policy.keepAll(1) }
        #expect(await eventually { window.arrivals == 1 })
        try history.setPaused(true, from: .hotkey)
        window.open()
        #expect(await settled(model, rig) { rig.saved.policy == Policy(keep: 1) && model.settings.policy == Policy(keep: 1) })
        #expect(rig.saved.isPaused && rig.saved.consentedAt != nil && history.settings == rig.saved)
        #expect(history.state == .paused && model.state == .paused && rig.clock.timers.isEmpty)
        context.close()
    }
    @Test func 设置区发起的活儿没做完时关闭_等它结束再收尾() async throws {
        let stop = Stop(), rig = try Rig(), history = try await rig.start(), context = rig.bench.settingsContext(for: Rig.id), model = appeared(context)
        await rig.copy("一")
        #expect(await settled(model, rig) { model.summary?.count == 1 })
        let counting = Task { try await history.use("统计历史") { _ throws(StoreError) in stop.wait() } }
        #expect(await eventually { stop.hasArrived })
        let closing = Task { try await rig.bench.runtime.disable([Rig.id]) }
        #expect(await eventually { rig.bench.runtime.state(of: Rig.id) == .stopping })
        model.reload()
        for _ in 0..<5 { await Task.yield() }      // 别挡太久：这段时间算在停用的宽限里
        #expect(model.summary?.count == 1 && model.summary?.isUnreadable == false)     // 正在停止不是读不出来
        // 组件一没，设置模型就会重新统计，短暂开一次库。这里要看的是旧实例关没关，先让它不再听。
        context.close()
        stop.open()
        try await closing.value
        await #expect(throws: ActionError.self) { try await counting.value }
        #expect(rig.labels == [])
        #expect(rig.isDatabaseClosed)
    }
    /// 用库的活儿刚发起、还没轮到它碰库，停用就来了：先关库的话，它随后会把库又打开，再也没人关。
    @Test(arguments: [false, true]) func 用库的活儿还没碰到库就停用_等它做完才关(isOpening: Bool) async throws {
        let rig = try Rig(), history = try await rig.start(), window = Gate()
        await rig.copy("一")
        let using = Task {
            try await history.use("还没轮到") { store throws(StoreError) in
                await window.wait()
                if isOpening { try await store.open() } else { _ = try await store.rows([], nil, onlyFavorites: false, HistorySettings().limits, now: .now) }
            }
        }
        #expect(await eventually { window.arrivals == 1 })
        let closing = Task { try await rig.bench.runtime.disable([Rig.id]) }
        #expect(await eventually { rig.bench.runtime.state(of: Rig.id) == .stopping })
        for _ in 0..<20 { try await Task.sleep(for: .milliseconds(5)) }     // 不等它的话，这段时间早已关完
        #expect(rig.bench.runtime.state(of: Rig.id) == .stopping)
        window.open()
        try await closing.value
        await #expect(throws: ActionError.disabled(Rig.id)) { try await using.value }
        #expect(rig.isDatabaseClosed && rig.labels == [])
    }
    /// 询问开着时组件开始停止，又停不下来。
    @Test(arguments: [false, true]) func 确认时组件还没停下来_什么也不改_说一句(isClearing: Bool) async throws {
        let stop = Stop(), rig = try Rig(), history = try await rig.start(), context = rig.bench.settingsContext(for: Rig.id), model = appeared(context), window = Gate()
        await rig.copy("旧的")
        rig.clock.advance(days: 2)
        rig.fakes.prompts.window = window
        rig.fakes.prompts.answer = { _ in Answer(button: isClearing ? "all" : "change") }
        if isClearing { model.clear() } else { model.change(to: "1 天") { $0.policy.keepAll(1) } }
        #expect(await eventually { window.arrivals == 1 })
        let blocking = Task { try await history.use("挡住") { _ throws(StoreError) in stop.wait() } }
        #expect(await eventually { stop.hasArrived })
        let closing = Task { try await rig.bench.runtime.disable([Rig.id]) }
        #expect(await eventually { rig.bench.runtime.state(of: Rig.id) == .stopping })
        window.open()
        #expect(await eventually { model.problem == (isClearing ? "没有清除：历史还没停下来" : "没有更改：历史还没停下来") }, "\(model.problem ?? "")")
        #expect(rig.saved.policy == Policy(keep: 7) && model.settings.policy == Policy(keep: 7))
        if isClearing {     // 还没停下来就按，连问都不问
            model.clear()
            for _ in 0..<20 { await Task.yield() }
            #expect(rig.fakes.prompts.asked.count == 1 && model.problem == "没有清除：历史还没停下来")
        }
        context.close()
        stop.open()
        try await closing.value
        _ = try? await blocking.value
        #expect(try await rig.titles(rig.start()) == ["旧的"])
    }
    @Test func 库没开成时状态行说原因_能重试() async throws {
        let isBroken = Flag(), rig = try Rig(), history = try rig.make(StoreFaults(open: { () throws(StoreError) in if isBroken.isOn { throw .full } }))
        _ = try? await history.perform(Invocation(action: "clipboard.history.watch", source: .resume))
        let context = rig.bench.settingsContext(for: Rig.id), model = appeared(context)
        #expect(await settled(model, rig) { model.state == .notOpened(isFull: true) } && model.summary == nil)
        model.retry()
        #expect(await settled(model, rig) { model.state == .notOpened(isFull: true) } && model.problem == nil)   // 状态行自己写着原因
        model.change(to: "1 天") { $0.policy.keepAll(1) }
        #expect(await settled(model, rig) { model.problem == "没有更改：磁盘已满" && model.settings.policy == Policy(keep: 7) } && rig.saved.policy == Policy(keep: 7))
        isBroken.isOn = false
        model.retry()
        #expect(await settled(model, rig) { model.state == .recording && model.problem == nil && model.summary == HistorySummary() })
        context.close()
    }
    @Test func 调低先问_取消就退回原来的档位() async throws {
        let rig = try Rig(), history = try await rig.start()
        for text in ["一", "二", "三"] { await rig.copy(text) }
        rig.clock.advance(days: 2)
        await rig.copy("今天的")
        let context = rig.bench.settingsContext(for: Rig.id), model = appeared(context)
        #expect(await settled(model, rig) { model.summary?.count == 4 })
        #expect(model.isEnabled && model.state == .recording)
        model.change(to: "1 天") { $0.policy.keepAll(1) }
        #expect(model.settings.policy == Policy(keep: 1))
        #expect(await settled(model, rig) { rig.fakes.prompts.asked.count == 1 && model.settings.policy == Policy(keep: 7) })
        let question = try #require(rig.fakes.prompts.asked.first)
        #expect(question.title == "只保存 1 天？" && question.detail == "会立即删除 3 条更早的记录，收藏不受影响。" && question.buttons.map(\.title) == ["取消", "删除并更改"])
        rig.fakes.prompts.answer = { _ in Answer(button: "change") }
        model.change(to: "1 天") { $0.policy.keepAll(1) }
        #expect(await settled(model, rig) { model.summary?.count == 1 && model.settings.policy == Policy(keep: 1) })
        // 不会删东西的更改不问。
        model.change(to: "30 天") { $0.policy.keepAll(30) }
        #expect(await settled(model, rig) { rig.saved.policy == Policy(keep: 30) } && rig.fakes.prompts.asked.count == 2)
        #expect(history.settings == rig.saved)
        context.close()
    }
    @Test func 收藏超过新上限时多说一句() async throws {
        let rig = try Rig(), _ = try await rig.start()
        _ = await HistoryQuestions.lower(to: "100 条", .init(removed: 96, favoritesExceed: true), rig.fakes.prompts.service(for: rig.bench.ledger.host))
        #expect(rig.fakes.prompts.asked[0].title == "只保存 100 条？")
        #expect(rig.fakes.prompts.asked[0].detail == "会立即删除 96 条更早的记录，收藏不受影响。收藏已经超过这个上限，新复制的内容不会存进历史。")
    }
    @Test func 不记录的应用() async throws {
        let rig = try Rig(), _ = try await rig.start(), context = rig.bench.settingsContext(for: Rig.id), model = appeared(context)
        #expect(await settled(model, rig) { model.running.map(\.name) == ["备忘录", "文本编辑"] })
        model.exclude(model.running[0])
        #expect(await settled(model, rig) { rig.saved.excluded.map(\.name) == ["备忘录"] && model.running.map(\.name) == ["文本编辑"] })
        rig.fakes.files.onPick = { _ in URL(filePath: "/Applications/密码.app") }
        model.pickApp()
        #expect(await settled(model, rig) { rig.saved.excluded.count == 2 })
        rig.fakes.files.onPick = { _ in URL(filePath: "/tmp/不是应用.txt") }
        model.pickApp()
        #expect(await settled(model, rig) { model.problem == "这个应用加不进来" })
        model.include(model.settings.excluded[0])
        #expect(await settled(model, rig) { rig.saved.excluded.map(\.bundleID) == ["com.example.picked"] })
        rig.front.switchTo("com.example.picked"); await rig.tick()
        rig.feed.copy("名单里的"); await rig.tick()
        #expect(await settled(model, rig) { model.summary?.count == 0 })
        context.close()
    }
    @Test func 关着时不创建实例_仍能清除() async throws {
        let rig = try Rig(), _ = try await rig.start()
        await rig.copy("留下的")
        try await rig.bench.runtime.disable([Rig.id])
        let context = rig.bench.settingsContext(for: Rig.id), model = appeared(context)
        #expect(await settled(model, rig) { model.summary?.count == 1 })
        #expect(!model.isEnabled && model.state == nil && rig.bench.instance(HistoryComponent.self) == nil)
        rig.fakes.prompts.answer = { _ in Answer(button: "all") }
        model.clear()
        #expect(await settled(model, rig) { model.summary?.count == 0 })
        #expect(rig.fakes.prompts.asked.first?.detail == "共 1 条。删除后无法找回。")
        context.close()
    }
    /// 询问开着时，快捷键或菜单照样能把组件开起来。
    @Test func 询问清除时组件开了起来_清的是它手里的库() async throws {
        let rig = try Rig(), _ = try await rig.start()
        await rig.copy("以前的")
        try await rig.bench.runtime.disable([Rig.id])
        let context = rig.bench.settingsContext(for: Rig.id), model = appeared(context), window = Gate()
        rig.fakes.prompts.window = window
        rig.fakes.prompts.answer = { _ in Answer(button: "all") }
        model.clear()
        #expect(await eventually { window.arrivals == 1 })
        let history = try await rig.start()
        window.open()
        #expect(await settled(model, rig) { model.summary?.count == 0 })
        #expect(try await rig.titles(history) == [])
        await rig.copy("之后的")
        #expect(try await rig.titles(history) == ["之后的"])
        context.close()
        // 真的写在盘上，不是写进已经被删掉的文件。
        try await rig.bench.runtime.disable([Rig.id])
        #expect(try await rig.titles(rig.start()) == ["之后的"])
    }
    @Test func 询问改上限时组件开了起来_改的是它手里的设置() async throws {
        let rig = try Rig(), _ = try await rig.start()
        await rig.copy("以前的")
        try await rig.bench.runtime.disable([Rig.id])
        rig.clock.advance(days: 2)
        let context = rig.bench.settingsContext(for: Rig.id), model = appeared(context), window = Gate()
        rig.fakes.prompts.window = window
        rig.fakes.prompts.answer = { _ in Answer(button: "change") }
        model.change(to: "1 天") { $0.policy.keepAll(1) }
        #expect(await eventually { window.arrivals == 1 })
        let history = try await rig.start()
        window.open()
        #expect(await settled(model, rig) { rig.saved.policy == Policy(keep: 1) && model.summary?.count == 0 })
        #expect(history.settings == rig.saved)
        context.close()
    }
    @Test func 暂停继续与去允许() async throws {
        let rig = try Rig(), history = try await rig.start(), context = rig.bench.settingsContext(for: Rig.id), model = appeared(context)
        model.setPaused(true)
        #expect(await settled(model, rig) { model.state == .paused } && history.state == .paused && rig.fakes.notices.shown.isEmpty)
        model.setPaused(false)
        #expect(await settled(model, rig) { model.state == .recording })
        rig.feed.board.withLock { $0.access = .denied }
        history.refresh()
        #expect(model.state == .noAccess)
        model.allowAccess()
        #expect(await settled(model, rig) { rig.feed.board.withLock { $0.openedSettings } == 1 })
        context.close()
    }
}
