@testable import ClipboardHistory
import Contracts
import Foundation
import Synchronization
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
        #expect(await eventually { desk.cleaning == nil })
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
        #expect(await eventually { desk.cleaning == nil })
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
        #expect(await eventually { self.desk(rig, live: live).cleaning == nil } && desk(rig, live: live).cleaningFailure == nil)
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
        #expect(question.choice?.label == "保存" && question.choice?.options.map(\.title) == ["1 天", "7 天", "30 天", "90 天", "1 年", "不限时间"] && question.choice?.selected == "7")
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
        #expect(await settled(model, rig) { model.summary?.count == 1 && model.progress == nil && model.settings.policy == Policy(keep: 1) })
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

/// 设置区的「占用空间」与清理：预览、开始、进度、停止，开着关着同一套。没让出目录的话会一直等，限时才说得出是哪一条。
@MainActor @Suite(.timeLimit(.minutes(1))) struct 占用与清理 {
    private func desk(_ rig: Rig, live: HistoryComponent? = nil) -> HistoryDesk {
        HistoryDesk(live: live ?? rig.bench.instance(HistoryComponent.self), preferences: rig.preferences, folder: rig.fakes.folders.existing(.content, of: Rig.id), now: { [clock = rig.clock] in clock.now })
    }
    private func raw(_ rig: Rig, _ sql: String) throws -> Int64? { try Database(rig.folder.appending(path: "history.sqlite")).query(sql) { $0.int(0) }.first }
    private func count(_ rig: Rig) throws -> Int64? { try raw(rig, "SELECT count(*) FROM entry") }
    /// 库里这么多条文字，编号越小越旧。关着；给了故障就两边都用它。
    private func rig(_ count: Int = 1600, _ policy: Policy = Policy(keep: nil, count: nil, megabytes: nil), faults: StoreFaults = StoreFaults()) async throws -> Rig {
        let rig = try Rig { $0.policy = policy }, store = HistoryStore(folder: try rig.fakes.folders.make(.content, for: Rig.id))
        try await store.open(policy)
        await store.close()
        try Database(rig.folder.appending(path: "history.sqlite")).execute("""
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < \(count))
            INSERT INTO entry(kind, hash, title, search, body, bytes, copied_at, created_at) SELECT 1, randomblob(32), '第' || i || '条', '内容', hex(zeroblob(2000)), 10, \(rig.clock.now.timeIntervalSince1970) - (\(count) - i) - 1, 0 FROM n
            """)
        HistoryDesk.faults[rig.folder.path] = faults
        return rig
    }
    /// 停在每批之后，直到放行。
    private func paused(at gate: Gate) -> StoreFaults { StoreFaults(pause: { if $0 == .batch { await gate.wait() } }) }
    private let texts = Cleanup(kinds: [.text])
    private func finished(_ rig: Rig) async -> Bool { await eventually { self.desk(rig).cleaning == nil } }

    // MARK: 占用

    @Test(arguments: [false, true]) func 占用按类型分开_合计是磁盘上实际占的(isLive: Bool) async throws {
        let rig = try Rig(), history = try await rig.start()
        #expect(await desk(rig).usage()?.count == 0)
        await rig.copy("一"); await rig.copy("二")
        rig.feed.copy(Rig.image()); await rig.tick()
        try await history.setFavorite(1, true)
        if !isLive { try await rig.bench.runtime.disable([Rig.id]) }
        let usage = try #require(await desk(rig).usage())
        let files = try ["blobs/3.png", "thumbs/3.jpg"].reduce(0) { try $0 + Data(contentsOf: rig.folder.appending(path: $1)).count }
        #expect(usage.kinds == [.text: Quota.Sum(count: 2, bytes: 6), .image: Quota.Sum(count: 1, bytes: files)] && usage.favorites == 1 && usage.count == 3)
        #expect(usage.bytes == files + 6 + usage.index && usage.index > 0)
        #expect(await desk(rig).summary() == usage.summary && usage.summary == HistorySummary(count: 3, bytes: files + 6, favorites: 1))
        #expect(isLive || rig.isDatabaseClosed)
    }
    @Test func 没有库是零_读不出来说读不出来_没有名单可删() async throws {
        let rig = try Rig()
        #expect(await desk(rig).usage() == Usage())
        #expect(try await desk(rig).preview(texts).count == 0 && desk(rig).cleaning == nil)
        _ = try rig.fakes.folders.make(.content, for: Rig.id)
        try Data("不是库".utf8).write(to: rig.folder.appending(path: "history.sqlite"))
        #expect(await desk(rig).usage()?.isUnreadable == true)
        await #expect(throws: StoreError.unreadable.shown) { _ = try await desk(rig).preview(texts) }
        // 出错也不占着目录。
        #expect(await desk(rig).usage()?.isUnreadable == true)
    }

    // MARK: 清理，开着关着各一遍

    @Test(arguments: [false, true]) func 清完条数对得上_换个设置页看到同一份进度_库文件变小(isLive: Bool) async throws {
        let gate = Gate(), rig = try await rig(1600, faults: paused(at: gate)), file = rig.folder.appending(path: "history.sqlite").path
        if isLive { _ = try await rig.start(paused(at: gate)); await rig.settle() }
        let plan = try await desk(rig).preview(texts), changes = Mutex(0), watching = HistoryDesk.progress.observe { changes.withLock { $0 += 1 } }
        #expect(plan.count == 1600 && plan.bytes == 16000)
        func size() throws -> Int { try FileManager.default.attributesOfItem(atPath: file)[.size] as? Int ?? 0 }
        let before = try size()
        try desk(rig).clean(plan)
        #expect(desk(rig).cleaning?.done == 0)      // 一点就有，不用等
        #expect(await eventually { gate.arrivals == 1 })
        // 每次都是新造的一个。
        let cleaning = try #require(desk(rig).cleaning)
        #expect(cleaning.done == 500 && cleaning.total == 1600 && cleaning.canStop && changes.withLock { $0 } >= 2)
        #expect(throws: ActionError.busy(Rig.id, nil)) { try desk(rig).clean(plan) }
        gate.open()
        #expect(await finished(rig))
        await rig.settle()
        #expect(try cleaning.done == 1600 && count(rig) == 0 && desk(rig).cleaningFailure == nil && size() < before / 5)
        #expect(isLive || rig.isDatabaseClosed)
        watching.cancel()
    }
    @Test(arguments: [false, true]) func 点停止_做完这一批就停_剩下的以后也不删(isLive: Bool) async throws {
        let gate = Gate(), rig = try await rig(1600, faults: paused(at: gate))
        if isLive { _ = try await rig.start(paused(at: gate)); await rig.settle() }
        try desk(rig).clean(await desk(rig).preview(texts))
        #expect(await eventually { gate.arrivals == 1 })
        desk(rig).cleaning?.stop()
        gate.open()
        #expect(await finished(rig))
        #expect(try count(rig) == 1100 && desk(rig).cleaningFailure == nil)
        if isLive { try await rig.bench.runtime.disable([Rig.id]) }
        await HistoryDesk.maintain(preferences: rig.preferences, folder: rig.folder, now: rig.clock.now)
        _ = try await rig.start()
        await rig.settle()
        #expect(try count(rig) == 1100)
    }
    /// 记录途中之外的那种磁盘已满：删到一半写不下日志。
    @Test(arguments: [false, true]) func 清理途中磁盘已满_说得出来_清除做得成(isLive: Bool) async throws {
        let gate = Gate(), isFull = Flag(false)
        let faults = StoreFaults(commit: { () throws(StoreError) in if isFull.isOn { throw .full } }, pause: { if $0 == .batch { await gate.wait() } })
        let rig = try await rig(1600, faults: faults)
        if isLive { _ = try await rig.start(faults); await rig.settle() }
        try desk(rig).clean(await desk(rig).preview(texts))
        #expect(await eventually { gate.arrivals == 1 })
        isFull.isOn = true
        gate.open()
        #expect(await finished(rig))
        #expect(try desk(rig).cleaningFailure == .failed(.diskFull, "磁盘已满") && count(rig) == 1100)
        #expect(await desk(rig).usage()?.count == 1100)
        try await desk(rig).clear(.everything)
        #expect(await desk(rig).usage()?.count == 0 && desk(rig).cleaningFailure == nil)
    }
    /// 只删未收藏的：写不下日志时先删图片的文件腾地方；腾不出来的照实说，一条不少。
    @Test(arguments: [false, true], [HistoryKind.image, .text]) func 磁盘已满时只删未收藏的_图片做得成_文字说原因(isLive: Bool, kind: HistoryKind) async throws {
        let isFull = Flag(false), folder = Mutex<URL?>(nil), faults = StoreFaults(commit: { () throws(StoreError) in
            let left = folder.withLock { $0 }.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.appending(path: "blobs").path) } ?? []
            if isFull.isOn, left.isEmpty || left.contains("2.png") { throw .full }
        })
        let rig = try await rig(3, faults: faults), names = ["1.png", "2.png", "3.png"]
        folder.withLock { $0 = rig.folder }
        try Database(rig.folder.appending(path: "history.sqlite")).execute("UPDATE entry SET kind = \(kind.rawValue), ext = 'png', favorite = (id = 1)")
        if isLive { _ = try await rig.start(faults); await rig.settle() }
        if kind == .image { for name in names { try Data().write(to: rig.folder.appending(path: "blobs/\(name)")) } }
        isFull.isOn = true
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        rig.fakes.prompts.answer = { _ in Answer(button: "rest") }
        model.clear()
        if kind == .image {
            #expect(await eventually { (try? self.count(rig)) == 1 })
            #expect(rig.files("blobs") == ["1.png"] && model.problem == nil)
        } else {
            #expect(await eventually { model.problem == "没有清除：磁盘已满" })
            #expect(try count(rig) == 3)
        }
        #expect(try raw(rig, "SELECT id FROM entry WHERE favorite = 1") == 1)
        await rig.settle()
        context.close()
    }
    /// 磁盘腾出来之后写成过一次，就不再说磁盘已满；没写成的、别的原因的都留着。
    @Test(arguments: ["存一条", "改紧", "关着改紧", "关着到期", "只删未收藏的"], [StoreError.full, .failed]) func 没清理完的原因_写成一次之后(how: String, error: StoreError) async throws {
        let isBroken = Flag(), isLive = !how.hasPrefix("关着"), policy = Policy(keep: how == "关着到期" ? 7 : nil, count: nil, megabytes: nil)
        let rig = try await rig(3, policy, faults: StoreFaults(commit: { () throws(StoreError) in if isBroken.isOn { throw error } }))
        if isLive { _ = try await rig.start(StoreFaults(commit: { () throws(StoreError) in if isBroken.isOn { throw error } })); await rig.settle() }
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        model.appear()
        try desk(rig).clean(await desk(rig).preview(texts))
        #expect(await finished(rig))
        #expect(await eventually { model.stuck?.isFull == (error == .full) })
        if isLive { await rig.copy("还是存不下"); #expect(desk(rig).cleaningFailure == error.shown) }
        isBroken.isOn = false
        switch how {
        case "存一条": await rig.copy("存得下了")
        case "只删未收藏的": try await desk(rig).clear(.unfavorited)
        case "关着到期":
            _ = await desk(rig).usage()        // 没有到期的，不算写成过
            #expect(desk(rig).cleaningFailure == error.shown)
            try Database(rig.folder.appending(path: "history.sqlite")).execute("UPDATE entry SET copied_at = copied_at - 86400 * 10")
            #expect(await desk(rig).usage()?.count == 0)
            #expect(try count(rig) == 0)
        default:
            try await desk(rig).apply { $0.policy.count = 100 }        // 没有要删的，不算写成过
            #expect(desk(rig).cleaningFailure == error.shown)
            try Database(rig.folder.appending(path: "history.sqlite")).execute("UPDATE entry SET copied_at = copied_at - 86400 * 10")
            try await desk(rig).apply { $0.policy.keepAll(1) }
            #expect(await finished(rig))
        }
        await rig.settle()
        // 清除做成了，记录都没了，什么原因都不用再说。
        let isGone = error == .full || how == "只删未收藏的"
        #expect(desk(rig).cleaningFailure == (isGone ? nil : error.shown))
        #expect(await eventually { model.failure == (isGone ? nil : error.shown) })
        context.close()
    }
    @Test func 别的原因没清完_与磁盘已满分得开_再清一次就没有了() async throws {
        let isBroken = Flag(), rig = try await rig(3, faults: StoreFaults(commit: { () throws(StoreError) in if isBroken.isOn { throw .failed } }))
        let plan = try await desk(rig).preview(texts)
        try desk(rig).clean(plan)
        #expect(await finished(rig))
        #expect(desk(rig).cleaningFailure == .failed(.file, "保存时出错"))
        isBroken.isOn = false
        try desk(rig).clean(plan)
        #expect(desk(rig).cleaningFailure == nil)
        #expect(await finished(rig))
        #expect(try count(rig) == 0 && desk(rig).cleaningFailure == nil)
    }
    /// 关着时从「清除数据…」走的是宿主，直接删掉目录，不经过这里。之后的新历史不能还说没有清理完。
    @Test(arguments: [false, true]) func 没清完之后目录被宿主删了_不再说没清完(isReopened: Bool) async throws {
        let rig = try await rig(3, faults: StoreFaults(commit: { () throws(StoreError) in throw .full }))
        try desk(rig).clean(await desk(rig).preview(texts))
        #expect(await finished(rig))
        #expect(desk(rig).cleaningFailure != nil)
        try FileManager.default.removeItem(at: rig.folder)
        if isReopened { _ = try await rig.start() } else {
            _ = try rig.fakes.folders.make(.content, for: Rig.id)
            #expect(await desk(rig).usage()?.count == 0)
        }
        #expect(rig.fakes.folders.existing(.content, of: Rig.id) != nil && desk(rig).cleaningFailure == nil)
    }

    // MARK: 开着时途中来别的

    @Test func 开着清理途中复制收藏重新复制_都留下() async throws {
        let gate = Gate(), rig = try await rig(), history = try await rig.start(paused(at: gate))
        await rig.settle()
        try await history.setFavorite(1200, true)
        try desk(rig).clean(await desk(rig).preview(Cleanup(kinds: [.text], includesFavorites: true)))
        #expect(await eventually { gate.arrivals == 1 })
        try await history.setFavorite(1000, true)
        try await history.setFavorite(1200, false)
        #expect(await history.copy(1100, plain: true) == nil)
        rig.feed.copy("清理时复制的"); rig.clock.tick()
        #expect(await eventually { (try? self.count(rig)) == 1101 })
        gate.open()
        #expect(await finished(rig))
        await rig.settle()
        #expect(try await Set(rig.titles(history)) == ["清理时复制的", "第1100条", "第1000条", "第1200条"])
        #expect(rig.fakes.notices.shown.isEmpty)
    }
    /// 点删除之前看到、还没写完的那次复制，不能把刚删掉的同一条写回来。
    @Test func 迟到的旧写入写不回删掉的() async throws {
        let stop = Stop(), rig = try Rig(), isHeld = Flag(false), history = try await rig.start(StoreFaults(beforeCommit: { if isHeld.isOn { stop.wait() } }))
        await rig.copy("要删的")
        let plan = try await desk(rig).preview(texts)
        isHeld.isOn = true
        rig.clock.advance(1)
        rig.feed.copy("要删的"); rig.clock.tick()
        #expect(await eventually { stop.hasArrived })
        try desk(rig).clean(plan)
        isHeld.isOn = false; stop.open()
        #expect(await finished(rig))
        await rig.settle()
        #expect(try await rig.titles(history) == [])
        await rig.copy("要删的")
        #expect(try await rig.titles(history) == ["要删的"])
    }
    @Test func 开着清理途中停用_做完这一批就停_账本归零() async throws {
        let gate = Gate(), rig = try await rig(), history = try await rig.start(paused(at: gate))
        await rig.settle()
        try await history.setFavorite(1600, true)
        try desk(rig).clean(await desk(rig).preview(Cleanup(kinds: [.text], includesFavorites: true)))
        #expect(await eventually { gate.arrivals == 1 })
        let closing = Task { try await rig.bench.runtime.disable([Rig.id]) }
        #expect(await eventually { rig.bench.runtime.state(of: Rig.id) == .stopping })
        #expect(throws: ActionError.disabled(Rig.id)) { try desk(rig, live: history).clean(CleanupPlan()) }
        gate.open()
        try await closing.value
        #expect(await finished(rig))
        #expect(rig.labels == [] && rig.isDatabaseClosed && desk(rig).cleaningFailure == nil)
        #expect(try count(rig) == 1100 && raw(rig, "SELECT count(*) FROM entry WHERE favorite = 1") == 1)
        #expect(try Database(rig.folder.appending(path: "history.sqlite")).query("PRAGMA integrity_check") { $0.text(0) } == ["ok"])
    }
    @Test(arguments: [false, true]) func 清理途中全部删除_之后存的一条不少(isLive: Bool) async throws {
        let gate = Gate(), rig = try await rig(1600, faults: paused(at: gate))
        if isLive { _ = try await rig.start(paused(at: gate)); await rig.settle() }
        try desk(rig).clean(await desk(rig).preview(texts))
        #expect(await eventually { gate.arrivals == 1 })
        let clearing = Task { try await self.desk(rig).clear(.everything) }
        if isLive {
            try await clearing.value
            for index in 0..<3 { rig.feed.copy("清空之后\(index)"); rig.clock.tick(); #expect(await eventually { (try? self.count(rig)) == Int64(index + 1) }) }
        } else { for _ in 0..<10 { await Task.yield() } }
        gate.open()
        try await clearing.value
        #expect(await finished(rig))
        #expect(await desk(rig).usage()?.count == (isLive ? 3 : 0) && desk(rig).cleaningFailure == nil)
    }
    /// 面板开着：清掉的行跟着没有，新来的看得见。
    @Test func 面板开着时清理_列表跟着变() async throws {
        let rig = try await rig(), history = try await rig.start()
        await rig.settle()
        let opening = Task { _ = try await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel?.model.rows.count == 200 })
        rig.clock.advance(days: 2)
        await rig.copy("新的")
        try desk(rig).clean(await desk(rig).preview(Cleanup(kinds: [.text], olderThanDays: 1)))
        #expect(await finished(rig))
        #expect(await eventually { rig.panel?.model.rows.map(\.title) == ["新的"] } && history.state == .recording)
        rig.panel?.close()
        try await opening.value
    }

    // MARK: 关着时途中来别的

    @Test func 关着清理途中开启_组件打得开_接着删完_进度不断() async throws {
        let gate = Gate(), rig = try await rig(1600, faults: paused(at: gate))
        try desk(rig).clean(await desk(rig).preview(texts))
        #expect(await eventually { gate.arrivals == 1 })
        let cleaning = try #require(desk(rig).cleaning), history = try rig.make(), starting = Task { try await history.begin() }
        for _ in 0..<10 { await Task.yield() }
        #expect(!history.isReady)       // 这一批还没做完，两边不会同时开着
        gate.open()
        try await starting.value
        #expect(history.state == .recording && desk(rig).cleaning === cleaning)
        rig.feed.copy("开启之后复制的"); rig.clock.tick()
        #expect(await finished(rig))
        await rig.settle()
        #expect(cleaning.done == 1600 && desk(rig).cleaningFailure == nil)
        #expect(try await rig.titles(history) == ["开启之后复制的"])
    }
    /// 删完之后归还空页也要好一会儿，有人等着就只还一批；剩下的由组件接着还。
    @Test func 关着归还空页时开启_只等一批() async throws {
        let gate = Gate(), batches = Mutex(0), rig = try await rig(3000, faults: StoreFaults(pause: { if $0 == .reclaim { batches.withLock { $0 += 1 }; await gate.wait() } }))
        try desk(rig).clean(await desk(rig).preview(texts))
        #expect(await eventually { gate.arrivals == 1 })
        let history = try rig.make(), starting = Task { try await history.begin() }
        for _ in 0..<10 { await Task.yield() }
        gate.open()
        try await starting.value
        #expect(await finished(rig))
        await rig.settle()
        #expect(try batches.withLock { $0 } == 1 && raw(rig, "PRAGMA freelist_count") == 0 && count(rig) == 0 && desk(rig).cleaningFailure == nil)
    }
    /// 来的不是组件：等它用完，清理自己接着删，不停在半路。
    @Test(arguments: ["统计", "维护", "只删未收藏的"]) func 关着清理途中来了别的_让它先用_再接着删完(who: String) async throws {
        let gate = Gate(), rig = try await rig(1600, faults: paused(at: gate)), folder = rig.folder
        try desk(rig).clean(await desk(rig).preview(texts))
        #expect(await eventually { gate.arrivals == 1 })
        let cleaning = try #require(desk(rig).cleaning), left = Mutex<Int64?>(nil)
        let visiting = Task {
            switch who {
            case "统计": let usage = await self.desk(rig).usage(); left.withLock { $0 = usage.map { Int64($0.count) } }
            case "维护": await HistoryDesk.maintain(preferences: rig.preferences, folder: folder, now: rig.clock.now); left.withLock { $0 = try? self.count(rig) }
            default: try await self.desk(rig).clear(.unfavorited); left.withLock { $0 = try? self.count(rig) }
            }
        }
        for _ in 0..<10 { await Task.yield() }
        gate.open()
        try await visiting.value
        #expect(left.withLock { $0 } == (who == "只删未收藏的" ? 0 : 1100), "\(left.withLock { $0 } ?? -1)")      // 只等了一批
        #expect(await finished(rig))
        #expect(try count(rig) == 0 && cleaning.done == (who == "只删未收藏的" ? 500 : 1600) && rig.isDatabaseClosed && desk(rig).cleaningFailure == nil)
    }
    /// 问着的时候不占着库，清理照样往下删；取消了也不停在半路。
    @Test func 关着清理途中打开开启前确认_然后取消_接着删完() async throws {
        let gate = Gate(), window = Gate(), rig = try await rig(1600, faults: paused(at: gate)), context = rig.bench.settingsContext(for: Rig.id)
        try rig.preferences.save(HistorySettings())
        try desk(rig).clean(await desk(rig).preview(texts))
        #expect(await eventually { gate.arrivals == 1 })
        let cleaning = try #require(desk(rig).cleaning)
        rig.fakes.prompts.window = window
        let confirming = Task { await HistoryConsent.confirm(context) }
        for _ in 0..<10 { await Task.yield() }
        #expect(rig.fakes.prompts.asked.isEmpty && cleaning.done == 500)
        gate.open()
        #expect(await eventually { !rig.fakes.prompts.asked.isEmpty })
        // 说的是查的那一刻还有几条。
        let question = try #require(rig.fakes.prompts.asked.first)
        #expect(question.title == "从现在起记录复制的内容？" && ["1,100 条", "600 条", "100 条"].contains { question.rows[2].text == "不限时间，条数、容量不限，已有 \($0)" }, "\(question.rows[2].text)")
        window.open()
        #expect(await !confirming.value)
        #expect(await finished(rig))
        #expect(try count(rig) == 0 && cleaning.done == 1600 && rig.isDatabaseClosed && desk(rig).cleaningFailure == nil)
        #expect(rig.saved.consentedAt == nil && rig.saved.policy == Policy(keep: nil, count: nil, megabytes: nil))
        context.close()
    }
    /// 换页、关设置窗，那一页的上下文就作废了；清理不靠它。
    @Test(arguments: [false, true]) func 开始之后设置页没了_照样删完(isLive: Bool) async throws {
        let gate = Gate(), rig = try await rig(1600, faults: paused(at: gate))
        if isLive { _ = try await rig.start(paused(at: gate)); await rig.settle() }
        let context = rig.bench.settingsContext(for: Rig.id)
        try HistoryDesk(context).clean(await HistoryDesk(context).preview(texts))
        #expect(await eventually { gate.arrivals == 1 })
        context.close()
        let visiting = isLive ? nil : Task { await self.desk(rig).usage() }     // 让出来再接着，要重新开库
        for _ in 0..<10 { await Task.yield() }
        gate.open()
        _ = await visiting?.value
        let next = rig.bench.settingsContext(for: Rig.id)
        #expect(HistoryDesk(next).cleaning != nil)
        #expect(await finished(rig))
        #expect(try count(rig) == 0 && rig.saved.consentedAt != nil && desk(rig).cleaningFailure == nil)
        next.close()
    }
    @Test func 排队等着时点停止_轮到了也不再删() async throws {
        let gate = Gate(), rig = try await rig(1600, faults: paused(at: gate)), folder = rig.folder
        try desk(rig).clean(await desk(rig).preview(texts))
        #expect(await eventually { gate.arrivals == 1 })
        let holding = Task { await Turn.take(folder) }
        for _ in 0..<10 { await Task.yield() }
        gate.open()
        await holding.value
        for _ in 0..<10 { await Task.yield() }
        desk(rig).cleaning?.stop()
        Turn.pass(folder)
        #expect(await finished(rig))
        #expect(try count(rig) == 1100)
    }

    /// 看一眼设置时顺带清到期的，几万条要清很久；有人等着就先让。
    @Test func 关着统计正清到期的时开启_只等一批() async throws {
        let first = Gate(), second = Gate(), rig = try await rig(1600, faults: paused(at: first))
        try Database(rig.folder.appending(path: "history.sqlite")).execute("UPDATE policy SET keep_text = 1; UPDATE entry SET copied_at = copied_at - 864000")
        let counting = Task { await self.desk(rig).usage() }
        #expect(await eventually { first.arrivals == 1 })
        let history = try rig.make(paused(at: second)), starting = Task { try await history.begin() }
        for _ in 0..<10 { await Task.yield() }
        first.open()
        try await starting.value
        #expect(await eventually { second.arrivals == 1 })
        #expect(try count(rig) == 600 && history.state == .recording)       // 两边各清了一批
        #expect(await counting.value?.count == 0)
        second.open()
        await rig.settle()
        #expect(try count(rig) == 0)
    }

    // MARK: 清理面板留着的库

    @Test func 换条件不重开库_收起就关() async throws {
        let opens = Mutex(0), rig = try await rig(10, faults: StoreFaults(open: { opens.withLock { $0 += 1 } })), desk = desk(rig)
        for days in [nil, 1, 7] { _ = try await desk.preview(Cleanup(kinds: [.text], olderThanDays: days)) }
        #expect(opens.withLock { $0 } == 1 && !rig.isDatabaseClosed)
        desk.endPreview()
        #expect(await eventually { rig.isDatabaseClosed })
        // 正在预览时收起：做完就关，不留着。
        let last = Task { try await desk.preview(self.texts) }
        for _ in 0..<2 { await Task.yield() }
        desk.endPreview()
        #expect(try await last.value.count == 10)
        #expect(await eventually { rig.isDatabaseClosed })
        await Turn.take(rig.folder); Turn.pass(rig.folder)      // 目录也让出来了
    }
    @Test(arguments: ["开启", "维护", "统计", "全部删除"]) func 面板闲着占着库时来了别的_马上让_下次换条件再开(who: String) async throws {
        let opens = Mutex(0), rig = try await rig(10, faults: StoreFaults(open: { opens.withLock { $0 += 1 } }))
        #expect(try await desk(rig).preview(texts).count == 10)
        switch who {
        case "开启": #expect(try await rig.start().state == .recording)
        case "维护": await HistoryDesk.maintain(preferences: rig.preferences, folder: rig.folder, now: rig.clock.now)
        case "统计": #expect(await desk(rig).usage()?.count == 10)
        default: try await desk(rig).clear(.everything)
        }
        #expect(try await desk(rig).preview(texts).count == (who == "全部删除" ? 0 : 10))
        if who == "全部删除" { #expect(rig.files("") == []) }       // 只是看一眼，不为它建一个新库
        desk(rig).endPreview()
        await rig.settle()
        #expect(who == "开启" || rig.fakes.folders.existing(.content, of: Rig.id) == nil || rig.isDatabaseClosed)
    }

    // MARK: 改紧之后的删除

    @Test(arguments: [false, true]) func 改紧马上返回_在后台删_看得见进度_停不下来(isLive: Bool) async throws {
        let gate = Gate(), rig = try await rig(1600, faults: paused(at: gate))
        if isLive { _ = try await rig.start(paused(at: gate)); await rig.settle() }
        try await desk(rig).apply { $0.policy.count = 100 }
        #expect(rig.saved.policy.count == 100)
        #expect(await eventually { gate.arrivals == 1 })
        let cleaning = try #require(desk(rig).cleaning)
        #expect(cleaning.done == 500 && cleaning.total == 1500 && !cleaning.canStop)
        // 开着时统计不插手，进度照走。
        if isLive { #expect(await desk(rig).usage()?.count == 1100) }
        cleaning.stop()
        gate.open()
        #expect(await finished(rig))
        #expect(try cleaning.done == 1500 && count(rig) == 100 && raw(rig, "SELECT unfinished FROM policy") == 0)
    }
    @Test func 关着改紧途中开启_接着删到上限() async throws {
        let gate = Gate(), rig = try await rig(1600, faults: paused(at: gate))
        try await desk(rig).apply { $0.policy.count = 100 }
        #expect(await eventually { gate.arrivals == 1 })
        let history = try rig.make(), starting = Task { try await history.begin() }
        for _ in 0..<10 { await Task.yield() }
        gate.open()
        try await starting.value
        #expect(await finished(rig))
        await rig.settle()
        #expect(try count(rig) == 100 && raw(rig, "SELECT unfinished FROM policy") == 0 && history.state == .recording)
    }
    /// 改短保存时间之后，定时检查也会去清到期的，与这一次抢着删同一批；谁删的都要算进进度。
    @Test func 改短时间途中走一次时钟_进度走到头() async throws {
        let gate = Gate(), rig = try await rig(1600)
        try Database(rig.folder.appending(path: "history.sqlite")).execute("UPDATE entry SET copied_at = copied_at - 864000")
        _ = try await rig.start(paused(at: gate))
        await rig.settle()
        try await desk(rig).apply { $0.policy.keepAll(7) }
        #expect(await eventually { gate.arrivals == 1 })
        let cleaning = try #require(desk(rig).cleaning)
        rig.clock.tick()
        #expect(await eventually { gate.arrivals == 2 && cleaning.done == 1000 })       // 两处各删了一批
        gate.open()
        #expect(await finished(rig))
        await rig.settle()
        #expect(try count(rig) == 0 && cleaning.done == 1600 && cleaning.total == 1600)
    }
    @Test(arguments: ["开启", "维护"]) func 关着改短时间途中来了也会清到期的_进度走到头(who: String) async throws {
        let gate = Gate(), rig = try await rig(3000, faults: paused(at: gate)), folder = rig.folder
        try Database(rig.folder.appending(path: "history.sqlite")).execute("UPDATE entry SET copied_at = copied_at - 864000")
        try await desk(rig).apply { $0.policy.keepAll(7) }
        #expect(await eventually { gate.arrivals == 1 })
        let cleaning = try #require(desk(rig).cleaning), visiting = Task {
            if who == "开启" { _ = try await rig.start() } else { await HistoryDesk.maintain(preferences: rig.preferences, folder: folder, now: rig.clock.now) }
        }
        for _ in 0..<10 { await Task.yield() }
        gate.open()
        try await visiting.value
        #expect(await finished(rig))
        await rig.settle()
        #expect(try count(rig) == 0 && cleaning.done == 3000 && cleaning.total == 3000)
    }
    /// 两份删的是同一批超出的，哪份先做完不一定；进度都不多出总数。
    @Test func 改紧途中再改紧_按新的删完_进度不超过总数() async throws {
        let gate = Gate(), rig = try await rig(1600)
        _ = try await rig.start(paused(at: gate))
        await rig.settle()
        try await desk(rig).apply { $0.policy.count = 1000 }
        #expect(await eventually { gate.arrivals == 1 })
        let first = try #require(desk(rig).cleaning), isOver = Mutex(false)
        let watching = HistoryDesk.progress.observe { if let cleaning = self.desk(rig).cleaning, cleaning.done > cleaning.total { isOver.withLock { $0 = true } } }
        try await desk(rig).apply { $0.policy.count = 100 }
        gate.open()
        #expect(await finished(rig))
        watching.cancel()
        #expect(try count(rig) == 100 && first.done == 600 && first.total == 600 && !isOver.withLock { $0 })
    }
    /// 正按条件清理时又改紧：两样都做完。先显示先来的，它做完了就换成改紧的那一份，不能看着像已经结束。
    @Test func 开着清理途中改紧_先来的做完换成改紧的() async throws {
        let first = Gate(), second = Gate(), batches = Mutex(0), rig = try await rig(1600)
        try Database(rig.folder.appending(path: "history.sqlite")).execute("UPDATE entry SET kind = 2 WHERE id > 500")
        let history = try await rig.start(StoreFaults(pause: {
            guard $0 == .batch else { return }
            switch batches.withLock({ $0 += 1; return $0 }) { case 1: await first.wait(); case 2: await second.wait(); default: break }
        }))
        await rig.settle()
        try desk(rig).clean(await desk(rig).preview(texts))
        #expect(await eventually { first.arrivals == 1 })
        let cleaning = try #require(desk(rig).cleaning)
        try await desk(rig).apply { $0.policy.count = 100 }
        #expect(await eventually { second.arrivals == 1 })
        #expect(desk(rig).cleaning === cleaning)
        first.open()
        #expect(await eventually { self.desk(rig).cleaning !== cleaning })
        let next = try #require(desk(rig).cleaning)
        #expect(!next.canStop && next.done == 500 && next.total == 1000 && cleaning.done == 500)
        let again = try await desk(rig).preview(Cleanup(kinds: [.url]))
        #expect(throws: ActionError.busy(Rig.id, nil)) { try desk(rig).clean(again) }
        second.open()
        #expect(await finished(rig))
        #expect(try count(rig) == 100 && next.done == 1000)
        #expect(try await history.rows([], nil, onlyFavorites: false).allSatisfy { $0.kind == .url })
    }
    /// 关着时两份轮流用库，都删完之后不能为归还空页互相让个没完。旧格式的库空页还不掉，也要能结束。
    @Test(arguments: [false, true], [false, true]) func 关着清理途中改紧_两份都结束_中间不断(isOld: Bool, stops: Bool) async throws {
        let gate = Gate(), opens = Mutex(0), gaps = Mutex(0)
        let rig = try await rig(3000, faults: StoreFaults(open: { opens.withLock { $0 += 1 } }, pause: { if $0 == .batch { await gate.wait() } }))
        try Database(rig.folder.appending(path: "history.sqlite")).execute("UPDATE entry SET kind = 2 WHERE id > 1500" + (isOld ? "; PRAGMA journal_mode = DELETE; PRAGMA auto_vacuum = NONE; VACUUM" : ""))
        #expect(try raw(rig, "PRAGMA auto_vacuum") == (isOld ? 0 : 2))
        try desk(rig).clean(await desk(rig).preview(texts))
        #expect(await eventually { gate.arrivals == 1 })
        let watching = HistoryDesk.progress.observe { if self.desk(rig).cleaning == nil, (try? self.count(rig)) != 100 { gaps.withLock { $0 += 1 } } }
        let applying = Task { try await self.desk(rig).apply { $0.policy.count = 100 } }
        for _ in 0..<10 { await Task.yield() }
        if stops { desk(rig).cleaning?.stop() }
        gate.open()
        try await applying.value
        #expect(await finished(rig))
        watching.cancel()
        #expect(try count(rig) == 100 && gaps.withLock { $0 } == 0 && opens.withLock { $0 } < 30, "开库 \(opens.withLock { $0 }) 次")
        #expect(try rig.isDatabaseClosed && (isOld || raw(rig, "PRAGMA freelist_count") == 0) && desk(rig).cleaningFailure == nil)
    }
}

/// 库里现成的一批记录，最新的一秒前复制，往后每条早一秒。
struct Stock {
    var kind = HistoryKind.text
    var count: Int
    var each = 10, favorites = 0, daysAgo = 0.0
}
extension Rig {
    /// 关着，库里有这些。故障开着关着都用它，开着的由 `start` 再给一次。
    static func stocked(_ stocks: [Stock], _ policy: Policy = Policy(keep: nil, count: nil, megabytes: nil), faults: StoreFaults = StoreFaults()) async throws -> Rig {
        let rig = try Rig { $0.policy = policy }, store = HistoryStore(folder: try rig.fakes.folders.make(.content, for: Rig.id))
        try await store.open(policy)
        await store.close()
        for stock in stocks {
            try Database(rig.folder.appending(path: "history.sqlite")).execute("""
                WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < \(stock.count))
                INSERT INTO entry(kind, hash, title, search, body, bytes, copied_at, created_at, favorite)
                SELECT \(stock.kind.rawValue), randomblob(32), '第' || i || '条', '内容', '正文', \(stock.each), \(rig.clock.now.timeIntervalSince1970 - stock.daysAgo * 86400) - i, 0, i <= \(stock.favorites) FROM n
                """)
        }
        HistoryDesk.faults[rig.folder.path] = faults
        return rig
    }
    func stored(_ kind: HistoryKind? = nil) throws -> Int64? {
        try Database(folder.appending(path: "history.sqlite")).query("SELECT count(*) FROM entry" + (kind.map { " WHERE kind = \($0.rawValue)" } ?? "")) { $0.int(0) }.first
    }
}

/// 设置区里的保存策略、占用与清理面板。有的测试挡住存储那条线程，所以一个接一个跑。
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct 占用空间与清理面板 {
    private func appeared(_ rig: Rig) async -> (HistorySettingsModel, SettingsContext) {
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        model.appear()
        #expect(await eventually { model.usage != nil || model.progress != nil })
        return (model, context)
    }
    private func paused(at gate: Gate) -> StoreFaults { StoreFaults(pause: { if $0 == .batch { await gate.wait() } }) }
    /// 打开面板、选好条件、等它数出来。
    private func preview(_ model: HistorySettingsModel, _ cleanup: Cleanup) async throws -> CleanupModel {
        model.openCleanup()
        let cleaner = try #require(model.cleaner)
        cleaner.cleanup = cleanup
        #expect(await eventually { cleaner.plan != nil })
        return cleaner
    }
    private func finished(_ model: HistorySettingsModel) async -> Bool { await eventually { model.progress == nil } }
    private func yield() async { for _ in 0..<20 { await Task.yield() } }

    // MARK: 按类型保存

    @Test func 点按类型只展开_不改不问() async throws {
        let rig = try await Rig.stocked([Stock(count: 3, daysAgo: 5)], Policy()); _ = try await rig.start()
        let (model, context) = await appeared(rig), old = rig.saved
        #expect(!model.isByKind)
        model.split()
        await rig.settle()
        #expect(model.isByKind && rig.saved == old && model.settings == old && rig.fakes.prompts.asked.isEmpty)
        // 选回原来的那一档，只是收起。
        model.keepAll(7)
        await rig.settle()
        #expect(!model.isByKind && rig.saved == old && rig.fakes.prompts.asked.isEmpty)
        // 离开页面再来，一样的就收着。
        model.split()
        let (again, second) = await appeared(rig)
        #expect(!again.isByKind)
        context.close(); second.close()
    }
    @Test func 只改一种_标题写这一种_别的类型一条不少() async throws {
        let rig = try await Rig.stocked([Stock(count: 3, daysAgo: 40), Stock(kind: .image, count: 1092, daysAgo: 40), Stock(kind: .image, count: 2, favorites: 2, daysAgo: 41), Stock(kind: .image, count: 4)]); _ = try await rig.start()
        let (model, context) = await appeared(rig), unlimited = Policy(keep: nil, count: nil, megabytes: nil)
        model.split()
        model.keep(.image, 30)
        #expect(await eventually { rig.fakes.prompts.asked.count == 1 && model.settings.policy == unlimited })
        #expect(rig.fakes.prompts.asked[0].title == "图片只保存 30 天？" && rig.fakes.prompts.asked[0].detail == "会立即删除 1,092 条更早的记录，收藏不受影响。")
        #expect(try model.isByKind && rig.stored() == 1101 && rig.saved.policy == unlimited)        // 取消了，四行还展开着
        rig.fakes.prompts.answer = { _ in Answer(button: "change") }
        await rig.settle()
        model.keep(.image, 30)
        #expect(await eventually { rig.saved.policy[.image] == 30 && model.usage?.count == 9 })
        #expect(await finished(model))
        #expect(try rig.saved.policy[.text] == nil && rig.stored(.text) == 3 && rig.stored(.image) == 6)
        // 四种不一样，重新进来也展开着。
        let (again, second) = await appeared(rig)
        #expect(again.isByKind)
        context.close(); second.close()
    }
    @Test func 从按类型换回统一档位_会删就先问_取消了还展开着() async throws {
        var policy = Policy(keep: nil, count: nil, megabytes: nil); policy[.image] = 1
        let rig = try await Rig.stocked([Stock(count: 5, daysAgo: 3), Stock(kind: .image, count: 2)], policy); _ = try await rig.start()
        let (model, context) = await appeared(rig), window = Gate()
        rig.fakes.prompts.window = window
        model.keepAll(1)
        #expect(await eventually { window.arrivals == 1 } && !model.isByKind)      // 询问期间先显示他选的
        window.open()
        #expect(await eventually { model.isByKind && model.settings.policy == policy })
        #expect(try rig.fakes.prompts.asked[0].title == "只保存 1 天？" && rig.stored() == 7 && rig.saved.policy == policy)
        rig.fakes.prompts.answer = { _ in Answer(button: "change") }
        await rig.settle()
        model.keepAll(1)
        #expect(await eventually { rig.saved.policy == Policy(keep: 1, count: nil, megabytes: nil) && !model.isByKind })
        #expect(await finished(model))
        #expect(try rig.stored(.text) == 0 && rig.stored(.image) == 2)
        context.close()
    }
    @Test func 展开着改不成也还展开() async throws {
        let rig = try await Rig.stocked([Stock(count: 1)]); _ = try await rig.start()
        let (model, context) = await appeared(rig)
        await rig.settle()
        try Database(rig.folder.appending(path: "history.sqlite")).execute("CREATE TRIGGER jam BEFORE UPDATE ON policy BEGIN SELECT RAISE(ABORT, 'x'); END")
        model.split()
        model.keepAll(90)
        #expect(await eventually { model.problem == "没有更改：保存时出错" && model.isByKind && model.settings.policy[.text] == nil })
        context.close()
    }

    // MARK: 改紧之后的删除

    @Test func 改紧之后看得见进度_停不下来_几个选择器不可点_别的设置照改() async throws {
        let gate = Gate(), rig = try await Rig.stocked([Stock(count: 1600)]); _ = try await rig.start(paused(at: gate)); await rig.settle()
        let (model, context) = await appeared(rig)
        rig.fakes.prompts.answer = { _ in Answer(button: "change") }
        model.change(to: "500 条") { $0.policy.count = 500 }
        #expect(await eventually { model.progress == .init(done: 500, total: 1100, canStop: false) && model.usage?.count == 1100 })
        #expect(rig.fakes.prompts.asked.map(\.title) == ["只保存 500 条？"] && rig.saved.policy.count == 500)
        model.change(to: "100 条") { $0.policy.count = 100 }
        model.keepAll(1)
        model.openCleanup(); model.stop()
        await yield()
        #expect(model.settings.policy == rig.saved.policy && rig.saved.policy.count == 500 && rig.fakes.prompts.asked.count == 1 && model.cleaner == nil)
        model.exclude(ExcludedApp(bundleID: "com.example.vault", name: "密码"))
        #expect(await eventually { rig.saved.excluded.count == 1 })
        gate.open()
        #expect(await finished(model))
        #expect(await eventually { model.usage?.count == 500 })
        context.close()
    }

    // MARK: 清理面板

    @Test(arguments: [false, true]) func 选好条件看到条数_删的就是这些(isLive: Bool) async throws {
        let rig = try await Rig.stocked([Stock(count: 3), Stock(kind: .image, count: 4, each: 11 << 20), Stock(kind: .image, count: 5, each: 1 << 20), Stock(kind: .image, count: 1, each: 12 << 20, favorites: 1)])
        if isLive { _ = try await rig.start() }
        let (model, context) = await appeared(rig)
        model.openCleanup()
        let cleaner = try #require(model.cleaner)
        // 打开时一个类型都不勾，删除什么也不做。
        #expect(cleaner.cleanup == Cleanup() && cleaner.plan == nil)
        model.clean()
        #expect(model.cleaner === cleaner && model.progress == nil)
        cleaner.cleanup.largerThanMegabytes = 10
        await yield()
        #expect(cleaner.plan == nil)
        cleaner.cleanup.kinds = [.image]
        #expect(cleaner.plan == nil)        // 还没数出来，按钮不可点
        #expect(await eventually { cleaner.plan?.count == 4 && cleaner.plan?.bytes == 44 << 20 })
        model.clean()
        #expect(model.cleaner == nil && model.progress?.total == 4)
        #expect(await finished(model))
        #expect(await eventually { model.usage?.count == 9 && model.usage?.favorites == 1 } && model.failure == nil && model.problem == nil)
        #expect(try rig.stored(.text) == 3 && rig.stored(.image) == 6 && (isLive || rig.isDatabaseClosed))
        context.close()
    }
    /// 第一次的结果回来时已经换了条件：不能拿它当新条件的条数，更不能照它删。
    @Test func 旧的预览迟到_不盖住新的() async throws {
        let first = Stop(), second = Stop(), queries = Mutex(0)
        let rig = try await Rig.stocked([Stock(count: 3), Stock(kind: .url, count: 4)], faults: StoreFaults(log: {
            guard $0.hasPrefix("SELECT id, copied_at, bytes FROM entry WHERE kind") else { return }
            // 一次预览查一句，头两次都挡住。
            switch queries.withLock({ $0 += 1; return $0 }) { case 1: first.wait(); case 2: second.wait(); default: break }
        }))
        let (model, context) = await appeared(rig)
        model.openCleanup()
        let cleaner = try #require(model.cleaner)
        cleaner.cleanup.kinds = [.text]
        // 第一次已经去数了才换，不然它会在开始之前就作废。
        #expect(await eventually { first.hasArrived })
        cleaner.cleanup.kinds = [.url]
        first.open()
        // 第一次的 3 条先回来，第二次的还没有。
        #expect(await eventually { second.hasArrived })
        await rig.settle(); await yield()
        #expect(cleaner.plan == nil)
        model.clean()
        #expect(model.progress == nil && model.cleaner != nil)
        second.open()
        #expect(await eventually { cleaner.plan?.count == 4 })
        model.closeCleanup(); context.close()
    }
    /// 关着时面板留着库不关。怎么收起都要关上，不然组件开不起来。
    @Test(arguments: ["数完了取消", "还没去数就取消", "正在数时取消", "整个设置区没了"]) func 关着时收起面板_库就关上(how: String) async throws {
        let rig = try await Rig.stocked([Stock(count: 3)])
        var (model, context): (HistorySettingsModel?, SettingsContext) = await appeared(rig)
        model?.openCleanup()
        weak var cleaner = model?.cleaner
        cleaner?.cleanup.kinds = [.text]
        switch how {
        case "数完了取消": #expect(await eventually { cleaner?.plan != nil }); #expect(!rig.isDatabaseClosed); model?.closeCleanup()
        case "还没去数就取消":
            model?.closeCleanup()
            try await Task.sleep(for: .milliseconds(50))        // 等那次作废的预览轮到，它不能再去开库
        case "正在数时取消": await Task.yield(); model?.closeCleanup()
        default: #expect(await eventually { cleaner?.plan != nil }); context.close(); model = nil
        }
        #expect(await eventually { cleaner == nil && rig.isDatabaseClosed })
        // 目录让出来了。
        await Turn.take(rig.folder); Turn.pass(rig.folder)
        #expect(try rig.stored() == 3 && model?.cleaner == nil)
        context.close()
    }
    @Test(arguments: [(StoreError.full, "没有清理：磁盘已满"), (.failed, "没有清理：保存时出错")]) func 数不出来就收起面板_说原因(_ cause: (error: StoreError, text: String)) async throws {
        let isBroken = Flag(false), error = cause.error, rig = try await Rig.stocked([Stock(count: 3)], faults: StoreFaults(open: { () throws(StoreError) in if isBroken.isOn { throw error } }))
        let (model, context) = await appeared(rig)
        isBroken.isOn = true
        model.openCleanup()
        model.cleaner?.cleanup.kinds = [.text]
        // 磁盘已满的写在带「清除…」的那一行，别的只说一句。
        #expect(await eventually { model.cleaner == nil && (model.stuck?.text ?? model.problem) == cause.text })
        #expect(model.stuck?.isFull == (error == .full ? true : nil) && (model.problem == nil) == (error == .full) && model.usage?.count == 3)
        isBroken.isOn = false
        _ = try await preview(model, Cleanup(kinds: [.text]))
        #expect(model.problem == nil && model.stuck == nil)
        model.closeCleanup(); context.close()
    }
    @Test func 点删除时别处已经在删_说一句() async throws {
        let gate = Gate(), rig = try await Rig.stocked([Stock(count: 600), Stock(kind: .url, count: 5)]); _ = try await rig.start(paused(at: gate)); await rig.settle()
        let (model, context) = await appeared(rig), desk = HistoryDesk(context)
        _ = try await preview(model, Cleanup(kinds: [.url]))
        try desk.clean(await desk.preview(Cleanup(kinds: [.text])))
        model.clean()
        #expect(model.cleaner == nil && model.problem == "没有清理，再试一次")
        gate.open()
        #expect(await finished(model))
        #expect(try rig.stored(.text) == 0 && rig.stored(.url) == 5)
        context.close()
    }

    // MARK: 面板开着时组件停用或开启

    @Test func 面板开着时停用_停着的那一会儿不数_停好了接着数_照样能删() async throws {
        let stop = Stop(), rig = try await Rig.stocked([Stock(count: 3), Stock(kind: .url, count: 4)]), history = try await rig.start(); await rig.settle()
        let (model, context) = await appeared(rig), cleaner = try await preview(model, Cleanup(kinds: [.text]))
        #expect(cleaner.plan?.count == 3)
        let blocking = Task { try await history.use("挡住") { _ throws(StoreError) in stop.wait() } }
        #expect(await eventually { stop.hasArrived })
        let closing = Task { try await rig.bench.runtime.disable([Rig.id]) }
        #expect(await eventually { rig.bench.runtime.state(of: Rig.id) == .stopping })
        cleaner.cleanup.kinds = [.url]
        await yield()
        #expect(cleaner.plan == nil && model.cleaner === cleaner && model.problem == nil)
        stop.open()
        try await closing.value; _ = try? await blocking.value
        #expect(await eventually { !model.isEnabled && cleaner.plan?.count == 4 })
        model.clean()
        #expect(await finished(model))
        #expect(await eventually { model.usage?.count == 3 })
        #expect(try rig.stored(.text) == 3 && rig.isDatabaseClosed)
        context.close()
    }
    @Test func 关着时面板开着_组件开得起来_接着用它手里的库() async throws {
        let rig = try await Rig.stocked([Stock(count: 3), Stock(kind: .url, count: 4)])
        let (model, context) = await appeared(rig), cleaner = try await preview(model, Cleanup(kinds: [.text]))
        let history = try await rig.start()
        #expect(history.state == .recording && model.cleaner === cleaner)
        await rig.copy("开启之后复制的")
        #expect(cleaner.plan?.count == 3)       // 名单是选条件那时的
        model.clean()
        #expect(await finished(model))
        #expect(await eventually { model.usage?.count == 5 })
        #expect(try await rig.titles(history).contains("开启之后复制的"))
        cleaner.cleanup.kinds = [.url]          // 收起之后不再去数
        await yield()
        #expect(cleaner.plan == nil)
        context.close()
    }

    // MARK: 进度

    @Test(arguments: [false, true]) func 清理途中换页再回来_看到同一份进度_停得下来(isLive: Bool) async throws {
        let gate = Gate(), rig = try await Rig.stocked([Stock(count: 1600)], faults: paused(at: gate))
        if isLive { _ = try await rig.start(paused(at: gate)); await rig.settle() }
        var (model, context): (HistorySettingsModel?, SettingsContext) = await appeared(rig)
        _ = try await preview(model!, Cleanup(kinds: [.text]))
        model?.clean()
        #expect(await eventually { model?.progress == .init(done: 500, total: 1600, canStop: true) })
        context.close(); model = nil
        let (again, second) = await appeared(rig)
        #expect(again.progress == .init(done: 500, total: 1600, canStop: true))
        again.openCleanup()
        #expect(again.cleaner == nil)
        again.stop()
        gate.open()
        #expect(await finished(again))
        #expect(await eventually { again.usage?.count == 1100 } && again.failure == nil)
        #expect(try rig.stored() == 1100)
        second.close()
    }
    /// 数一次，清理就要停下来让一次库。
    @Test func 关着时进行中不去数_做完再数() async throws {
        let opens = Mutex(0), during = Mutex<[Int]>([])
        let rig = try await Rig.stocked([Stock(count: 2600)], faults: StoreFaults(open: { opens.withLock { $0 += 1 } }, pause: { if $0 == .batch { let now = opens.withLock { $0 }; during.withLock { $0.append(now) } } }))
        let (model, context) = await appeared(rig)
        _ = try await preview(model, Cleanup(kinds: [.text]))
        model.clean()
        #expect(await finished(model))
        #expect(await eventually { model.usage?.count == 0 })
        #expect(during.withLock { $0.count >= 5 && Set($0).count == 1 }, "\(during.withLock { $0 })")
        context.close()
    }
    @Test func 关着清理途中开启_进度接得上() async throws {
        let gate = Gate(), rig = try await Rig.stocked([Stock(count: 1600)], faults: paused(at: gate))
        let (model, context) = await appeared(rig)
        _ = try await preview(model, Cleanup(kinds: [.text]))
        model.clean()
        #expect(await eventually { model.progress?.done == 500 && gate.arrivals == 1 })
        let starting = Task { try await rig.start() }
        await yield()
        gate.open()
        _ = try await starting.value
        #expect(await finished(model))
        #expect(await eventually { model.isEnabled && model.usage?.count == 0 && model.state == .recording })
        context.close()
    }
    /// 磁盘一直满着，关着时库也打不开：条数数不出来，原因和「清除…」不能跟着没了。
    @Test func 关着清理途中磁盘已满_换页再来还说得出来_清除做得成() async throws {
        let gate = Gate(), isFull = Flag(false)
        let faults = StoreFaults(open: { () throws(StoreError) in if isFull.isOn { throw .full } }, commit: { () throws(StoreError) in if isFull.isOn { throw .full } }, pause: { if $0 == .batch { await gate.wait() } })
        let rig = try await Rig.stocked([Stock(count: 1600)], faults: faults)
        let (model, context) = await appeared(rig)
        _ = try await preview(model, Cleanup(kinds: [.text]))
        model.clean()
        #expect(await eventually { gate.arrivals == 1 })
        isFull.isOn = true
        gate.open()
        #expect(await finished(model))
        // 已经删了 500 条，不能还写着 1,600。
        #expect(await eventually { model.usage == nil } && model.stuck?.text == "没有清理完：磁盘已满")
        context.close()
        let second = rig.bench.settingsContext(for: Rig.id), again = HistorySettingsModel(second)
        again.appear()
        await rig.settle(); await yield()
        #expect(again.usage == nil && again.stuck?.text == "没有清理完：磁盘已满" && again.stuck?.isFull == true && !again.isOnlyClearable)
        rig.fakes.prompts.answer = { _ in Answer(button: "all") }
        again.clear()
        #expect(await eventually { again.usage?.count == 0 && again.stuck == nil && again.problem == nil })
        let question = try #require(rig.fakes.prompts.asked.last)
        #expect(question.detail == "会全部删除。删除后无法找回。" && question.buttons.map(\.title) == ["取消", "全部删除"])
        #expect(!HistoryStore.exists(in: rig.folder))
        second.close()
    }
    @Test(arguments: [(StoreError.full, "没有清理完：磁盘已满"), (.failed, "没有清理完：保存时出错")], [false, true]) func 没有清理完_说原因_条数是剩下的_清除做得成(_ cause: (error: StoreError, text: String), isLive: Bool) async throws {
        let gate = Gate(), isBroken = Flag(false), error = cause.error
        let faults = StoreFaults(commit: { () throws(StoreError) in if isBroken.isOn { throw error } }, pause: { if $0 == .batch { await gate.wait() } })
        let rig = try await Rig.stocked([Stock(count: 1600)], faults: faults)
        if isLive { _ = try await rig.start(faults); await rig.settle() }
        let (model, context) = await appeared(rig)
        _ = try await preview(model, Cleanup(kinds: [.text]))
        model.clean()
        #expect(await eventually { gate.arrivals == 1 })
        isBroken.isOn = true
        gate.open()
        #expect(await finished(model))
        #expect(model.failure.flatMap { HistorySettingsModel.sentence($0, .cleaningUp) } == cause.text && model.problem == nil)
        #expect(await eventually { model.usage?.count == 1100 })
        rig.fakes.prompts.answer = { _ in Answer(button: "all") }
        model.clear()
        #expect(await eventually { model.usage?.count == 0 && model.failure == nil && model.problem == nil })
        #expect(rig.fakes.prompts.asked.last?.detail == "共 1,100 条。删除后无法找回。")
        context.close()
    }
}
