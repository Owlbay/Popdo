@testable import ClipboardHistory
import Contracts
import Foundation
import Testing
import ToolkitTestSupport

private let gib = 1 << 30

/// 磁盘快满与写满。有的测试挡住读余量或存储的那条线程，所以一个接一个跑。
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct 磁盘余量 {
    private func texts(_ notice: Notice) -> [String?] { [notice.title, notice.detail, notice.button] }
    private let low = ["没有存进历史", "磁盘剩余不到 1 GB", "清理历史…"]
    /// 「没有在记录」的两种仍留意着复制：定时器在走，账上有「记录剪贴板」，能暂停。
    private func isWatching(_ rig: Rig, _ history: HistoryComponent) -> Bool {
        rig.clock.timers.count == 1 && rig.labels == ["记录剪贴板"] && rig.front.observers >= 1 && history.availability(of: "clipboard.history.pause") == nil
            && history.holdings == [Holding(title: "剪贴板历史", symbol: "clipboard", count: 0, action: "clipboard.history.pause", detail: "没有在记录")]
            // 「正在运行」页列在「一直开着」：监听没停，不能看不见。
            && history.activities == [Activity(id: "clipboard.history.recording", title: "记录剪贴板", symbol: "clipboard", detail: "没有在记录", state: .listening, control: "clipboard.history.pause")]
    }
    /// 存过「旧的」，之后磁盘不够，「新的」没存下。
    private func short(_ faults: StoreFaults = StoreFaults()) async throws -> (Rig, HistoryComponent) {
        let rig = try Rig(), history = try await rig.start(faults)
        await rig.copy("旧的")
        rig.disk.free = gib - 1
        await rig.copy("新的")
        #expect(history.state == .diskLow)
        return (rig, history)
    }

    // MARK: 剩余不到 1 GB

    @Test func 差一字节就不存_说明原因_重复的照存_恢复后下一次复制就存下() async throws {
        let rig = try Rig(), history = try await rig.start()
        await rig.copy("一")
        #expect(rig.disk.reads == 1 && history.state == .recording)      // 读不到余量，照存
        rig.disk.free = gib + 5
        await rig.copy("二二")      // 6 字节
        #expect(history.state == .diskLow && isWatching(rig, history))
        #expect(rig.fakes.notices.shown.map(texts) == [low] && rig.fakes.notices.shown[0].stays)
        #expect(try await rig.titles(history) == ["一"])
        rig.clock.advance(60)
        await rig.copy("一")
        #expect(try await history.rows([], nil, onlyFavorites: false).map(\.copiedAt) == [rig.clock.now])
        #expect(history.state == .recording)        // 剩余在 1 GB 以上，存成了就回到正在记录
        rig.disk.free = gib - 1
        await rig.copy("三")
        await rig.copy("一")
        #expect(history.state == .diskLow && isWatching(rig, history))      // 只更新了时间，换成新内容还是存不下
        await rig.copy("四"); await rig.copy("五")
        #expect(rig.fakes.notices.shown.map(texts) == [low, low])      // 存成过一次，所以又说一次；之后不再说
        rig.disk.free = gib + 6
        await rig.copy("二二")
        #expect(history.state == .recording && rig.fakes.notices.visible.isEmpty && history.holdings.first?.detail == "正在记录")
        #expect(try await Set(rig.titles(history)) == ["一", "二二"])
        #expect(rig.disk.readsOnMain == 0)
    }
    /// 取一次数据目录就要建一遍、改两次权限，不能每复制一次都在主线程上来一遍。
    @Test func 复制与重看余量都不再取数据目录() async throws {
        let rig = try Rig(), history = try await rig.start()
        await rig.settle()
        rig.fakes.folders.error = .failed(.file, "不该再取")
        rig.disk.free = 0
        await rig.copy("一")
        #expect(history.state == .diskLow && rig.disk.reads == 1)
        rig.disk.free = gib
        history.lookAtSpace()
        await rig.settle()
        #expect(history.state == .recording && rig.disk.reads == 2)
    }
    @Test func 历史补不上差额时没有按钮() async throws {
        let rig = try Rig(), history = try await rig.start()
        await rig.copy("一")
        rig.disk.free = 0
        await rig.copy("二")
        #expect(rig.fakes.notices.shown.map(texts) == [["没有存进历史", "磁盘剩余不到 1 GB", nil]] && history.state == .diskLow)
    }
    @Test func 清理历史停在占用空间那一行() async throws {
        let (rig, _) = try await short()
        #expect(rig.fakes.notices.press("清理历史…") && rig.fakes.notices.visible.isEmpty)
        #expect(rig.fakes.reveal.targets == [.feature("clipboard", anchor: "clear")])
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        #expect(model.state == .diskLow && !model.clearsInStatus)
        context.close()
    }
    /// 不自动删旧的。
    @Test func 不够时一条旧的也不删() async throws {
        let rig = try await Rig.stocked([Stock(count: 500)], Policy()), history = try await rig.start()
        rig.disk.free = 0
        await rig.copy("新的")
        #expect(history.state == .diskLow)
        #expect(try rig.stored() == 500)
    }
    @Test func 暂停与锁屏排在前面_继续后还说不够() async throws {
        let (rig, history) = try await short()
        try history.setPaused(true, from: .menu)
        #expect(history.state == .paused && rig.clock.timers.isEmpty && rig.labels == [])
        try history.setPaused(false, from: .menu)
        #expect(history.state == .diskLow && isWatching(rig, history))
        rig.bench.events.send(.locked)
        #expect(history.state == .locked)
        rig.bench.events.send(.unlocked)
        #expect(history.state == .diskLow)
        await rig.settle()
    }
    /// 余量读得慢，读回来时用户已经做了别的：不存，也不改状态、不提示。
    @Test(arguments: ["暂停", "清除", "停用"]) func 余量读取迟到_作废(act: String) async throws {
        let rig = try Rig(), history = try await rig.start()
        await rig.copy("旧的")
        rig.disk.free = 0
        let stop = rig.disk.block()
        rig.feed.copy("新的"); rig.clock.tick()
        #expect(await eventually { stop.hasArrived })
        let acting = Task {
            switch act {
            case "暂停": try history.setPaused(true, from: .menu)
            case "清除": try await history.clear(.everything)
            default: try await rig.bench.runtime.disable([Rig.id])
            }
        }
        for _ in 0..<10 { await Task.yield() }
        stop.open()
        try await acting.value
        await rig.settle()
        #expect(rig.fakes.notices.shown.isEmpty)
        #expect(try rig.stored() == (act == "清除" ? 0 : 1))
        if act == "停用" { return }
        if act == "暂停" { #expect(history.state == .paused); try history.setPaused(false, from: .menu) }
        #expect(history.state == .recording)
    }

    // MARK: 重新看余量

    @Test(arguments: ["打开设置", "打开面板", "清理结束", "清除"]) func 重新看到够了就回到正在记录(when: String) async throws {
        let (rig, history) = try await short(), context = rig.bench.settingsContext(for: Rig.id), desk = HistoryDesk(context)
        func look() async throws {
            switch when {
            case "打开设置": HistorySettingsModel(context, counts: false).appear()
            case "打开面板":
                Task { try? await rig.bench.run("clipboard.history.open") }
                #expect(await eventually { rig.panel?.model.isLoaded == true })
                rig.panel?.close()
            case "清理结束":
                try desk.clean(await desk.preview(Cleanup(kinds: [.text])))
                #expect(await eventually { desk.cleaning == nil })
            default: try await desk.clear(.unfavorited)
            }
            await rig.settle()
        }
        let reads = rig.disk.reads
        try await look()
        #expect(history.state == .diskLow && rig.disk.reads == reads + 1)       // 看了，还是不够
        rig.disk.free = gib
        if ["清理结束", "清除"].contains(when) {
            rig.disk.free = nil; await rig.copy("再来"); rig.disk.free = gib - 1; await rig.copy("还是不够")
            #expect(history.state == .diskLow)
            rig.disk.free = gib
        }
        try await look()
        #expect(history.state == .recording && rig.disk.readsOnMain == 0)
        // 不缺就不看。
        let before = rig.disk.reads
        HistorySettingsModel(context, counts: false).appear()
        await rig.settle()
        #expect(rig.disk.reads == before)
        context.close()
    }
    /// 看的时候又复制过，以那一次的为准。
    @Test func 重看的结果迟到_不盖掉后来的() async throws {
        let (rig, history) = try await short()
        rig.disk.free = gib
        let stop = rig.disk.block()
        history.lookAtSpace()
        #expect(await eventually { stop.hasArrived })
        rig.disk.free = 0
        rig.feed.copy("又一条"); rig.clock.tick()
        #expect(await eventually { rig.disk.reads == 4 && history.sampler?.working == nil })
        stop.open()
        await rig.settle()
        #expect(history.state == .diskLow)
        // 看着的时候停用。
        let last = rig.disk.block()
        history.lookAtSpace()
        #expect(await eventually { last.hasArrived })
        let disabling = Task { try await rig.bench.runtime.disable([Rig.id]) }
        for _ in 0..<10 { await Task.yield() }
        last.open()
        try await disabling.value
        #expect(rig.labels == [] && rig.isDatabaseClosed)
    }

    // MARK: 磁盘已满

    @Test func 记录途中写满_状态与清除一致_存成一次就好() async throws {
        let isFull = Flag(false), faults = StoreFaults(commit: { () throws(StoreError) in if isFull.isOn { throw .full } })
        let rig = try Rig(), history = try await rig.start(faults)
        await rig.copy("一")
        isFull.isOn = true
        await rig.copy("二")
        #expect(history.state == .diskFull && isWatching(rig, history))
        #expect(rig.fakes.notices.shown.map(texts) == [["没有存进历史", "磁盘已满", "清除历史…"]])
        // 余量看着够也不改口，下一次存成才算好；余量不够也不换说法。
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        model.appear(); await rig.settle()
        #expect(model.state == .diskFull && model.clearsInStatus)
        rig.disk.free = 0
        await rig.copy("三")
        #expect(history.state == .diskFull && rig.fakes.notices.shown.count == 1)
        rig.disk.free = nil; isFull.isOn = false
        await rig.copy("四")
        #expect(history.state == .recording && rig.fakes.notices.visible.isEmpty)
        // 再满一次，用「清除…」清：直接删文件，不用先写日志。
        isFull.isOn = true
        await rig.copy("五")
        #expect(history.state == .diskFull)
        rig.fakes.prompts.answer = { _ in Answer(button: "all") }
        model.clear()
        #expect(await eventually { history.state == .recording })
        await rig.settle()
        #expect(try rig.stored() == 0 && model.problem == nil)
        context.close()
    }
    @Test func 写满后腾出一点但不到1GB_改说剩余不够() async throws {
        let isFull = Flag(false), rig = try Rig(), history = try await rig.start(StoreFaults(commit: { () throws(StoreError) in if isFull.isOn { throw .full } }))
        await rig.copy("一")
        isFull.isOn = true
        await rig.copy("二")
        isFull.isOn = false; rig.disk.free = gib - 1
        await rig.copy("一")        // 只更新时间，写进去了
        #expect(history.state == .diskLow && rig.fakes.notices.visible.isEmpty)
        await rig.copy("二")
        #expect(rig.fakes.notices.visible.map(texts) == [low])
    }
    /// 写不进去的消息回来时已经暂停了：那一次本来就作废。
    @Test func 写满的消息迟到_暂停过就不算() async throws {
        let stop = Stop(), rig = try Rig(), history = try await rig.start(StoreFaults(rename: { () throws(StoreError) in stop.wait(); throw .full }))
        rig.feed.copy(Rig.image()); rig.clock.tick()
        #expect(await eventually { stop.hasArrived })
        try history.setPaused(true, from: .menu)
        stop.open()
        await rig.settle()
        try history.setPaused(false, from: .menu)
        #expect(history.state == .recording && rig.fakes.notices.shown.isEmpty)
    }
    /// 开库时就满：状态行说得一样，「清除…」做得成。
    @Test func 开库时写满_清除做得成() async throws {
        let isFull = Flag(), rig = try await Rig.stocked([Stock(count: 3)]), history = try rig.make(StoreFaults(open: { () throws(StoreError) in if isFull.isOn { throw .full } }))
        _ = try? await history.begin()
        #expect(history.state == .notOpened(isFull: true))
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        model.appear(); await rig.settle()
        #expect(model.clearsInStatus)
        // 文件删掉就有地方了。
        rig.fakes.prompts.answer = { _ in isFull.isOn = false; return Answer(button: "all") }
        model.clear()
        #expect(await eventually { history.state == .recording })
        await rig.settle()
        #expect(try rig.stored() == 0 && rig.saved.policy == Policy(keep: nil, count: nil, megabytes: nil))
        context.close()
    }
    /// 功能页右键菜单的「清除数据…」：数不出条数不等于读不出来。
    @Test func 磁盘已满时清除动作不说读不出来() async throws {
        let isFull = Flag(), rig = try await Rig.stocked([Stock(count: 3)]), history = try rig.make(StoreFaults(open: { () throws(StoreError) in if isFull.isOn { throw .full } }))
        let clear = Invocation(action: "clipboard.history.clear", source: .settings)
        await #expect(throws: ActionError.cancelled) { _ = try await history.perform(clear) }
        #expect(rig.fakes.prompts.asked.map(\.detail) == ["会全部删除。删除后无法找回。"])
        #expect(try rig.stored() == 3)       // 没答应就什么都没删
        rig.fakes.prompts.answer = { _ in isFull.isOn = false; return Answer(button: "all") }
        _ = try await history.perform(clear)
        #expect(try rig.stored() == 0 && history.state == .recording)
        await rig.settle()
    }
    /// 上限写法与设置区相同：满千加千分位，满 1 GB 写 GB。
    @Test func 收藏占满的提示照上限的写法() async throws {
        let rig = try await Rig.stocked([Stock(count: 5000, favorites: 5000)], Policy(keep: nil, count: 5000, megabytes: 1024)); _ = try await rig.start()
        await rig.copy("放不下")
        #expect(rig.fakes.notices.shown.last.map(texts) == ["已复制，但没有存进历史", "收藏占满了 5,000 条", "管理收藏"])
        try Database(rig.folder.appending(path: "history.sqlite")).execute("DELETE FROM entry WHERE id > 1; UPDATE entry SET bytes = \(gib)")
        await rig.copy("还是放不下")
        #expect(rig.fakes.notices.shown.last.map(texts) == ["已复制，但没有存进历史", "收藏占满了 1 GB", "管理收藏"])
    }
}
