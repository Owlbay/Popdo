@testable import ClipboardHistory
import Foundation
import Testing

@Suite struct 文字写法 {
    private var calendar: Calendar { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return calendar }
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))! }

    @Test func 时间() {
        let now = date(2026, 12, 24, 10, 0)   // 周四
        let cases: [(Date, String, String)] = [
            (date(2026, 12, 24, 9, 5), "9:05", "今天 9:05"), (date(2026, 12, 23, 23, 59), "昨天", "昨天 23:59"), (date(2026, 12, 22, 16, 40), "周二", "周二 16:40"),
            (date(2026, 12, 18, 0, 0), "周五", "周五 0:00"), (date(2026, 12, 17, 23, 0), "12月17日", "12月17日 23:00"), (date(2025, 11, 30, 8, 0), "2025年11月30日", "2025年11月30日 8:00"),
        ]
        // 地区与小时制写明，不跟跑测试的这台机器。
        let china = Locale(identifier: "zh_CN")
        for (time, row, moment) in cases { #expect((RowText.time(time, now: now, calendar, locale: china), RowText.moment(time, now: now, calendar, locale: china)) == (row, moment)) }
    }
    @Test func 时间_十二小时制与英文地区() {
        let now = date(2026, 12, 24, 10, 0), today = date(2026, 12, 24, 9, 5), lastYear = date(2025, 11, 30, 20, 0)
        let american = Locale(identifier: "zh-Hans_US"), english = Locale(identifier: "en_US")
        #expect(RowText.time(today, now: now, calendar, locale: american) == "上午9:05" && RowText.moment(lastYear, now: now, calendar, locale: american) == "2025年11月30日 晚上8:00")
        // 系统在上午、下午前放的是窄的不换行空格。
        #expect(RowText.time(today, now: now, calendar, locale: english) == "9:05\u{202F}AM" && RowText.time(lastYear, now: now, calendar, locale: english) == "Nov 30, 2025")
        #expect(RowText.moment(lastYear, now: now, calendar, locale: english) == "11/30/25 8:00\u{202F}PM")
    }
    @Test func 大小() {
        #expect([0, 1, 214 * 1024, 1 << 20, 3 << 19, 42 << 20].map(RowText.size) == ["0 KB", "1 KB", "214 KB", "1 MB", "1.5 MB", "42 MB"])
        #expect(RowText.amount(Usage(kinds: [.text: Quota.Sum(count: 12_480, bytes: 1)], bytes: 42 << 20)) == "12,480 条，42 MB")
        #expect(RowText.place(of: URL(filePath: "/Users/a/二期/验收/清单.pdf")) == "二期 / 验收")
    }
    @Test func 大小满一吉写GB_条数满千加千分位() {
        #expect([1023 << 20, 1 << 30, 3 << 29, 8_600 << 20, 20 << 30].map(RowText.size) == ["1023 MB", "1 GB", "1.5 GB", "8.4 GB", "20 GB"])
        #expect([0, 999, 1000, 12_480, 1_234_567].map(RowText.count) == ["0 条", "999 条", "1,000 条", "12,480 条", "1,234,567 条"])
    }
    /// 菜单与询问共用。「1 万条」只在菜单里。
    @Test func 档位() {
        #expect(Policy.days.map(RowText.days) == ["1 天", "7 天", "30 天", "90 天", "1 年"])
        #expect(Policy.counts.map(RowText.countStep) == ["100 条", "500 条", "1,000 条", "5,000 条", "1 万条"] && RowText.count(10_000) == "10,000 条")
        #expect(Policy.megabytes.map(RowText.capacity) == ["100 MB", "200 MB", "500 MB", "1 GB", "5 GB", "20 GB"])
        #expect(HistoryKind.allCases.map(\.title) == ["文本", "网址", "图片", "文件"])
    }
    @Test func 命中的每一处() {
        let text = "二期报价，报价 ＡＢＣ"
        #expect(RowText.matches(RowText.words("abc 报价"), in: text).map { String(text[$0]) } == ["报价", "报价", "ＡＢＣ"])
        #expect(RowText.matches([], in: text).isEmpty)
    }
}
