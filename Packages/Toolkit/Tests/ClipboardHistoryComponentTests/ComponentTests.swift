@testable import ClipboardHistory
import Contracts
import Foundation
import PluginRuntime
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 组件 {
    private let open: ActionID = "clipboard.history.open", pause: ActionID = "clipboard.history.pause", resume: ActionID = "clipboard.history.resume", toggle: ActionID = "clipboard.history.toggle"

    @Test func 清单() {
        let manifest = HistoryComponent.manifest
        #expect(!manifest.enabledByDefault && manifest.resume == "clipboard.history.watch" && manifest.data.map(\.clear) == ["clipboard.history.clear"])
        #expect(manifest.scopeTitles == ["clipboard.history.panel": "剪贴板历史"])
        let own = manifest.actions.filter { $0.scope == .global }
        #expect(own.allSatisfy { $0.suggestedKey == nil })
        // 功能页只列两行可设键的动作。
        #expect(own.filter { $0.entries.contains(.hotkey) }.map(\.title) == ["剪贴板历史", "暂停或继续记录"])
        #expect(own.filter { $0.entries.contains(.menu) }.map(\.title) == ["剪贴板历史", "暂停记录", "继续记录"])
        #expect(own.filter { $0.entries.isDisjoint(with: [.menu, .search, .hotkey]) }.map(\.id) == ["clipboard.history.watch", "clipboard.history.clear"])
        let fixed = manifest.actions.filter { $0.scope == "clipboard.history.panel" }.map { "\($0.title) \($0.suggestedKey?.displayText ?? "")\($0.isListed ? "" : " 不列")" }
        #expect(fixed == ["复制 ⏎", "复制为纯文本 ⇧⏎", "编辑 ⌘E", "收藏 ⌘D", "删除 ⌘⌫", "更多动作 ⌘K 不列"])
    }
    @Test func 没有同意就不采样() async throws {
        let rig = try Rig(consented: false), history = try await rig.start()
        #expect(history.state == .needsConsent && rig.clock.timers.isEmpty && rig.labels == [] && history.holdings.isEmpty)
        #expect(!HistoryComponent.wantsResume(ResumeProbe(preferences: rig.preferences) { _ in nil }))
        await #expect(throws: ActionError.cancelled) { try await rig.bench.run(self.open) }
        #expect(rig.fakes.prompts.asked.map(\.title) == ["从现在起记录复制的内容？"] && rig.panels.isEmpty && rig.saved.consentedAt == nil)
    }
    @Test func 打开时同意了就开始记_之前的内容不补录() async throws {
        let rig = try Rig(consented: false); let history = try rig.make()
        rig.feed.copy("同意之前复制的")
        rig.fakes.prompts.answer = { _ in Answer(button: "start", choice: "30") }
        let opening = Task { try await rig.bench.run(open) }
        #expect(await eventually { rig.panel?.shows == 1 })
        #expect(rig.saved.policy == Policy(keep: 30) && rig.saved.consentedAt == rig.clock.now && history.state == .recording)
        #expect(rig.feed.board.withLock { $0.dataReads } == 1)   // 当着用户的面试读一次，读到的丢掉
        await rig.tick()
        #expect(try await rig.titles(history) == [])
        rig.panel?.close()
        #expect(try await opening.value.kind == .empty)
        #expect(HistoryComponent.wantsResume(ResumeProbe(preferences: rig.preferences) { _ in nil }))
    }
    @Test func 再按一次回到同一扇面板() async throws {
        let rig = try Rig(); _ = try await rig.start()
        let first = Task { try await rig.bench.run(open) }
        #expect(await eventually { rig.panel?.shows == 1 })
        try await rig.bench.run(open)
        #expect(rig.panels.count == 1 && rig.panel?.shows == 2)
        rig.bench.router.sessions.forEach { rig.bench.router.cancel($0.id) }
        await #expect(throws: ActionError.cancelled) { try await first.value }
        #expect(rig.panel?.model.rows.isEmpty == true)
    }
    @Test func 暂停与继续() async throws {
        let rig = try Rig(), history = try await rig.start()
        #expect(history.holdings == [Holding(title: "剪贴板历史", symbol: "clipboard", count: 0, action: pause, detail: "正在记录")])
        #expect(history.activities == [Activity(id: "clipboard.history.recording", title: "记录剪贴板", symbol: "clipboard", detail: "复制时", state: .listening, control: pause)])
        #expect(rig.bench.router.availability(of: pause, from: .menu) == nil && rig.bench.router.availability(of: resume, from: .menu) == .stale)
        try await rig.bench.run(pause)
        #expect(history.state == .paused && rig.saved.isPaused && rig.clock.timers.isEmpty)
        #expect(history.holdings == [Holding(title: "剪贴板历史", symbol: "clipboard", count: 0, action: resume, detail: "已暂停")])
        #expect(history.activities.map(\.state) == [.paused])
        #expect(rig.fakes.notices.shown.isEmpty)
        #expect(rig.bench.router.availability(of: pause, from: .menu) == .stale)
        // 只有快捷键要出提示：别处看不到发生了什么。
        try await rig.bench.run(toggle, from: .hotkey)
        try await rig.bench.run(toggle, from: .hotkey)
        #expect(rig.fakes.notices.shown.map(\.title) == ["已继续记录", "已暂停记录"] && rig.saved.isPaused)
        // 暂停着也恢复，以暂停态待着。
        #expect(HistoryComponent.wantsResume(ResumeProbe(preferences: rig.preferences) { _ in nil }))
    }
    @Test func 暂停过的重启后仍是暂停() async throws {
        let rig = try Rig { $0.isPaused = true }, history = try await rig.start()
        #expect(history.state == .paused && rig.clock.timers.isEmpty && history.holdings.first?.detail == "已暂停")
    }
    @Test func 关闭后什么都不剩_数据还在() async throws {
        let rig = try Rig(), history = try await rig.start()
        await rig.copy("留下")
        let opening = Task { try await rig.bench.run(open) }
        #expect(await eventually { rig.panel?.shows == 1 })
        try await rig.bench.runtime.disable([Rig.id])
        #expect(rig.clock.timers.isEmpty && rig.front.observers == 0 && rig.bench.events.observerCount == 0 && rig.labels == [])
        await #expect(throws: ActionError.self) { try await opening.value }
        await #expect(throws: ActionError.self) { try await history.summary() }
        #expect(rig.isDatabaseClosed)
        let now = rig.clock.now, desk = HistoryDesk(live: nil, preferences: rig.preferences, folder: rig.folder, now: { now })
        #expect(await desk.summary()?.count == 1)
    }
    @Test func 库读不出来_打开时说明_清除后重新开始() async throws {
        let rig = try Rig()
        try rig.fakes.folders.make(.content, for: Rig.id)
        try Data(repeating: 9, count: 4096).write(to: rig.folder.appending(path: "history.sqlite"))
        let history = try await rig.start()   // 启动时不弹
        #expect(history.state == .unreadable && rig.clock.timers.isEmpty && history.holdings.isEmpty)
        await #expect(throws: ActionError.failed(.file, "历史读不出来，可以在设置里清除后重新开始")) { try await rig.bench.run(self.open) }
        rig.fakes.prompts.answer = { _ in Answer(button: "all") }
        _ = try await history.perform(Invocation(action: "clipboard.history.clear", source: .settings))
        #expect(rig.fakes.prompts.asked.last?.detail == "历史读不出来，会全部删除。删除后无法找回。")
        #expect(history.state == .recording)
        await rig.copy("重新开始")
        #expect(try await rig.titles(history) == ["重新开始"])
    }
    @Test func 清除动作先问留不留收藏() async throws {
        let rig = try Rig(), history = try await rig.start(), clear = Invocation(action: "clipboard.history.clear", source: .settings)
        _ = try await history.perform(clear)
        #expect(rig.fakes.prompts.asked.isEmpty)   // 没有记录就没有可问的
        for text in ["一", "二", "三"] { await rig.copy(text) }
        try await history.setFavorite(1, true)
        await #expect(throws: ActionError.cancelled) { _ = try await history.perform(clear) }
        let question = try #require(rig.fakes.prompts.asked.last)
        #expect(question.title == "清除剪贴板历史？" && question.detail == "共 3 条，其中 1 条收藏。删除后无法找回。")
        #expect(question.buttons.map(\.title) == ["取消", "全部删除", "只删未收藏的"])
        rig.fakes.prompts.answer = { _ in Answer(button: "rest") }
        _ = try await history.perform(clear)
        #expect(try await rig.titles(history) == ["一"])
        rig.fakes.prompts.answer = { _ in Answer(button: "all") }
        _ = try await history.perform(clear)
        #expect(rig.fakes.prompts.asked.last?.buttons.map(\.title) == ["取消", "全部删除"])   // 全是收藏，另一个按钮什么也不删
        #expect(try await rig.titles(history) == [])
    }
    @Test func 系统还会问时后台不读_去允许才读一次() async throws {
        let rig = try Rig()
        rig.feed.board.withLock { $0.access = .asks }
        let history = try await rig.start()
        await rig.copy("不能读")
        #expect(history.state == .noAccess && rig.feed.board.withLock { $0.dataReads } == 0 && history.holdings.isEmpty)
        await history.allowAccess()
        #expect(rig.feed.board.withLock { ($0.dataReads, $0.openedSettings) } == (1, 1) && history.state == .noAccess)
        rig.feed.board.withLock { $0.afterReading = .allowed }
        await history.allowAccess()
        #expect(history.state == .recording && rig.feed.board.withLock { $0.openedSettings } == 1)
    }
    @Test func 宿主还没给齐能力时造得出来_用到才说缺什么() async throws {
        let bench = Bench([PluginManifest(id: "clipboard", title: "剪贴板", components: [HistoryComponent.manifest])], types: [HistoryComponent.self])
        try bench.runtime.enable([Rig.id])
        await #expect(throws: ActionError.missing("host.preferences")) { try await bench.run(self.open) }
        try await bench.runtime.disable([Rig.id])
        #expect(bench.ledger.entries().isEmpty)
    }
}

