@testable import ClipboardHistory
import Contracts
import Foundation
import Synchronization
import Testing
import ToolkitTestSupport

private let unlimited = Policy(keep: nil, count: nil, megabytes: nil)

/// 记录很多时：分批清理、整理、查找都不挡着复制与开关。
@MainActor @Suite struct 大量记录 {
    private func desk(_ rig: Rig, live: HistoryComponent? = nil) -> HistoryDesk {
        HistoryDesk(live: live, preferences: rig.preferences, folder: rig.fakes.folders.existing(.content, of: Rig.id), now: { [clock = rig.clock] in clock.now })
    }
    private func raw(_ rig: Rig, _ sql: String) throws -> Int64? { try Database(rig.folder.appending(path: "history.sqlite")).query(sql) { $0.int(0) }.first }
    private func count(_ rig: Rig) throws -> Int64? { try raw(rig, "SELECT count(*) FROM entry") }
    /// 关着，库里有这么多条文字，都是 `daysAgo` 天前的。
    private func rig(_ count: Int, _ policy: Policy = Policy(), daysAgo: Double = 0) async throws -> Rig {
        let rig = try Rig { $0.policy = policy }, store = HistoryStore(folder: try rig.fakes.folders.make(.content, for: Rig.id))
        try await store.open(policy)
        await store.close()
        try fill(rig, count, daysAgo: daysAgo)
        return rig
    }
    private func fill(_ rig: Rig, _ count: Int, daysAgo: Double = 0) throws {
        let time = (rig.clock.now - daysAgo * 86400).timeIntervalSince1970
        try Database(rig.folder.appending(path: "history.sqlite")).execute("""
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < \(count))
            INSERT INTO entry(kind, hash, title, search, body, bytes, copied_at, created_at) SELECT 1, randomblob(32), '第' || i || '条', '内容', hex(zeroblob(500)), 10, \(time) - i, 0 FROM n
            """)
    }
    /// 旧版的库，几千条，升级后还要整个重写。
    private func oldRig() throws -> Rig {
        let rig = try Rig { $0.policy = unlimited }
        _ = try OldStore(in: try rig.fakes.folders.make(.content, for: Rig.id))
        try fill(rig, 3000)
        return rig
    }
    /// 停在第一次让出的地方，直到放行。
    private func paused(at gate: Gate) -> StoreFaults { StoreFaults(pause: { if $0 == .batch { await gate.wait() } }) }

    // MARK: 分批清

    @Test func 两千条到期时开启_第一批之后复制的就能入库() async throws {
        let gate = Gate(), rig = try await rig(2000, daysAgo: 30), history = try await rig.start(paused(at: gate))
        #expect(await eventually { gate.arrivals == 1 } && history.state == .recording)
        rig.feed.copy("清的时候复制的"); rig.clock.tick()
        #expect(await eventually { (try? self.count(rig)) == 1001 })     // 清了一批，存下的这条又顺带清一批
        gate.open()
        await rig.settle()
        #expect(try await rig.titles(history) == ["清的时候复制的"])
        #expect(try count(rig) == 1)
    }
    @Test func 改紧删到一半停用_关着维护后收敛到上限() async throws {
        let gate = Gate(), rig = try await rig(2100, Policy(count: 5000)), history = try await rig.start(paused(at: gate))
        await rig.settle()
        let applying = Task { try await self.desk(rig, live: history).apply { $0.policy.count = 1000 } }
        // 第一批之后才停用：设置已经生效。
        #expect(await eventually { gate.arrivals == 1 } && rig.saved.policy == Policy(count: 1000))
        let closing = Task { try await rig.bench.runtime.disable([Rig.id]) }
        #expect(await eventually { rig.clock.timers.isEmpty })      // 收尾开始了
        gate.open()
        try await applying.value; try await closing.value
        #expect(try count(rig) == 1600 && raw(rig, "SELECT unfinished FROM policy") == 1 && rig.isDatabaseClosed)
        await HistoryDesk.maintain(preferences: rig.preferences, folder: rig.folder, now: rig.clock.now)
        #expect(try count(rig) == 1000 && raw(rig, "SELECT unfinished FROM policy") == 0)
    }
    @Test func 改紧没删完就退出_下次开启接着删() async throws {
        let rig = try await rig(1600), store = HistoryStore(folder: rig.folder)
        try await store.open()
        try await store.adopt(Policy(count: 100), now: rig.clock.now)
        await store.close()
        let history = try await rig.start()
        await rig.settle()
        #expect(try await history.summary().count == 100)
    }
    /// 早就超过最多条数的（取消过收藏），改松保存时间时不问、也一条不删。
    @Test(arguments: [true, false]) func 早已超过上限时改松_不问也不删(isLive: Bool) async throws {
        let rig = try await rig(600)
        if isLive { _ = try await rig.start(); await rig.settle() }
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        model.appear()
        #expect(await eventually { model.summary?.count == 600 })
        model.keepAll(nil)
        #expect(await eventually { rig.saved.policy == Policy(keep: nil) })
        await rig.settle()
        #expect(rig.fakes.prompts.asked.isEmpty && model.problem == nil && model.progress == nil)
        #expect(try count(rig) == 600 && raw(rig, "SELECT unfinished FROM policy") == 0)
        context.close()
    }
    /// 改紧时没删成，下一次复制只带走一批，剩下的在后台接着删。
    @Test func 复制顺带删一批_其余在后台接着删() async throws {
        let rig = try await rig(1600), history = try await rig.start()
        await rig.settle()
        try await history.use("改策略") { [now = rig.clock.now] store throws(StoreError) in try await store.adopt(Policy(count: 100), now: now) }
        #expect(try count(rig) == 1600)
        await rig.copy("新的")
        #expect(try count(rig) == 100)
        #expect(try await rig.titles(history).first == "新的" && rig.fakes.notices.shown.isEmpty)
    }

