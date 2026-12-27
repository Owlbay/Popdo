// 再导出：调用处没导入 Foundation 时，默认参数里的 #bundle 会报找不到这个宏。
@_exported import Foundation

/// 当前语言与按它取字。平时用 `tr` 这几个写法，这里是它们的底。
public enum Words {
    /// 这次运行的界面语言，第一次取字时定下，之后不变。
    public static var language: Language { launched.language }
    /// 拉长版：每条字写成 `［截图截图］`，用来找放不下的地方和漏掉的字。只有 Debug 构建会开。
    public static var isLong: Bool { launched.isLong }

    /// 界面语言加上用户的地区、历法、12 或 24 小时制。日期、大小、数量、排序都用它，不用 `Locale.current`：后者的语言由系统另算，可能与界面不同。
    public static var locale: Locale { locale(language, from: .current) }

    /// 系统真正的首选语言，不受应用内选择影响。`Locale.preferredLanguages` 在应用里选了语言后只剩那一种。
    public static let systemLanguages = systemLanguages(otherwise: Locale.preferredLanguages) { CFPreferencesCopyValue($0 as CFString, $1, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) }

    /// 直接指定语言取一句，查不到就是中文。界面里用 `tr`；这里供测试核对译文。
    public static func text(_ value: String.LocalizationValue, in bundle: Bundle, language: Language) -> String {
        guard let table = table(language, in: bundle) else { return chinese(value, in: bundle) }
        // 表和地区要一起给，只给表时英文的单复数会错。
        return String(localized: value, bundle: table, locale: locale(language, from: .current))
    }
    public static func text(key resource: LocalizedStringResource, in bundle: Bundle, language: Language) -> String {
        // 键名不是给人看的字，查不到时不能照系统的做法把它显示出来。
        let missing = "\u{0}", found = table(language, in: bundle)?.localizedString(forKey: resource.key, value: missing, table: nil) ?? missing
        return found == missing ? chinese(resource.defaultValue, in: bundle) : found
    }

    // MARK: 以下可以换掉输入来测

    static let launched: (language: Language, isLong: Bool) = {
        var forced: String?
        #if DEBUG
        forced = ProcessInfo.processInfo.environment["POPDO_LANGUAGE"]
        #endif
        return launch(forced: forced, declared: Bundle.main.localizations, chosen: Bundle.main.preferredLocalizations)
    }()
    /// - Parameters:
    ///   - declared: 主程序包声明的语言。没有中文就不是装好的应用（包测试），一律中文。
    ///   - chosen: 系统按用户的语言次序从中选出来的。
    static func launch(forced: String?, declared: [String], chosen: [String]) -> (language: Language, isLong: Bool) {
        if forced == "long" { return (.zhHans, true) }
        if let language = forced.flatMap(Language.init(rawValue:)) { return (language, false) }
        guard declared.contains(where: { Language(identifier: $0) == .zhHans }) else { return (.zhHans, false) }
        return (chosen.first.flatMap(Language.init(identifier:)) ?? .zhHans, false)
    }

    static func locale(_ language: Language, from base: Locale) -> Locale {
        guard Language(identifier: base.identifier) != language else { return base }
        // 只换语言，不从零造：小时制、历法这些用户自己的设置要留着。
        var parts = Locale.Components(locale: base)
        let own = Locale.Language(identifier: language.rawValue)
        parts.languageComponents.languageCode = own.languageCode
        parts.languageComponents.script = language == .zhHans ? own.script : nil
        return Locale(components: parts)
    }

    /// - Parameters:
    ///   - otherwise: 全局域里没写时用它：空着的话听写会说不支持、「译成」会变成中文。
    ///   - read: 按键名和域读偏好。
    static func systemLanguages(otherwise: [String], _ read: (_ key: String, _ domain: CFString) -> Any?) -> [String] {
        let languages = read("AppleLanguages", kCFPreferencesAnyApplication) as? [String] ?? []
        return languages.isEmpty ? otherwise : languages
    }
    /// 系统设置里的名字用哪种语言：系统是两种之一就用那种，否则用界面语言，因为没有对应的字。
    static func systemLanguage(_ languages: [String], interface: Language) -> Language {
        languages.first.flatMap(Language.init(identifier:)) ?? interface
    }
    static func systemText(_ value: String.LocalizationValue, in bundle: Bundle, system: [String], interface: Language) -> String {
        text(value, in: bundle, language: systemLanguage(system, interface: interface))
    }
    static func systemName(system: [String], interface: Language, _ text: @escaping @Sendable (Language) -> String) -> Name {
        let language = systemLanguage(system, interface: interface)
        return Name(text: shown(text(language))) { others(than: language, text) }
    }

    static func shown(_ text: String, long: Bool = isLong) -> String { long ? "［\(text)\(text)］" : text }
    static func split(_ text: String) -> [String] {
        text.split(whereSeparator: { "、,".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    /// 除 `language` 外各语言的字，与它相同的（多半是还没译）不算。
    static func others(than language: Language, _ text: (Language) -> String) -> [String] {
        let own = text(language)
        return Language.allCases.filter { $0 != language }.map(text).filter { $0 != own }
    }

    /// 中文就是代码里的字，不查表：表里缺了、错了都影响不到它。
    private static func table(_ language: Language, in bundle: Bundle) -> Bundle? {
        guard language != .zhHans else { return nil }
        return bundle.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init(path:))
    }
    private static func chinese(_ value: String.LocalizationValue, in bundle: Bundle) -> String {
        String(localized: value, table: "-", bundle: bundle, locale: locale(.zhHans, from: .current))   // 没有叫「-」的表，得到的就是原文加上插值
    }
}
