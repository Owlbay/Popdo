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
        // 36 是按钮里字以外占的：固定 100 时「1,000 items」起就截掉了。
        for button in buttons() {
            let title = try #require(button.value as? String)
            #expect(button.frame.width >= (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width + 36, "\(title)")
        }
        context.close()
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
