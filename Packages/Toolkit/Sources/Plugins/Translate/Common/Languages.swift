import Foundation

/// BCP-47：`en`、`ja`、`zh-Hans`、`zh-Hant`。各引擎自己换成厂商代码。
public typealias LanguageID = String

public enum Languages {
    /// 「译成」里列出的语言，与系统翻译支持的一致（macOS 27.3 查得，地区变体已合并）。写成固定的表：设置页不创建引擎。
    public static let all: [LanguageID] = ["ar", "de", "en", "es", "fr", "hi", "id", "it", "ja", "ko", "nl", "pl", "pt", "ru", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant"]

    /// 只留语言与文字：`zh-Hans-CN`、`zh-CN` → `zh-Hans`，`en-GB` → `en`。文字是这门语言惯用的就省掉，只有中文总是写明简繁。
    public static func normalized(_ id: String) -> LanguageID {
        let language = Locale.Language(identifier: id)
        guard let code = language.languageCode?.identifier else { return id }
        guard let script = language.script?.identifier, code == "zh" || script != Locale.Language(identifier: code).script?.identifier else { return code }
        return "\(code)-\(script)"
    }
    /// 系统首选语言。
    public static func system(_ preferred: [String] = Locale.preferredLanguages) -> LanguageID { normalized(preferred.first ?? "zh-Hans") }

    /// 界面只有中文，语言名不跟随系统地区。
    private static let chinese = Locale(identifier: "zh-Hans")
    public static func name(_ id: LanguageID) -> String { chinese.localizedString(forIdentifier: id) ?? id }
    /// 菜单里的次序：系统首选语言最前，其余按名称。
    public static func sorted(_ ids: some Sequence<LanguageID>, system: LanguageID = Languages.system()) -> [LanguageID] {
        ids.sorted { a, b in
            if (a == system) != (b == system) { return a == system }
            return name(a).compare(name(b), locale: chinese) == .orderedAscending
        }
    }
}
