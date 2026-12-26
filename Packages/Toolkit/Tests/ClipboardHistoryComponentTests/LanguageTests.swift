import AppKit
@testable import ClipboardHistory
import Contracts
import Foundation
import Testing
import ToolkitTestSupport
import Words

/// 换了界面语言，旧库照样读得出、显示得出、清理得掉；存盘的值不带语言。
@MainActor @Suite struct 换界面语言 {
    /// 界面语言一个进程只定一次，另起一个英文的。
    @Test func 英文界面下的旧库() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await Self.old()
        }
    }
    @Test func 英文的弹出按钮放得下最长的一档() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await Self.popUps()
        }
    }
    private static func popUps() async throws {
        let rig = try Rig { $0.policy = Policy(keep: nil, count: 10_000, megabytes: 20 << 10) }
        _ = try await rig.start()
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        model.appear()
        let page = Offscreen.host(HistorySettingsSection(model: model), width: 394)
        func buttons() -> [Offscreen.Element] { page.elements.filter { $0.role == .popUpButton } }
        #expect(await eventually { page.layOut(width: 394); return buttons().contains { $0.value as? String == "10,000 items" } })
        // 比系统按钮自己要的窄，字不截断，但会往左挤，三个的字对不齐。
        for button in buttons() {
            let title = try #require(button.value as? String), plain = NSPopUpButton()
            plain.addItem(withTitle: title)
            #expect(button.frame.width >= plain.fittingSize.width, "\(title)")
        }
        #expect(buttons().count == 3 && Set(buttons().map(\.frame.width)).count == 1)
        context.close()
    }
    /// 每件没做成的事接「再试一次」：中文与原来拼出来的一样，英文是整句，不混用标题的大小写。
    @Test(.enabled(if: Words.language == .zhHans && !Words.isLong)) func 中文没做成的几句() {
        #expect(HistorySettingsModel.Undone.allCases.map(\.title) == ["没有保存", "没有更改", "没有清除", "没有清理", "没有清理完", "没有添加"])
        for one in HistorySettingsModel.Undone.allCases { #expect(HistorySettingsModel.sentence(.stale, one) == "\(one.title)，再试一次") }
    }
    @Test func 英文的设置区与清理面板() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await Self.wording()
        }
    }
    private static func wording() async throws {
        #expect(HistorySettingsModel.Undone.allCases.map { HistorySettingsModel.sentence(.stale, $0) } == [
            "Couldn’t save. Try again.", "Couldn’t change the setting. Try again.", "Couldn’t clear history. Try again.",
            "Couldn’t clean up. Try again.", "Couldn’t finish cleaning up. Try again.", "Couldn’t add the app. Try again.",
        ])
        #expect(HistorySettingsModel.sentence(.failed(.diskFull, "The disk is full"), .change) == "Couldn’t Change Setting: The disk is full")
        for (favorites, total) in [(1, "1,203 items (1 starred)"), (0, "1,203 items")] {
            let rig = try await Rig.stocked([Stock(count: 1203, favorites: favorites)])
            _ = try await rig.start(); await rig.settle()
            let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
            model.appear()
            let page = Offscreen.host(HistorySettingsSection(model: model), width: 394)
            func shows(_ text: String, on page: Offscreen) async -> Bool { await eventually { page.layOut(); return page.elements.contains { $0.label?.contains(text) == true || ($0.value as? String)?.contains(text) == true } } }
            #expect(await shows("History Limits", on: page))
            #expect(await shows(total, on: page))
            #expect(HistoryConsent.question(Policy(), count: 0).rows.map(\.title).contains("Keep"))   // 开启确认里那一行不跟着改
            model.openCleanup()
            let cleaner = try #require(model.cleaner), sheet = Offscreen.host(CleanupSheet(model: cleaner, hasFavorites: favorites > 0, delete: {}, cancel: {}))
            #expect(sheet.elements.filter { $0.role == .popUpButton }.map { $0.value as? String } == ["Any", "Any"])
            cleaner.cleanup.includesFavorites = true; cleaner.cleanup.kinds = [.text]
            #expect(await shows("Delete 1,203 Items", on: sheet))
            context.close()
        }
    }
    @Test func 英文的询问与面板里的一条() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await Self.asking()
        }
    }
    private static func asking() async throws {
        // 标题每个实词大写；数字和单位不会拆到两行。
        let start = HistoryConsent.question(Policy(), count: 0)
        #expect(start.title == "Start Recording What You Copy?")
        #expect(start.rows.contains { $0.text.contains("500\u{A0}items") && $0.text.contains("200\u{A0}MB") }, "\(start.rows.map(\.text))")
        let prompts = FakePrompts(), desk = prompts.service(for: Owner(component: Rig.id, ledger: Ledger())), impact = HistoryDesk.Impact(removed: 3, favoritesExceed: false)
        for (limit, kind) in [("30 days", HistoryKind.image), ("1,000 items", nil), ("200 MB", nil)] as [(String, HistoryKind?)] { _ = await HistoryQuestions.lower(to: limit, of: kind, impact, desk) }
        #expect(prompts.asked.map(\.title) == ["Keep Images for Only 30 Days?", "Limit History to 1,000 Items?", "Limit History to 200 MB?"])
        // 旁白念的是这一条，不是「网址」那一类。
        let rig = try Rig(), _ = try await rig.start()
        rig.feed.copy(PasteboardSnapshot(text: "https://example.com/a")); await rig.tick()
        Task { try? await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel?.model.isLoaded == true })
        await rig.settle()
        let screen = Offscreen.host(HistoryPanelView(model: rig.panel!.model, field: HistoryPanel.makeField()), width: HistoryLayout.width)
        #expect(await eventually { screen.layOut(); return screen.elements.contains { $0.label?.hasPrefix("Link, ") == true } }, "\(screen.elements.compactMap(\.label))")
        rig.panel?.close(); await rig.settle()
    }
    /// 预览栏一行放得下「标签　时间」：栏宽 264，两边各 18，两处间距各 12。
    @Test func 英文十二小时制的复制时间放得下() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await Self.moments()
        }
    }
    private static func moments() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23))), english = Locale(identifier: "en_US")
        func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width }
        let room = HistoryLayout.preview - 36 - 24 - width("Date Copied")
        for days in 0...800 {
            let moment = RowText.moment(now.addingTimeInterval(Double(days) * -86_400 - 37_000), now: now, calendar, locale: english)
            #expect(width(moment) <= room, "\(moment)")
        }
    }
    private static func old() async throws {
        #expect(Words.language == .en)
        let rig = try Rig(consented: false), store = try OldStore(in: try rig.fakes.folders.make(.content, for: Rig.id))
        // 中文界面时存下的标题。
        for (index, title) in ["周会纪要", "报价单.pdf 等 2 个"].enumerated() { try store.add(title, daysAgo: Double(400 - index * 399), from: rig.clock.now) }
        var settings = HistorySettings(policy: Policy(keep: nil, count: 1000, megabytes: nil), excluded: [ExcludedApp(bundleID: "com.example.vault", name: "密码")],
                                       consentedAt: rig.clock.now)
        rig.fakes.vault.reset(Rig.id)
        try rig.preferences.save(settings)

        let history = try await rig.start()
        #expect(try await rig.titles(history) == ["报价单.pdf 等 2 个", "周会纪要"])
        #expect(rig.saved == settings)
        // 之后复制的多个文件，标题跟这时的界面语言。
        rig.feed.copy(PasteboardSnapshot(files: [URL(filePath: "/tmp/a.txt"), URL(filePath: "/tmp/b.txt")])); await rig.tick()
        await rig.settle()
        #expect(try await rig.titles(history).first == "a.txt (2 items)")

        let desk = HistoryDesk(live: history, preferences: rig.preferences, folder: rig.folder, now: { [clock = rig.clock] in clock.now })
        #expect(await desk.summary()?.count == 3)
        let plan = try await desk.preview(Cleanup(kinds: [.text], olderThanDays: 365))
        #expect(plan.count == 1)
        try desk.clean(plan)
        await rig.settle()
        #expect(try await rig.titles(history) == ["a.txt (2 items)", "报价单.pdf 等 2 个"])
        settings.isPaused = true
        try history.setPaused(true, from: .menu)
        #expect(rig.saved == settings)
    }
}
