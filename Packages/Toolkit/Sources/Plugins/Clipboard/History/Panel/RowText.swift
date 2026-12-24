import Foundation

/// 时间、大小与命中词的写法。纯函数。
enum RowText {
    /// 列表行尾：今天 9:32、昨天、七天内写周几、更早写日期，跨年带年份。
    static func time(_ date: Date, now: Date, _ calendar: Calendar = .current) -> String {
        switch days(date, now, calendar) {
        case 0: clock(date, calendar)
        case 1: "昨天"
        default: day(date, now, calendar)
        }
    }
    /// 预览栏：同一套日子的写法，都带上几点几分。
    static func moment(_ date: Date, now: Date, _ calendar: Calendar = .current) -> String {
        let day = switch days(date, now, calendar) {
        case 0: "今天"
        case 1: "昨天"
        default: day(date, now, calendar)
        }
        return "\(day) \(clock(date, calendar))"
    }
    private static func days(_ date: Date, _ now: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    }
    private static func clock(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
    private static func day(_ date: Date, _ now: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        if (2...6).contains(days(date, now, calendar)) { return "周" + ["日", "一", "二", "三", "四", "五", "六"][(parts.weekday ?? 1) - 1] }
        let text = "\(parts.month ?? 0)月\(parts.day ?? 0)日"
        return parts.year == calendar.component(.year, from: now) ? text : "\(parts.year ?? 0)年\(text)"
    }

    /// 1 MB = 1024 × 1024 字节，与容量上限同一种算法。
    static func size(_ bytes: Int) -> String {
        guard bytes >= 1 << 20 else { return "\(max(bytes > 0 ? 1 : 0, Int((Double(bytes) / 1024).rounded()))) KB" }
        let megabytes = Double(bytes) / Double(1 << 20)
        return megabytes < 9.95 && (megabytes * 10).rounded().truncatingRemainder(dividingBy: 10) != 0 ? String(format: "%.1f MB", megabytes) : "\(Int(megabytes.rounded())) MB"
    }
    static func amount(_ summary: HistorySummary) -> String { "\(summary.count) 条，\(size(summary.bytes))" }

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
