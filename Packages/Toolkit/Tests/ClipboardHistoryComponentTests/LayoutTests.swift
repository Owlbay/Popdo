import AppKit
@testable import ClipboardHistory
import Contracts
import Foundation
@_spi(Appearance) import Look
import SwiftUI
import Testing
import ToolkitTestSupport

/// 只排版、不上屏。尺寸照画板 ClipHistory、ClipSettings。
@MainActor @Suite struct 版式 {
    private func open(_ contents: [PasteboardSnapshot]) async throws -> (Rig, HistoryPanelModel, Offscreen) {
        let rig = try Rig(), _ = try await rig.start()
        for content in contents { rig.feed.copy(content); await rig.tick() }
        Task { try? await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel?.model.isLoaded == true })
        let model = rig.panel!.model
        await rig.settle()
        let screen = Offscreen.host(HistoryPanelView(model: model, field: HistoryPanel.makeField()), width: HistoryLayout.width)
        screen.layOut()
        return (rig, model, screen)
    }
    private func has(_ screen: Offscreen, _ label: String) async -> Bool { await eventually { screen.elements.contains { $0.label?.contains(label) == true || ($0.value as? String)?.contains(label) == true } } }
    private func isTall(_ screen: Offscreen, _ height: CGFloat) async -> Bool { await eventually { screen.layOut(); return screen.size == CGSize(width: 720, height: height) } }

    @Test func 面板宽七百二_高四百四十四_条带另加() async throws {
        let (rig, model, screen) = try await open([PasteboardSnapshot(text: "周四前把二期报价发给采购"), PasteboardSnapshot(files: [URL(filePath: "/a/没了.txt")])])
        #expect(await isTall(screen, 444))
        try rig.bench.instance(HistoryComponent.self)?.setPaused(true, from: .menu)
        #expect(await isTall(screen, 444 + 48))
        #expect(await has(screen, "已暂停记录"))
        _ = rig.missingFiles.paths.withLock { $0.insert("/a/没了.txt") }
        model.runSelected()
        #expect(await isTall(screen, HistoryLayout.tallest))
        #expect(await has(screen, "没有复制：有 1 个文件找不到"))
        rig.panel?.close(); await rig.settle()
    }
    @Test func 每个控件都有名字() async throws {
        let (rig, model, screen) = try await open([PasteboardSnapshot(text: "周四前把二期报价发给采购"), Rig.image()])
        for name in ["全部", "文本", "网址", "图片", "文件", "只看收藏", "周四前把二期报价发给采购", "更多动作", "搜索剪贴板历史"] { #expect(await has(screen, name), "\(name)") }
        model.type("没有的")
        for name in ["没有匹配的记录", "清除筛选", "清除搜索"] { #expect(await has(screen, name), "\(name)") }
        rig.panel?.close(); await rig.settle()
    }
    /// 按钮的字与说明文字一样灰，看着像停用了。
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func 没有匹配时说明是灰的_清除筛选不是(_ look: NSAppearance.Name) async throws {
        let (rig, model, _) = try await open([PasteboardSnapshot(text: "周四前把二期报价发给采购")])
        model.type("没有的"); await rig.settle()
        let screen = Offscreen.host(HistoryPanelView(model: model, field: HistoryPanel.makeField()), width: HistoryLayout.width, look), image = screen.image()
        func isQuiet(_ name: String) throws -> Bool {
            let place = try #require(screen.elements.first { $0.label == name || $0.value as? String == name }).frame, quiet = (look == .aqua ? Theme.all[0].light : Theme.all[0].dark).quiet.nsColor
            let wanted = [quiet.redComponent, quiet.greenComponent, quiet.blueComponent].map { UInt8(($0 * 255).rounded()) }
            return TestImage.colors(image, in: place.applying(CGAffineTransform(scaleX: 2, y: 2))).contains(wanted)
        }
        #expect(try isQuiet("没有匹配的记录") && !isQuiet("清除筛选"))
        rig.panel?.close(); await rig.settle()
    }
    @Test func 很长的内容不撑破面板() async throws {
        let long = String(repeating: "很长的一行没有空格https://a.example/", count: 400)
        let (rig, _, screen) = try await open([PasteboardSnapshot(text: long + "\n" + long), PasteboardSnapshot(files: (0..<60).map { URL(filePath: "/a/\(long.prefix(80))/\($0)\(long.prefix(80)).txt") })])
        #expect(await isTall(screen, 444))
        rig.panel?.close(); await rig.settle()
    }
    /// 真的列表：滚到接近末尾接着取，来了新记录选中的一行在原处。
    @Test func 滚到末尾接着取_来新记录时位置不变() async throws {
        let rig = try Rig { $0.policy = Policy(keep: nil, count: nil, megabytes: nil) }, history = try await rig.start()
        await rig.settle()
        try rig.fill(1000)
        Task { try? await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel?.model.isLoaded == true })
        let model = rig.panel!.model, screen = Offscreen.host(HistoryPanelView(model: model, field: HistoryPanel.makeField()), width: HistoryLayout.width)
        func lists(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(lists) }
        #expect(await eventually { screen.layOut(); return lists(screen.view).first?.documentView?.frame.height == 200 * 41 - 1 })
        let list = try #require(lists(screen.view).first)
        /// 选中的那一行离列表顶边多远。
        func place() -> CGFloat { screen.layOut(); return CGFloat(model.rows.firstIndex { $0.id == model.selection } ?? -1) * 41 - list.contentView.bounds.minY }
        func isAt(_ y: CGFloat) async -> Bool { await eventually { screen.layOut(); return list.contentView.bounds.minY == y } }
        // 最上面时往下走三行，再来一条。
        model.move(3); await rig.settle()
        #expect(await isAt(-8))
        var before = place()
        rig.clock.advance(1); await rig.copy("新来的")
        #expect(await isAt(33)); #expect(place() == before)
        // 走出去：刚好整行露出来。
        model.move(20); #expect(await isAt(24 * 41 - 256))
        model.move(-20); #expect(await isAt(4 * 41 - 8))
        // 用滚轮滚到末尾。刚叫它滚过，等 SwiftUI 忙完这一次。
        for _ in 0..<5 { screen.layOut(); try await Task.sleep(for: .milliseconds(20)) }
        list.contentView.scroll(to: CGPoint(x: 0, y: list.documentView!.frame.height - 296))
        #expect(await eventually { screen.layOut(); return model.rows.count == 401 })
        #expect(await isAt(201 * 41 - 1 - 296))      // 接上一页时不动
        model.select(model.rows[199].id); await rig.settle()
        before = place()
        rig.clock.advance(1); await rig.copy("又来的")
        #expect(await eventually { place() == before }); #expect(model.rows.count == 402)
        #expect(model.run(HistoryComponent.Keys.delete)); await rig.settle()
        #expect(await eventually { place() == before })
        // 换词回到最上面。
        model.type("第"); await rig.settle()
        #expect(await isAt(-8)); #expect(model.rows.count == 200)
        // 没有结果再清掉，列表重新出现时也在最上面。
        model.move(100); await rig.settle(); model.type("没有的"); await rig.settle()
        #expect(await has(screen, "没有匹配的记录"))
        model.clearFilters(); await rig.settle()
        #expect(await eventually { screen.layOut(); return lists(screen.view).first { $0.frame.width > 400 }?.contentView.bounds.minY == -8 })
        rig.panel?.close(); await rig.settle(); _ = history
    }
    // MARK: 设置区，字与控件照画板 ClipSettings 那几张

    private func has(_ screen: Offscreen, all names: [String]) async { for name in names { #expect(await has(screen, name), "\(name)：\(screen.elements.compactMap { $0.label ?? $0.value as? String })") } }
    private func lacks(_ screen: Offscreen, _ names: [String]) async {
        for name in names { #expect(await eventually { !screen.elements.contains { $0.label?.contains(name) == true || ($0.value as? String)?.contains(name) == true } }, "\(name)") }
    }
    private func section(_ context: SettingsContext, anchor: String? = nil) -> Offscreen { Offscreen.host(HistorySettingsSection(context).environment(\.revealAnchor, anchor).frame(width: 588)) }
    private func section(model: HistorySettingsModel) -> Offscreen { Offscreen.host(HistorySettingsSection(model: model).frame(width: 588)) }
    /// 弹出按钮的名字与正选着的那一项。菜单要点开才有，这里不点。
    private func popUps(_ screen: Offscreen) -> [String] { screen.elements.filter { $0.role == .popUpButton }.map { "\($0.label ?? "")：\($0.value as? String ?? "")" } }
    private func canChoose(_ screen: Offscreen) -> [Bool] { screen.elements.filter { $0.role == .popUpButton }.map(\.isEnabled) }
    private func paused(at gate: Gate) -> StoreFaults { StoreFaults(pause: { if $0 == .batch { await gate.wait() } }) }
    private let small = [Stock(count: 96, each: 4400), Stock(kind: .url, count: 14, each: 1700, favorites: 6), Stock(kind: .image, count: 1015, each: 40 << 10)]

    @Test func 设置区_开着与关着() async throws {
        let rig = try await Rig.stocked(small, Policy()); try rig.preferences.save({ var settings = rig.saved; settings.excluded = [ExcludedApp(bundleID: "com.example.vault", name: "密码")]; settings.policy.count = 5000; return settings }())
        try Database(rig.folder.appending(path: "history.sqlite")).execute("UPDATE policy SET max_count = 5000")
        _ = try await rig.start()
        let context = rig.bench.settingsContext(for: Rig.id), on = section(context), status = Offscreen.host(HistoryStatusRow(context).frame(width: 588))
        await has(on, all: ["保存", "保存时间", "收藏除外", "最多条数", "最大容量", "占用空间", "共 1,125 条，收藏 6 条", "清理…", "文本", "96 条", "413 KB", "网址", "14 条", "23 KB", "图片", "1,015 条", "40 MB", "移除密码"])
        // 没有记录的类型不出现；「清除…」只在出了岔子时有。
        await lacks(on, ["文件", "清除…", "停止", "没有清理完"])
        #expect(status.size.height == 44)
        #expect(await has(status, "正在记录"))
        try await rig.bench.runtime.disable([Rig.id])
        await has(on, all: ["历史", "1,125 条，", " MB，到期删除", "清理…"])
        await lacks(on, ["保存时间", "占用空间", "清除…"]); await lacks(status, ["正在记录"])
        context.close()
    }
    @Test func 都不限时不说收藏除外与到期删除_没有收藏就不写() async throws {
        let rig = try await Rig.stocked([Stock(count: 3)]); _ = try await rig.start()
        let context = rig.bench.settingsContext(for: Rig.id), screen = section(context)
        await has(screen, all: ["共 3 条", "清理…"]); await lacks(screen, ["收藏"])
        try await rig.bench.runtime.disable([Rig.id])
        await has(screen, all: ["3 条，"]); await lacks(screen, ["到期删除"])
        context.close()
    }
    @Test func 没有记录与读不出来() async throws {
        let rig = try Rig(), _ = try await rig.start(), context = rig.bench.settingsContext(for: Rig.id), screen = section(context)
        await rig.settle()
        await lacks(screen, ["占用空间", "清理…"])
        try await rig.bench.runtime.disable([Rig.id])
        await has(screen, all: ["历史", "没有记录"]); await lacks(screen, ["清理…", "清除…"])
        context.close()

        let broken = try Rig(); _ = try broken.fakes.folders.make(.content, for: Rig.id)
        try Data("不是库".utf8).write(to: broken.folder.appending(path: "history.sqlite"))
        let second = broken.bench.settingsContext(for: Rig.id), off = section(second)
        await has(off, all: ["历史", "读不出来", "清除…"]); await lacks(off, ["清理…"])
        _ = try? await broken.make().begin()
        let status = Offscreen.host(HistoryStatusRow(second).frame(width: 588))
        await has(status, all: ["历史读不出来", "清除历史…"])
        await has(off, all: ["保存时间"]); await lacks(off, ["占用空间", "清除…"])
        second.close()
    }
    /// 画板 ClipStates：状态行与面板顶上的一句话、右边的按钮。
    @Test(arguments: ["剩余不够", "记录途中写满", "开库时写满"]) func 磁盘不够时状态行与面板说全句_给对按钮(why: String) async throws {
        let isFull = Flag(false), fault: @Sendable () throws(StoreError) -> Void = { () throws(StoreError) in if isFull.isOn { throw .full } }
        let rig = try Rig(), history = try rig.make(why == "开库时写满" ? StoreFaults(open: fault) : StoreFaults(commit: fault))
        if why == "开库时写满" { isFull.isOn = true }
        _ = try? await history.begin()
        await rig.copy("一")
        if why == "剩余不够" { rig.disk.free = 0 } else { isFull.isOn = true }
        await rig.copy("二")
        let context = rig.bench.settingsContext(for: Rig.id), status = Offscreen.host(HistoryStatusRow(context).frame(width: 588))
        func buttons(_ screen: Offscreen) -> [String] { screen.elements.filter { $0.role == .button }.compactMap(\.label) }
        let title = why == "剩余不够" ? "没有在记录：磁盘剩余不到 1 GB" : "没有在记录：磁盘已满"
        await has(status, all: [title]); await lacks(status, ["正在记录"])
        #expect(await eventually { buttons(status) == ["剩余不够": [], "记录途中写满": ["清除历史…"], "开库时写满": ["重试", "清除历史…"]][why] }, "\(buttons(status))")
        #expect(status.size.height == 44)
        context.close()
        guard why != "开库时写满" else { return }       // 库没开成，面板打不开
        let model = HistoryPanelModel(history); model.open()
        #expect(await eventually { model.isLoaded })
        await rig.settle()
        let panel = Offscreen.host(HistoryPanelView(model: model, field: HistoryPanel.makeField()), width: HistoryLayout.width)
        #expect(await isTall(panel, 444 + 48))
        await has(panel, all: [title])
        if why == "剩余不够" { await lacks(panel, ["清除历史…"]) } else {
            await has(panel, all: ["清除历史…"])
            panel.elements.first { $0.role == .button && $0.label == "清除历史…" }?.press()
            #expect(await eventually { rig.fakes.reveal.targets == [.feature("clipboard", anchor: "clear")] })
        }
        model.close(); await rig.settle()
    }
    /// 重置过设置、库又打不开时，去开启只会说打不开。能清的地方在状态行，清完重新问、重新记。
    @Test(arguments: [StoreError.unreadable, .full], [true, false]) func 重置后库打不开_状态行给清除_清完能重新开始(error: StoreError, hasInstance: Bool) async throws {
        let isBroken = Flag(), rig = try await Rig.stocked([Stock(count: 3)], faults: StoreFaults(open: { () throws(StoreError) in if isBroken.isOn { throw error } }))
        rig.fakes.vault.reset(Rig.id)
        if hasInstance {
            _ = try rig.make()
            await #expect(throws: ActionError.self) { try await rig.bench.run("clipboard.history.open") }
        } else { try rig.bench.runtime.enable([Rig.id]) }
        #expect(rig.fakes.prompts.asked.isEmpty)
        let context = rig.bench.settingsContext(for: Rig.id), status = Offscreen.host(HistoryStatusRow(context).frame(width: 588)), screen = section(context)
        func buttons() -> [String] { status.elements.filter { $0.role == .button }.compactMap(\.label) }
        func clear() { status.elements.first { $0.role == .button && $0.label == "清除历史…" }?.press() }
        let title = error == .full ? "没有在记录：磁盘已满" : "历史读不出来"
        await has(status, all: [title]); #expect(buttons() == ["清除历史…"])
        await has(screen, all: ["保存时间"]); await lacks(screen, ["占用空间", "清除…"])
        // 取消就什么都不删。
        clear()
        #expect(await eventually { rig.fakes.prompts.asked.count == 1 }); await rig.settle()
        #expect(try rig.stored() == 3)
        // 文件删掉就有地方了。
        rig.fakes.prompts.answer = { _ in isBroken.isOn = false; return Answer(button: "all") }
        #expect(await eventually { clear(); return rig.fakes.prompts.asked.count > 1 })
        await lacks(status, [title, "清除历史…"])
        #expect(!HistoryStore.exists(in: rig.folder) && !rig.saved.isPaused && rig.saved.consentedAt == nil)
        rig.fakes.prompts.answer = { Answer(button: "start", choice: $0.choice?.selected) }
        let history = try rig.make(), opening = Task { try? await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel?.model.isLoaded == true } && history.state == .recording)
        #expect(rig.fakes.prompts.asked.last?.title == "从现在起记录复制的内容？")
        rig.panel?.close(); _ = await opening.value
        await has(status, all: ["正在记录"])
        await rig.settle(); context.close()
    }
    /// 没有同意而库好好的，状态行照旧空着。
    @Test func 重置后库打得开_状态行不出现() async throws {
        let rig = try await Rig.stocked([Stock(count: 3)]); rig.fakes.vault.reset(Rig.id); _ = try rig.make()
        let context = rig.bench.settingsContext(for: Rig.id), status = Offscreen.host(HistoryStatusRow(context).frame(width: 588)), screen = section(context)
        await has(screen, all: ["共 3 条", "清理…"]); await rig.settle()
        #expect(status.size.height == 0 && !status.elements.contains { $0.role == .button })
        context.close()
    }
    /// 菜单里没有的值显示成空的，所以挨个选一遍就知道档位齐不齐。
    @Test func 每个档位都选得到_按类型展开四行() async throws {
        let rig = try await Rig.stocked([]); _ = try await rig.start()
        let context = rig.bench.settingsContext(for: Rig.id), screen = section(context), desk = HistoryDesk(context)
        func shows(_ expected: [String]) async -> Bool { await eventually { popUps(screen) == expected } }
        #expect(await shows(["保存时间：不限", "最多条数：不限", "最大容量：不限"]))
        let counts = ["100 条", "500 条", "1,000 条", "5,000 条", "1 万条"], sizes = ["100 MB", "200 MB", "500 MB", "1 GB", "5 GB", "20 GB"], days = ["1 天", "7 天", "30 天", "90 天", "1 年"]
        for (index, day) in days.enumerated() {
            try await desk.apply { $0.policy = Policy(keep: Policy.days[index], count: Policy.counts[index], megabytes: Policy.megabytes[index]) }
            #expect(await shows(["保存时间：\(day)", "最多条数：\(counts[index])", "最大容量：\(sizes[index])"]), "\(popUps(screen))")
        }
        let height = screen.size.height
        try await desk.apply { $0.policy = Policy(keep: nil, count: nil, megabytes: 20480); $0.policy[.image] = 30; $0.policy[.files] = 90 }
        #expect(await shows(["保存时间：按类型", "文本保存时间：不限", "网址保存时间：不限", "图片保存时间：30 天", "文件保存时间：90 天", "最多条数：不限", "最大容量：20 GB"]), "\(popUps(screen))")
        screen.layOut()
        #expect(screen.size.height == height + 4 * 36 + 4)
        #expect(await has(screen, "收藏除外"))
        context.close()
    }
    @Test func 正在清理与改紧之后_第一行显示进度() async throws {
        let gate = Gate(), rig = try await Rig.stocked([Stock(count: 2056)]), history = try await rig.start(paused(at: gate)); await rig.settle()
        let context = rig.bench.settingsContext(for: Rig.id), screen = section(context), desk = HistoryDesk(context)
        try desk.clean(await desk.preview(Cleanup(kinds: [.text])))
        await has(screen, all: ["共 1,556 条", "已删 500 / 2,056", "进行中", "停止"]); await lacks(screen, ["清理…"])
        #expect(canChoose(screen) == [true, true, true])
        gate.open()
        await lacks(screen, ["占用空间"])      // 一条不剩
        context.close(); withExtendedLifetime(history) {}

        let second = Gate(), tight = try await Rig.stocked([Stock(count: 1600)]); _ = try await tight.start(paused(at: second)); await tight.settle()
        let other = tight.bench.settingsContext(for: Rig.id), after = section(other)
        await has(after, all: ["共 1,600 条"])     // 出现时的那次统计会顺带清一遍，没做完就改紧的话它也跟着删
        try await HistoryDesk(other).apply { $0.policy.count = 100 }
        await has(after, all: ["共 1,100 条", "已删 500 / 1,500", "进行中"]); await lacks(after, ["清理…", "停止"])
        #expect(await eventually { canChoose(after) == [false, false, false] })
        second.open()
        await has(after, all: ["共 100 条", "清理…"])
        #expect(await eventually { canChoose(after) == [true, true, true] })
        other.close()
    }
    @Test(arguments: [true, false]) func 没有清理完_磁盘已满时给清除(isFull: Bool) async throws {
        let rig = try await Rig.stocked([Stock(count: 3)], faults: StoreFaults(commit: { () throws(StoreError) in throw isFull ? .full : .failed }))
        let context = rig.bench.settingsContext(for: Rig.id), screen = section(context), desk = HistoryDesk(context)
        try desk.clean(await desk.preview(Cleanup(kinds: [.text])))
        await has(screen, all: ["历史", "3 条，", isFull ? "没有清理完：磁盘已满" : "没有清理完：保存时出错"])
        if isFull { await has(screen, all: ["清除…"]) } else { await lacks(screen, ["清除…"]) }
        context.close()
    }
    /// 磁盘满着，关着时库都打不开：一进来就满的，和点了「清理…」才知道的，都要有点得成的「清除…」。
    @Test(arguments: [true, false]) func 关着时磁盘已满_给清除_点了清得掉(isFullAtFirst: Bool) async throws {
        let isFull = Flag(isFullAtFirst), rig = try await Rig.stocked([Stock(count: 3)], faults: StoreFaults(open: { () throws(StoreError) in if isFull.isOn { throw .full } }))
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context), screen = section(model: model)
        if isFullAtFirst {
            await has(screen, all: ["历史", "磁盘已满", "清除…"]); await lacks(screen, ["清理…", "没有清理", "读不出来"])
            // 腾出空间后再来，照常。
            isFull.isOn = false; model.appear()
            await has(screen, all: ["3 条，", "清理…"]); await lacks(screen, ["磁盘已满", "清除…"])
            isFull.isOn = true
        } else {
            await has(screen, all: ["3 条，", "清理…"]); await lacks(screen, ["清除…"])
            isFull.isOn = true
        }
        model.openCleanup(); model.cleaner?.cleanup.kinds = [.text]
        await has(screen, all: ["3 条，", "没有清理：磁盘已满", "清除…"])
        rig.fakes.prompts.answer = { _ in Answer(button: "all") }
        screen.elements.first { $0.role == .button && $0.label == "清除…" }?.press()
        await has(screen, all: ["历史", "没有记录"]); await lacks(screen, ["磁盘已满", "清除…"])
        #expect(!HistoryStore.exists(in: rig.folder))
        context.close()
    }
    /// 悬停提示。`Offscreen` 不给，自己沿旁白的树找。
    private func help(_ screen: Offscreen, where isMatch: (String) -> Bool) -> String? {
        func walk(_ node: NSObject, _ depth: Int) -> [NSObject] {
            let children = node.responds(to: Selector(("accessibilityChildren"))) ? node.perform(Selector(("accessibilityChildren")))?.takeUnretainedValue() as? [NSObject] ?? [] : []
            return depth > 40 ? [] : [node] + children.flatMap { walk($0, depth + 1) }
        }
        func read(_ node: NSObject, _ name: String) -> String? {
            guard node.responds(to: Selector(name)), let found = node.perform(Selector(name))?.takeUnretainedValue() else { return nil }
            return (found as? NSAttributedString)?.string ?? found as? String
        }
        _ = screen.elements      // 先叫 SwiftUI 把树建起来
        return walk(screen.view, 0).first { node in ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].contains { read(node, $0).map(isMatch) == true } }.flatMap { read($0, "accessibilityHelp") }
    }
    /// 几百条很短的文字，内容不到 10 KB，库里的索引比它大得多。
    @Test func 合计写磁盘上实际占的_索引在悬停提示里() async throws {
        let rig = try await Rig.stocked([Stock(count: 400), Stock(kind: .url, count: 400)]); _ = try await rig.start(); await rig.settle()
        let context = rig.bench.settingsContext(for: Rig.id), screen = section(context), found = await HistoryDesk(context).usage(), usage = try #require(found)
        let size = RowText.size(usage.bytes), content = RowText.size(usage.summary.bytes)
        #expect(usage.index > 0 && size != content)
        func total() -> String? { screen.elements.lazy.compactMap { $0.label ?? $0.value as? String }.first { $0.hasPrefix("共 800 条") } }
        #expect(await eventually { total()?.contains(size) == true }, "\(total() ?? "没有")")
        #expect(total()?.contains(content) == false)
        #expect(help(screen) { $0.hasPrefix("共 800 条") } == "含搜索索引 \(RowText.size(usage.index))")
        context.close()
    }
    /// 从提示跳来，页面一出现就滚过去：那时条数还没数出来，也要有地方停。
    @Test func 提示跳来_条数没数出来也有第一行() async throws {
        let stop = Stop(), rig = try await Rig.stocked([Stock(count: 3)]), history = try await rig.start(); await rig.settle()
        let blocking = Task { try await history.use("挡住") { _ throws(StoreError) in stop.wait() } }
        #expect(await eventually { stop.hasArrived })
        let context = rig.bench.settingsContext(for: Rig.id), plain = section(context), screen = section(context, anchor: "clear")
        #expect(screen.labels.contains("占用空间") && !plain.labels.contains("占用空间"))
        let height = screen.size.height - plain.size.height
        #expect(height > 60)
        stop.open()
        _ = try await blocking.value
        await has(screen, all: ["共 3 条"])
        context.close()
    }

    /// 能清的地方在哪，就标哪一行：平时是「占用空间」第一行，磁盘已满、读不出来时是状态行，关着时是「历史」。
    @Test(arguments: ["开着", "关着", "读不出来", "磁盘已满", "记录途中写满", "剩余不够", "重置后读不出来"]) func 提示跳来_标出的只有一行(state: String) async throws {
        let rig = try await Rig.stocked([Stock(count: 3)])
        switch state {
        case "开着": _ = try await rig.start()
        case "读不出来":
            try Data("不是库".utf8).write(to: rig.folder.appending(path: "history.sqlite"))
            _ = try? await rig.make().begin()
        case "磁盘已满": _ = try? await rig.make(StoreFaults(open: { () throws(StoreError) in throw .full })).begin()
        case "记录途中写满": _ = try await rig.start(StoreFaults(commit: { () throws(StoreError) in throw .full })); await rig.copy("存不下")
        case "剩余不够": _ = try await rig.start(); rig.disk.free = 1 << 30; await rig.copy("存不下")
        case "重置后读不出来":
            try Data("不是库".utf8).write(to: rig.folder.appending(path: "history.sqlite"))
            rig.fakes.vault.reset(Rig.id); _ = try rig.make()
        default: break
        }
        await rig.settle()
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        model.appear()
        if state != "磁盘已满" { #expect(await eventually { model.usage != nil }) }
        await rig.settle()
        func picture(_ view: some View, _ anchor: String?) async throws -> CFData {
            let screen = Offscreen.host(view.environment(\.revealAnchor, anchor).frame(width: 588).frame(minHeight: 1))      // 关着时状态行是空的，没有高度画不出来
            for _ in 0..<5 { screen.layOut(); try await Task.sleep(for: .milliseconds(10)) }
            return try #require(screen.image().dataProvider?.data)
        }
        let section = HistorySettingsSection(model: model), status = HistoryStatusRow(model: model)
        let isInSection = try await picture(section, "clear") != picture(section, nil), isInStatus = try await picture(status, "clear") != picture(status, nil)
        #expect(isInSection == ["开着", "关着", "剩余不够"].contains(state) && isInStatus == ["读不出来", "磁盘已满", "记录途中写满", "重置后读不出来"].contains(state))
        context.close()
    }

    // MARK: 清理面板，照画板 ClipCleanup、ClipCleanupStates

    /// 点了几次「删除」「取消」。
    @MainActor private final class Clicks { var deleted = 0, cancelled = 0 }
    private func sheet(_ rig: Rig, hasFavorites: Bool = true) -> (CleanupModel, Clicks, Offscreen) {
        let desk = HistoryDesk(live: nil, preferences: rig.preferences, folder: rig.folder, now: { [clock = rig.clock] in clock.now })
        let model = CleanupModel({ desk }, onFailure: { Issue.record("\($0)") }), clicks = Clicks()
        return (model, clicks, Offscreen.host(CleanupSheet(model: model, hasFavorites: hasFavorites, delete: { clicks.deleted += 1 }, cancel: { clicks.cancelled += 1 })))
    }
    @Test func 清理面板_字与控件() async throws {
        let rig = try await Rig.stocked([Stock(count: 2056, each: 4 << 20), Stock(kind: .files, count: 76, each: 283)])
        let (model, _, screen) = sheet(rig)
        #expect(screen.size.width == 440)
        await has(screen, all: ["清理剪贴板历史", "类型", "文本", "网址", "图片", "文件", "复制于", "大小", "收藏", "收藏的也删除", "取消", "删除"])
        await lacks(screen, ["腾出", "没有符合的记录", "不删原件"])
        let boxes = screen.elements.filter { $0.role == .checkBox }.map { $0.value as? Int }
        #expect(popUps(screen) == ["复制于：不限", "大小：不限"] && boxes == [0, 0, 0, 0, 0])
        for (days, title) in zip([1, 7, 30, 90, 365], ["1 天以前", "7 天以前", "30 天以前", "90 天以前", "1 年以前"]) {
            model.cleanup.olderThanDays = days; model.cleanup.largerThanMegabytes = [1: 1, 7: 10, 30: 50][days]
            #expect(await eventually { popUps(screen) == ["复制于：\(title)", "大小：\([1: "大于 1 MB", 7: "大于 10 MB", 30: "大于 50 MB"][days] ?? "不限")"] }, "\(popUps(screen))")
        }
        model.cleanup = Cleanup()
        #expect(screen.labeled("删除")?.isEnabled == false)
        #expect(help(screen) { $0 == "删除" } == "⌘⌫")
        let height = screen.size.height
        screen.elements.first { $0.role == .checkBox && $0.label == "文本" }?.press()
        #expect(await eventually { model.cleanup.kinds == [.text] })
        await has(screen, all: ["腾出 8 GB，删除后无法找回", "删除 2,056 条"]); await lacks(screen, ["不删原件"])
        model.cleanup.kinds = [.files]
        await has(screen, all: ["腾出 21 KB，删除后无法找回", "文件只删记录，不删原件", "删除 76 条"])
        model.cleanup.olderThanDays = 365
        await has(screen, all: ["没有符合的记录"]); await lacks(screen, ["腾出", "不删原件", "76 条"])
        #expect(screen.labeled("删除")?.isEnabled == false)
        screen.layOut()
        #expect(screen.size.height == height)       // 换条件时面板不跳
        model.close()
        // 没有收藏时不出现这一行。
        await lacks(sheet(rig, hasFavorites: false).2, ["收藏", "也删除"])
    }
    /// 照应用的分法：先当快捷键，没人要再交给窗口。
    private func press(_ screen: Offscreen, _ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: screen.window.windowNumber,
                                                 context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        if !screen.window.performKeyEquivalent(with: event) { screen.window.sendEvent(event) }
    }
    @Test func 清理面板_只有命令删除键能删_回车不行_Esc取消() async throws {
        let rig = try await Rig.stocked([Stock(count: 3)]), (model, clicks, screen) = sheet(rig)
        func yield() async throws { for _ in 0..<10 { screen.layOut(); try await Task.sleep(for: .milliseconds(5)) } }
        // 一个类型都没勾：按键也无效。
        try press(screen, 51, "\u{7F}", .command); try await yield()
        #expect(clicks.deleted == 0)
        model.cleanup.kinds = [.text]
        await has(screen, all: ["删除 3 条"])
        try press(screen, 36, "\r"); try press(screen, 76, "\u{3}"); try press(screen, 51, "\u{7F}"); try press(screen, 36, "\r", .command); try await yield()
        #expect(clicks.deleted == 0 && clicks.cancelled == 0)
        try press(screen, 51, "\u{7F}", .command); try await yield()
        #expect(clicks.deleted == 1 && clicks.cancelled == 0)
        // 换了条件、还没数出来，和没有符合的，都按不动。
        model.cleanup.kinds = [.url]
        await has(screen, all: ["没有符合的记录"])
        try press(screen, 51, "\u{7F}", .command); try await yield()
        #expect(clicks.deleted == 1)
        try press(screen, 53, "\u{1B}"); try await yield()
        #expect(clicks.cancelled == 1 && clicks.deleted == 1)
        model.close()
    }
}
