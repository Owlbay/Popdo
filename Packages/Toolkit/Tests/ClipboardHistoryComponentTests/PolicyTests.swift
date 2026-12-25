@testable import ClipboardHistory
import Contracts
import Foundation
import PluginRuntime
import Testing
import ToolkitTestSupport

private let unlimited = Policy(keep: nil, count: nil, megabytes: nil)

/// 策略以库里那份为准，旧版的偏好与库升上来时什么都不丢。
@MainActor @Suite struct 保存策略 {
    /// 旧版存下的偏好，照抄旧的字段。
    private struct OldSettings: Codable {
        var keepDays = 30, maxCount = 1000, maxMegabytes = 100, excluded = [ExcludedApp(bundleID: "com.example.vault", name: "密码")], isPaused = false, consentedAt: Date?
    }
    private func desk(_ rig: Rig, live: HistoryComponent? = nil) -> HistoryDesk {
        HistoryDesk(live: live, preferences: rig.preferences, folder: rig.fakes.folders.existing(.content, of: Rig.id), now: { [clock = rig.clock] in clock.now })
    }
    /// 旧版用过的样子：版本 1 的偏好与库，库里三条，最早的 29 天前。
    private func old(_ edit: (inout OldSettings) -> Void = { _ in }) throws -> (Rig, OldStore) {
        let rig = try Rig(consented: false), store = try OldStore(in: try rig.fakes.folders.make(.content, for: Rig.id))
        for (index, days) in [29.0, 10, 1].enumerated() { try store.add("第\(index)条", daysAgo: days, from: rig.clock.now) }
        var settings = OldSettings(consentedAt: rig.clock.now - 86400 * 40)
        edit(&settings)
        rig.fakes.vault.reset(Rig.id)
        try rig.fakes.vault.preferences(Rig.id, version: 1).save(settings)
        return (rig, store)
    }
    /// 库里不限，有两条三年前的；之后偏好由各个测试去弄坏。
    private func kept() async throws -> Rig {
        let rig = try Rig { $0.policy = unlimited }, store = HistoryStore(folder: try rig.fakes.folders.make(.content, for: Rig.id))
        try await store.open(unlimited)
        for index in 0..<2 { _ = try await store.ingest(.text("三年前\(index)", rich: [:]), now: rig.clock.now - 1100 * 86400, generation: 0) }
        await store.close()
        return rig
    }
    private func count(_ rig: Rig) throws -> Int64? { try Database(rig.folder.appending(path: "history.sqlite")).query("SELECT count(*) FROM entry") { $0.int(0) }.first }
    private func isOld(_ rig: Rig) -> Bool? { HistoryDesk.read(rig.preferences)?.isOld }

    // MARK: 从旧版升上来

