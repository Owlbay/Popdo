import Foundation
import Words

/// 时间、大小与命中词的写法。纯函数。
enum RowText {
    /// 列表行尾：今天 9:32、昨天、七天内写周几、更早写日期，跨年带年份。
    static func time(_ date: Date, now: Date, _ calendar: Calendar = .current, locale: Locale = Words.locale) -> String {
        switch days(date, now, calendar) {
        case 0: clock(date, calendar, locale)
        case 1: tr("昨天")
        default: day(date, now, calendar, locale)
        }
    }
    /// 预览栏：同一套日子的写法，都带上几点几分。
    static func moment(_ date: Date, now: Date, _ calendar: Calendar = .current, locale: Locale = Words.locale) -> String {
        let clock = clock(date, calendar, locale)
        return switch days(date, now, calendar) {
        case 0: tr("今天 \(clock)")
        case 1: tr("昨天 \(clock)")
        // 预览栏窄，英文 12 小时制下「Dec 23, 2025 at 12:26 PM」放不下：跨年的日期写成数字。
        default: String(format: tr(key: .init("history.moment", defaultValue: "%1$@ %2$@", comment: "哪一天、几点几分复制的")), day(date, now, calendar, locale, isNumeric: locale.language.languageCode == .english), clock)
        }
    }
    private static func days(_ date: Date, _ now: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    }
    private static func style(_ calendar: Calendar, _ locale: Locale) -> Date.FormatStyle { Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone) }
    /// 小时不补零，12 或 24 小时制跟用户。
    private static func clock(_ date: Date, _ calendar: Calendar, _ locale: Locale) -> String {
        style(calendar, locale).hour(.defaultDigits(amPM: .abbreviated)).minute(.twoDigits).format(date)
    }
    private static func day(_ date: Date, _ now: Date, _ calendar: Calendar, _ locale: Locale, isNumeric: Bool = false) -> String {
        let style = style(calendar, locale)
        if (2...6).contains(days(date, now, calendar)) { return style.weekday(.abbreviated).format(date) }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) { return style.month().day().format(date) }
        return (isNumeric ? style.year(.twoDigits).month(.defaultDigits).day() : style.year().month().day()).format(date)
    }

    /// 1 MB = 1024 × 1024 字节，1 GB = 1024 MB，与容量上限同一种算法。
    static func size(_ bytes: Int) -> String {
        guard bytes >= 1 << 20 else { return "\(max(bytes > 0 ? 1 : 0, Int((Double(bytes) / 1024).rounded()))) KB" }
        let (value, unit) = bytes < 1 << 30 ? (Double(bytes) / Double(1 << 20), "MB") : (Double(bytes) / Double(1 << 30), "GB")
        return (value < 9.95 && (value * 10).rounded().truncatingRemainder(dividingBy: 10) != 0 ? String(format: "%.1f ", value) : "\(Int(value.rounded())) ") + unit
    }
    /// 满千加千分位。
    static func grouped(_ number: Int) -> String { number.formatted(.number.locale(Words.locale)) }
    static func count(_ count: Int) -> String { tr("\(count) 条") }
    /// 「12,480 条，8.6 GB」，大小是磁盘上实际占的。
    static func amount(_ usage: Usage) -> String { tr("\(count(usage.count))，\(size(usage.bytes))") }

    // MARK: 保存策略的档位。「不限」由用的地方写：开启前确认里是「不限时间」

    static func days(_ days: Int) -> String { days == 365 ? tr("1 年") : tr("\(days) 天") }
    /// 只有档位菜单里写「1 万条」，别处都用 `count(_:)`。
    static func countStep(_ count: Int) -> String { count == 10_000 ? tr("1 万条") : Self.count(count) }
    static func capacity(_ megabytes: Int) -> String { size(megabytes << 20) }

    /// 所在文件夹的末两级：「二期 / 验收」。
    static func place(of file: URL) -> String { file.deletingLastPathComponent().pathComponents.filter { $0 != "/" }.suffix(2).joined(separator: " / ") }

    /// 搜索词拆成一个个词，折叠方式与库里存的相同。
    static func words(_ query: String) -> [String] { Snapshot.fold(query).split(whereSeparator: \.isWhitespace).map(String.init) }
    /// 命中的几段，按出现的先后。
    static func matches(_ words: [String], in text: String) -> [Range<String.Index>] {
        words.flatMap { word -> [Range<String.Index>] in
            var found: [Range<String.Index>] = [], start = text.startIndex
            while let range = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], range: start..<text.endIndex), !range.isEmpty {
                found.append(range); start = range.upperBound
            }
            return found
        }.sorted { $0.lowerBound < $1.lowerBound }
    }
}
extension HistoryKind {
    var title: String { switch self { case .text: tr("文本"); case .url: tr("网址"); case .image: tr("图片"); case .files: tr("文件") } }
}