    /// 清理要很久时，收藏不等它：星标马上变，紧接着的回车也有用。
    @Test func 清到一半在面板里收藏_不等清完() async throws {
        let gate = Gate(), rig = try await rig(1600), store = HistoryStore(folder: rig.folder)
        try await store.open()
        try await store.adopt(Policy(count: 100), now: rig.clock.now)
        await store.close()
        let history = try await rig.start(paused(at: gate))
        #expect(await eventually { gate.arrivals == 1 })
        let opening = Task { _ = try await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel?.model.isLoaded == true })
        let model = try #require(rig.panel?.model), chosen = try #require(model.selection)
        #expect(model.run(HistoryComponent.Keys.favorite))
        #expect(await eventually { model.rows.first?.isFavorite == true && model.selection == model.rows[1].id })
        model.runSelected()
        #expect(await eventually { rig.feed.board.withLock { $0.written.count } == 1 })
        #expect(try model.failure == nil && raw(rig, "SELECT unfinished FROM policy") == 1)      // 还没清完
        gate.open()
        rig.panel?.close()      // 复制成了早就收起了；没成也不挂在这里
        _ = try await opening.value
        await rig.settle()
        #expect(try count(rig) == 100 && raw(rig, "SELECT id FROM entry WHERE favorite = 1") == chosen)
        #expect(history.state == .recording)
    }
    @Test func 清不动时收藏照样算数() async throws {
        let rig = try await rig(3, daysAgo: 8)
        try Database(rig.folder.appending(path: "history.sqlite")).execute("CREATE TRIGGER jam BEFORE DELETE ON entry BEGIN SELECT RAISE(ABORT, 'x'); END")
        let history = try await rig.start()
        await rig.copy("新的")
        try await history.setFavorite(2, true)
        #expect(try raw(rig, "SELECT id FROM entry WHERE favorite = 1") == 2)
    }
    /// 从设置区清，或从功能页清（那是运行时要先等的一次调用），途中停用都马上停得下来。
    @Test(arguments: [false, true]) func 只删未收藏的途中停用_停得干净_其余完整(isAction: Bool) async throws {
        let gate = Gate(), rig = try await rig(1600), history = try await rig.start(paused(at: gate))
        await rig.settle()
        try await history.setFavorite(1, true)
        rig.fakes.prompts.answer = { _ in Answer(button: "rest") }
        let clearing = Task { if isAction { _ = try await rig.bench.run("clipboard.history.clear", from: .settings) } else { try await history.clear(.unfavorited) } }
        #expect(await eventually { gate.arrivals == 1 })
        let closing = Task { try await rig.bench.runtime.disable([Rig.id]) }
        #expect(await eventually { rig.bench.runtime.state(of: Rig.id) == .stopping })
        gate.open()
        try await closing.value
        _ = try? await clearing.value
        #expect(rig.isDatabaseClosed && rig.labels == [])
        #expect(try count(rig) == 1100 && raw(rig, "SELECT count(*) FROM entry WHERE favorite = 1") == 1)
        #expect(await desk(rig).summary()?.count == 1100)      // 剩下多少照实说
    }

    // MARK: 核对文件与整库重写

    @Test func 没有主的文件_看设置时不核对_开始记录与维护时才删() async throws {
        let rig = try await rig(1)
        #expect(await desk(rig).summary()?.count == 1)      // 目录在这时备好
        func leave() throws { try Data().write(to: rig.folder.appending(path: "blobs/77.png")) }
        try leave()
        #expect(await desk(rig).summary()?.count == 1 && rig.files("blobs") == ["77.png"])
        await HistoryDesk.maintain(preferences: rig.preferences, folder: rig.folder, now: rig.clock.now)
        #expect(rig.files("blobs") == [])
        try leave()
        _ = try await rig.start()
        await rig.settle()
        #expect(rig.files("blobs") == [])
    }
    /// 整理时存储一直占着，谁来都要马上让开；下次开库再做。
    @Test(arguments: ["复制", "面板", "停用"]) func 开着整库重写时来了别的_马上让开(who: String) async throws {
        let stop = Stop(), looks = Mutex(0), rig = try oldRig()
        let history = try await rig.start(StoreFaults(whileRunning: { if looks.withLock({ $0 += 1; return $0 == 10 }) { stop.wait() } }))
        #expect(await eventually { stop.hasArrived } && history.state == .recording)
        var opening: Task<Void, any Error>?, closing: Task<Void, any Error>?
        switch who {
        case "复制": rig.feed.copy("整理时复制的"); rig.clock.tick()
        case "面板": opening = Task { _ = try await rig.bench.run("clipboard.history.open") }
        default: closing = Task { try await rig.bench.runtime.disable([Rig.id]) }
        }
        #expect(await eventually { who == "停用" ? rig.clock.timers.isEmpty : rig.labels.contains(who == "复制" ? "保存复制的内容" : "打开剪贴板历史") })
        stop.open()
        if who == "面板" { #expect(await eventually { rig.panel?.model.rows.count == 200 }); rig.panel?.close(); _ = try await opening?.value }
        try await closing?.value
        await rig.settle()
        #expect(who == "面板" || looks.withLock { $0 } == 10)      // 没有再往下做；面板取第一页时也会问，数不准，看下面有没有重写成
        #expect(try raw(rig, "PRAGMA auto_vacuum") == 0 && count(rig) == (who == "复制" ? 3001 : 3000))
        if who != "停用" { try await rig.bench.runtime.disable([Rig.id]) }
        _ = try await rig.start()
        await rig.settle()
        #expect(try raw(rig, "PRAGMA auto_vacuum") == 2 && count(rig) == (who == "复制" ? 3001 : 3000))
    }
    @Test func 维护时有人排着队就不重写_没人时才做() async throws {
        let rig = try oldRig(), folder = rig.folder
        await Turn.take(folder)
        let maintaining = Task { await HistoryDesk.maintain(preferences: rig.preferences, folder: folder, now: rig.clock.now) }
        for _ in 0..<5 { await Task.yield() }
        let counting = Task { await self.desk(rig).summary() }
        for _ in 0..<5 { await Task.yield() }
        Turn.pass(folder)
        await maintaining.value
        #expect(await counting.value?.count == 3000)
        #expect(try raw(rig, "PRAGMA auto_vacuum") == 0 && raw(rig, "PRAGMA user_version") == 2)
        await HistoryDesk.maintain(preferences: rig.preferences, folder: folder, now: rig.clock.now)
        #expect(try raw(rig, "PRAGMA auto_vacuum") == 2 && count(rig) == 3000)
    }

    // MARK: 查找

    @Test func 换了词或关了面板_上一次查询停下_同时的复制存得下() async throws {
        let stop = Stop(), looks = Mutex(-1), rig = try await rig(3000, unlimited)
        // 从 0 数起才拦；每次拦在查到一半的地方。
        let history = try await rig.start(StoreFaults(whileRunning: { if looks.withLock({ if $0 >= 0 { $0 += 1 }; return $0 == 4 }) { stop.wait() } }))
        await rig.settle()
        for isClosing in [false, true] {
            let opening = isClosing ? Task { _ = try await rig.bench.run("clipboard.history.open") } : nil
            if isClosing { #expect(await eventually { rig.panel?.model.rows.isEmpty == false }) }
            looks.withLock { $0 = 0 }
            let arrived = stop.count, old = Task { try await history.page(["没有这个词"], nil, onlyFavorites: false) }
            #expect(await eventually { stop.count == arrived + 1 })
            rig.feed.copy("查找时复制的\(isClosing)"); rig.clock.tick()
            var new: Task<[HistoryRow], any Error>?
            if isClosing { rig.panel?.close() } else { new = Task { try await history.page(["查找时"], nil, onlyFavorites: false) } }
            for _ in 0..<10 { await Task.yield() }
            stop.open()
            await #expect(throws: ActionError.cancelled) { _ = try await old.value }
            if let new { #expect(try await new.value.allSatisfy { $0.title.hasPrefix("查找时") }) }
            await rig.settle()
            _ = try await opening?.value
            #expect(try await history.page(["查找时"], nil, onlyFavorites: false).count == (isClosing ? 2 : 1), "\(isClosing)")
        }
    }
    @Test func 面板一页两百条_接着取完() async throws {
        let rig = try await rig(450, unlimited), history = try await rig.start()
        await rig.settle()
        let first = try await history.page([], nil, onlyFavorites: false)
        await rig.copy("取第二页之前")
        let second = try await history.page([], nil, onlyFavorites: false, after: first.last), third = try await history.page([], nil, onlyFavorites: false, after: second.last)
        #expect((first.count, second.count, third.count) == (200, 200, 50))
        #expect(Set((first + second + third).map(\.id)).count == 450)
        #expect(try await rig.titles(history).count == 451)      // 不分页的照旧取全部
    }
}
