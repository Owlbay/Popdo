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

    /// 1 MB = 1024 × 1024 字节，1 GB = 1024 MB，与容量上限同一种算法。
    static func size(_ bytes: Int) -> String {
        guard bytes >= 1 << 20 else { return "\(max(bytes > 0 ? 1 : 0, Int((Double(bytes) / 1024).rounded()))) KB" }
        let (value, unit) = bytes < 1 << 30 ? (Double(bytes) / Double(1 << 20), "MB") : (Double(bytes) / Double(1 << 30), "GB")
        return (value < 9.95 && (value * 10).rounded().truncatingRemainder(dividingBy: 10) != 0 ? String(format: "%.1f ", value) : "\(Int(value.rounded())) ") + unit
    }
    /// 满千加千分位，不随系统的地区变。
    static func grouped(_ number: Int) -> String { number.formatted(.number.locale(Locale(identifier: "zh-Hans"))) }
    static func count(_ count: Int) -> String { "\(grouped(count)) 条" }
    /// 「12,480 条，8.6 GB」，大小是磁盘上实际占的。
    static func amount(_ usage: Usage) -> String { "\(count(usage.count))，\(size(usage.bytes))" }

    // MARK: 保存策略的档位。「不限」由用的地方写：开启前确认里是「不限时间」

    static func days(_ days: Int) -> String { days == 365 ? "1 年" : "\(days) 天" }
    /// 只有档位菜单里写「1 万条」，别处都用 `count(_:)`。
    static func countStep(_ count: Int) -> String { count == 10_000 ? "1 万条" : Self.count(count) }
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
    var title: String { switch self { case .text: "文本"; case .url: "网址"; case .image: "图片"; case .files: "文件" } }
}