    @Test(arguments: [false, true]) func 旧版的偏好与库升上来_一样不少(isLive: Bool) async throws {
        let (rig, _) = try old { $0.isPaused = true }
        #expect(isOld(rig) == true)
        if isLive { _ = try await rig.start() } else { #expect(await desk(rig).summary()?.count == 3) }
        // 库升好就写回，不等用户改设置。
        #expect(isOld(rig) == false)
        #expect(rig.saved == HistorySettings(policy: Policy(keep: 30, count: 1000, megabytes: 100), excluded: [ExcludedApp(bundleID: "com.example.vault", name: "密码")],
                                             isPaused: true, consentedAt: rig.clock.now - 86400 * 40))
        await rig.settle()
        #expect(try count(rig) == 3)
        #expect(try await HistoryStore(folder: rig.folder).open() == Policy(keep: 30, count: 1000, megabytes: 100))
    }
    @Test func 旧版的偏好读不出来_升级维护统计之后一条不少() async throws {
        for isMissing in [false, true] {
            let (rig, _) = try old()
            if isMissing { rig.fakes.vault.reset(Rig.id) } else { try rig.fakes.vault.preferences(Rig.id, version: 1).save(["乱的"]) }
            await HistoryDesk.maintain(preferences: rig.preferences, folder: rig.folder, now: rig.clock.now)
            #expect(await desk(rig).summary()?.count == 3, "\(isMissing)")
            #expect(rig.saved.policy == Policy(keep: 30, count: 1000, megabytes: 500) && rig.saved.consentedAt == nil, "\(isMissing)")
        }
    }
    @Test(arguments: [false, true]) func 库升不上去时改名单与暂停_盘上的偏好还是旧的(isLive: Bool) async throws {
        let (rig, store) = try old()
        try store.block()
        let app = ExcludedApp(bundleID: "com.example.picked", name: "选的")
        var live: HistoryComponent?
        if isLive {
            let history = try rig.make()
            live = history
            // 先停住，再说没存成。
            await #expect(throws: StoreError.failed.shown) { try await history.changePaused(true, from: .settings) }
            #expect(history.settings.isPaused && history.state == .notOpened(isFull: false))
        }
        let desk = desk(rig, live: live)
        await #expect(throws: StoreError.failed.shown) { try await desk.apply { $0.excluded.append(app) } }
        await #expect(throws: StoreError.failed.shown) { try await desk.apply { $0.policy.keepAll(1) } }
        #expect(isOld(rig) == true && !rig.saved.isPaused && rig.saved.excluded.count == 1 && rig.saved.policy[.text] == 30)
        #expect(try count(rig) == 3)
        try store.unblock()
        try await desk.apply { $0.excluded.append(app) }
        #expect(isOld(rig) == false && rig.saved.excluded.count == 2 && rig.saved.policy == Policy(keep: 30, count: 1000, megabytes: 100) && rig.saved.isPaused == isLive)
        await rig.settle()
        #expect(try count(rig) == 3)
    }
    @Test func 库没开过时暂停_先升库再存() async throws {
        let (rig, _) = try old(), history = try rig.make()
        try await rig.bench.run("clipboard.history.pause")
        #expect(history.state == .paused && rig.saved.isPaused && isOld(rig) == false && rig.saved.consentedAt != nil && rig.clock.timers.isEmpty)
        await rig.settle()
    }
    /// 当时没存下的暂停或继续，之后库自己开好了，或清空重建了，都要补存。
    @Test(arguments: [true, false], ["重试", "全部删除"]) func 库升不上去时按了暂停_开好之后补存(isPaused: Bool, how: String) async throws {
        let (rig, store) = try old { $0.isPaused = !isPaused }, history = try rig.make()
        try store.block()
        await #expect(throws: ActionError.self) { try await rig.bench.run(isPaused ? "clipboard.history.pause" : "clipboard.history.resume") }
        #expect(isOld(rig) == true && rig.saved.isPaused != isPaused)
        if how == "重试" {
            try store.unblock()
            rig.front.switchTo("com.example.other")
        } else { try await history.clear(.everything) }
        #expect(await eventually { history.state == (isPaused ? .paused : .recording) })
        await rig.settle()
        #expect(isOld(rig) == false && rig.saved.isPaused == isPaused && rig.saved.consentedAt != nil && rig.saved.excluded.count == 1)
        try await rig.bench.runtime.disable([Rig.id])
        #expect(try await rig.start().state == (isPaused ? .paused : .recording))
        await rig.settle()
    }
    @Test func 同意过的_库升不上去也放行_升好就能记录() async throws {
        let (rig, store) = try old(), context = rig.bench.settingsContext(for: Rig.id)
        try store.block()
        #expect(await HistoryConsent.confirm(context))
        #expect(rig.fakes.prompts.asked.isEmpty && isOld(rig) == true && HistoryStore.isOld(in: rig.folder))
        let history = try rig.make()
        await #expect(throws: StoreError.failed.shown) { try await history.begin() }
        #expect(history.state == .notOpened(isFull: false) && isOld(rig) == true)
        try store.unblock()
        try await desk(rig, live: history).retry()
        #expect(history.state == .recording && isOld(rig) == false)
        await rig.settle()
        #expect(try count(rig) == 3)
        context.close()
    }
    @Test func 库升不上去就不问也不存同意() async throws {
        let (rig, store) = try old { $0.consentedAt = nil }, context = rig.bench.settingsContext(for: Rig.id)
        try store.block()
        rig.fakes.prompts.answer = { _ in Answer(button: "start", choice: "7") }
        #expect(await !HistoryConsent.confirm(context))
        _ = try rig.make()
        await #expect(throws: ActionError.self) { try await rig.bench.run("clipboard.history.open") }
        #expect(rig.fakes.prompts.asked.map(\.title) == ["历史打不开，再试一次"] && isOld(rig) == true && rig.saved.consentedAt == nil)
        try store.unblock()
        #expect(await HistoryConsent.confirm(context))
        #expect(isOld(rig) == false && rig.saved.consentedAt != nil && !HistoryStore.isOld(in: rig.folder))
        #expect(try count(rig) == 3)
        context.close()
    }

    // MARK: 以库里的为准

    /// 重置过、损坏、换成默认值，三种都不许删。
    @Test(arguments: ["默认", "损坏", "重置"]) func 偏好不对时_开库维护看设置都一条不少(how: String) async throws {
        let rig = try await kept(), consented = rig.clock.now - 60, apps = [ExcludedApp(bundleID: "com.example.vault", name: "密码")]
        func spoil() throws {
            switch how {
            case "默认": try rig.preferences.save(HistorySettings(excluded: apps, isPaused: true, consentedAt: consented))
            case "损坏": try rig.preferences.save(["乱的"])
            default: rig.fakes.vault.reset(Rig.id)
            }
        }
        try spoil()
        await HistoryDesk.maintain(preferences: rig.preferences, folder: rig.folder, now: rig.clock.now)
        #expect(rig.saved.policy == unlimited)
        try spoil()
        #expect(await desk(rig).summary()?.count == 2 && rig.saved.policy == unlimited)
        // 只写策略，别的不动。
        if how == "默认" { #expect(rig.saved.isPaused && rig.saved.consentedAt == consented && rig.saved.excluded == apps) } else { #expect(rig.saved.consentedAt == nil) }
        try spoil()
        rig.fakes.prompts.answer = { _ in Answer(button: "start", choice: "7") }
        let history = try rig.make(), opening = Task { try await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel?.shows == 1 })
        await rig.settle()
        #expect(history.settings.policy == unlimited && rig.saved == history.settings && rig.saved.consentedAt != nil)
        #expect(try await rig.titles(history).count == 2)
        #expect(try count(rig) == 2)
        rig.panel?.close()
        _ = try await opening.value
    }
    /// 库还在开、手里只有偏好里那份时，统计顺带的清理不能照它删。
    @Test func 正在开库时来统计_不按偏好里的删() async throws {
        let stop = Stop(), rig = try await kept()
        try rig.preferences.save(HistorySettings(consentedAt: rig.clock.now))
        let history = try rig.make(StoreFaults(open: { stop.wait() })), starting = Task { try await history.begin() }
        #expect(await eventually { stop.hasArrived } && history.settings.policy == Policy())
        let counting = Task { await self.desk(rig, live: history).summary() }
        for _ in 0..<10 { await Task.yield() }
        stop.open()
        try await starting.value
        #expect(await counting.value?.count == 2)
        await rig.settle()
        #expect(try count(rig) == 2 && rig.saved.policy == unlimited)
    }
    @Test func 重置再同意_关着全部删除_再开启仍是不限() async throws {
        let rig = try await kept()
        rig.fakes.vault.reset(Rig.id)
        rig.fakes.prompts.answer = { _ in Answer(button: "start", choice: "7") }
        let context = rig.bench.settingsContext(for: Rig.id)
        #expect(await HistoryConsent.confirm(context))
        context.close()
        try await desk(rig).clear(.everything)
        #expect(!HistoryStore.exists(in: rig.folder) && rig.saved.policy == unlimited && rig.saved.consentedAt != nil)
        let history = try await rig.start()
        #expect(history.settings.policy == unlimited)
        // 开着时全部删除，偏好里那份就算又坏了也不影响。
        rig.fakes.vault.reset(Rig.id)
        try await history.clear(.everything)
        #expect(rig.saved.policy == unlimited)
        try await rig.bench.runtime.disable([Rig.id])
        #expect(try await HistoryStore(folder: rig.folder).open() == unlimited)
    }
    /// 开着、还没有实例：设置区先照偏好显示，用户看着错的值改，不算。
    @Test func 设置区第一次统计后换成库里的_之前的改动不算() async throws {
        let rig = try await kept()
        try rig.preferences.save(HistorySettings(consentedAt: rig.clock.now))
        try rig.bench.runtime.enable([Rig.id])
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context, counts: false)
        rig.fakes.prompts.answer = { _ in Answer(button: "change") }
        model.appear()
        #expect(model.settings.policy == Policy())
        model.change(to: "30 天") { $0.policy.keepAll(30) }
        #expect(await eventually { model.problem == "没有更改，再试一次" && model.settings.policy == unlimited })
        #expect(rig.saved.policy == unlimited && rig.fakes.prompts.asked.isEmpty)
        try rig.preferences.save(HistorySettings(consentedAt: rig.clock.now))
        let section = HistorySettingsModel(context)
        section.appear()
        #expect(await eventually { section.summary?.count == 2 } && section.settings.policy == unlimited)
        #expect(try count(rig) == 2)
        context.close()
    }

    // MARK: 开启的次序

    @Test func 到期的删不掉也已经在记录() async throws {
        let rig = try Rig(), store = HistoryStore(folder: try rig.fakes.folders.make(.content, for: Rig.id))
        try await store.open()
        _ = try await store.ingest(.text("早就到期", rich: [:]), now: rig.clock.now - 30 * 86400, generation: 0)
        await store.close()
        let database = try Database(rig.folder.appending(path: "history.sqlite"))
        try database.execute("CREATE TRIGGER jam BEFORE DELETE ON entry BEGIN SELECT RAISE(ABORT, 'x'); END")
        let history = try await rig.start()
        #expect(history.state == .recording)
        await rig.settle()
        try database.execute("DROP TRIGGER jam")
        await rig.copy("开头复制的")
        #expect(try await rig.titles(history) == ["开头复制的"])
    }
    /// 几万条到期时要清很久，这段时间复制的不能漏。
    @Test func 到期的还没清完就已经在记录() async throws {
        let stop = Stop(), rig = try Rig(), store = HistoryStore(folder: try rig.fakes.folders.make(.content, for: Rig.id))
        try await store.open()
        _ = try await store.ingest(.text("早就到期", rich: [:]), now: rig.clock.now - 30 * 86400, generation: 0)
        await store.close()
        // 次序错了会一直等下去，所以不在这里等它开好。
        let history = try rig.make(StoreFaults(beforeSweep: { stop.wait() })), starting = Task { try await history.begin() }
        #expect(await eventually { stop.hasArrived })
        #expect(history.state == .recording && history.sampler?.isRunning == true)
        rig.feed.copy("清的时候复制的")
        rig.clock.tick()
        #expect(try count(rig) == 1)
        stop.open()
        try await starting.value
        await rig.settle()
        #expect(try await rig.titles(history) == ["清的时候复制的"])
        #expect(try count(rig) == 1)
    }
    /// 图片一天就到期，文字七天：先存了文字，也要按图片的时间去看。
    @Test func 各类型时间不同_按先到期的那条去清() async throws {
        let rig = try Rig { $0.policy[.image] = 1 }, history = try await rig.start()
        await rig.copy("文字")
        rig.feed.copy(Rig.image()); await rig.tick()
        rig.clock.advance(days: 2)
        await rig.tick(); await rig.settle()
        #expect(rig.files("blobs") == [])
        #expect(try await rig.titles(history) == ["文字"])
    }
}
