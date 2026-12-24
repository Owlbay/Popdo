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
        for (time, row, moment) in cases { #expect((RowText.time(time, now: now, calendar), RowText.moment(time, now: now, calendar)) == (row, moment)) }
    }
    @Test func 大小() {
        #expect([0, 1, 214 * 1024, 1 << 20, 3 << 19, 42 << 20].map(RowText.size) == ["0 KB", "1 KB", "214 KB", "1 MB", "1.5 MB", "42 MB"])
        #expect(RowText.amount(HistorySummary(count: 128, bytes: 42 << 20)) == "128 条，42 MB")
        #expect(RowText.place(of: URL(filePath: "/Users/a/二期/验收/清单.pdf")) == "二期 / 验收")
    }
    @Test func 命中的每一处() {
        let text = "二期报价，报价 ＡＢＣ"
        #expect(RowText.matches(RowText.words("abc 报价"), in: text).map { String(text[$0]) } == ["报价", "报价", "ＡＢＣ"])
        #expect(RowText.matches([], in: text).isEmpty)
    }
}
