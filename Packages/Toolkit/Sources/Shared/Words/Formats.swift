/// 大小、日期、列表、时长、排序，各一个写法。都按 `Words.locale`，别处不要直接 `.formatted()`，也不要手拼。
/// `locale` 只有测试才传。
extension Words {
    /// 文件大小：`18.4 MB`、`3 KB`。系统写成「kB」，画板与剪贴板、翻译里都是「KB」。
    public static func size(_ bytes: some BinaryInteger, locale: Locale = Words.locale) -> String {
        Int64(bytes).formatted(.byteCount(style: .file).locale(locale)).replacingOccurrences(of: "kB", with: "KB")
    }
    /// 日期与时间，写哪几样由 `style` 定。
    public static func date(_ date: Date, _ style: Date.FormatStyle = .init(date: .abbreviated, time: .shortened), locale: Locale = Words.locale) -> String {
        date.formatted(style.locale(locale))
    }
    /// 几样东西连成一句：`甲、乙、丙`，`A, B, and C`。中文不用系统的「甲、乙和丙」，现有的句子都是顿号到底。
    public static func list(_ items: [String], locale: Locale = Words.locale) -> String {
        Language(identifier: locale.identifier) == .zhHans ? items.joined(separator: "、") : items.formatted(.list(type: .and).locale(locale))
    }
    /// 几样里有一样就行：`翻译或 OCR`，`A, B, or C`。中文三个以上也都用「或」连，系统的写法会换成顿号。
    public static func either(_ items: [String]) -> String {
        guard language == .zhHans else { return items.formatted(.list(type: .or).locale(locale)) }
        return items.reduce("") { $0.isEmpty ? $1 : $0.spaced + "或" + $1.spacedBefore }   // 不译：只在中文里用
    }
    /// 走了多久：`02:14`，满一小时 `1:02:14`。不满一秒的不算。
    public static func clock(_ elapsed: Duration, locale: Locale = Words.locale) -> String {
        let pattern: Duration.TimeFormatStyle.Pattern = elapsed < .seconds(3600)
            ? .minuteSecond(padMinuteToLength: 2, fractionalSecondsLength: 0, roundFractionalSeconds: .down)
            : .hourMinuteSecond(padHourToLength: 1, fractionalSecondsLength: 0, roundFractionalSeconds: .down)
        return elapsed.formatted(.time(pattern: pattern).locale(locale))
    }
    /// 给人看的先后：不分大小写与全半角，`文件2` 在 `文件10` 前，与访达的排法相近。只差大小写的也分得出先后，次序才固定。
    public static func compare(_ a: String, _ b: String, locale: Locale = Words.locale) -> ComparisonResult {
        a.compare(b, options: [.caseInsensitive, .widthInsensitive, .numeric, .forcedOrdering], locale: locale)
    }
}
/// 拼进句子的名字。中文与西文之间空一格：「DeepL 出错」「需要 OCR」「系统翻译出错」；别的语言由句子自己空。
extension String {
    /// 后面接中文。
    public var spaced: String { Words.language == .zhHans && last?.isASCII == true ? self + " " : self }
    /// 前面接中文。
    public var spacedBefore: String { Words.language == .zhHans && first?.isASCII == true ? " " + self : self }
    /// 两边都是中文。
    public var spacedInside: String { spacedBefore.spaced }
}