@MainActor @Suite struct 放回剪贴板 {
    private func board(_ rig: Rig) -> [[PasteboardWrite]] { rig.feed.board.withLock { $0.written } }

    @Test func 默认带格式_纯文本只有文字_都不新增() async throws {
        let rig = try Rig(), history = try await rig.start(), rtf = Data("{\\rtf1}".utf8)
        rig.feed.copy(PasteboardSnapshot(text: "报价", rich: ["public.rtf": rtf]), types: ["public.rtf"]); await rig.tick()
        rig.clock.advance(60)
        await rig.copy("后来的")
        #expect(await history.copy(1, plain: false) == nil)
        await rig.tick()
        #expect(await history.copy(1, plain: true) == nil)
        await rig.tick()
        let words = Data("报价".utf8)
        #expect(board(rig) == [[PasteboardWrite(["public.utf8-plain-text": words, "public.rtf": rtf])], [PasteboardWrite(["public.utf8-plain-text": words])]])
        #expect(try await rig.titles(history).count == 2)
        #expect(try await history.rows([], nil, onlyFavorites: false).first { $0.id == 1 }?.copiedAt == rig.clock.now)
    }
    @Test func 图片与文件组照原样() async throws {
        let rig = try Rig(), history = try await rig.start(), files = [URL(filePath: "/a/二期 清单.pdf"), URL(filePath: "/a/b.txt")]
        rig.feed.copy(Rig.image()); await rig.tick()
        rig.feed.copy(PasteboardSnapshot(files: files)); await rig.tick()
        #expect(await history.copy(1, plain: false) == nil)
        #expect(await history.copy(2, plain: false) == nil)
        let expected = [[PasteboardWrite(["public.png": Rig.png()])], files.map { PasteboardWrite(["public.file-url": Data($0.absoluteString.utf8)]) }]
        #expect(board(rig) == expected)
    }
    @Test func 还原不了就不碰剪贴板() async throws {
        let rig = try Rig(), history = try await rig.start()
        rig.feed.copy(Rig.image()); await rig.tick()
        rig.feed.copy(PasteboardSnapshot(files: [URL(filePath: "/a/在.txt"), URL(filePath: "/a/不在.txt")])); await rig.tick()
        try FileManager.default.removeItem(at: rig.folder.appending(path: "blobs/1.png"))
        _ = rig.missingFiles.paths.withLock { $0.insert("/a/不在.txt") }
        #expect(await history.copy(1, plain: false) == .imageUnreadable)
        #expect(await history.copy(2, plain: false) == .filesMissing(1))
        #expect(board(rig).isEmpty)
        #expect(Copying.Refusal.imageUnreadable.text == "没有复制：图片读不出来" && Copying.Refusal.filesMissing(1).text == "没有复制：有 1 个文件找不到")
    }
    @Test func 写不进去() async throws {
        let rig = try Rig(), history = try await rig.start()
        await rig.copy("一")
        rig.feed.board.withLock { $0.refusesWriting = true }
        #expect(await history.copy(1, plain: false) == .notWritten && Copying.Refusal.notWritten.text == "没能写入剪贴板，再试一次")
    }
}
