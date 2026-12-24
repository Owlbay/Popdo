import Foundation
import TranslateCommon

/// 语言代码。官方表里有一百多种，这里取常用的，菜单才翻得动；没列的源语言仍可以交给它自己认。
enum YoudaoLanguages {
    static let all: [LanguageID] = ["ar", "bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "he", "hi", "hu", "id", "it", "ja", "ko", "lt", "lv", "nb", "nl",
                                    "pl", "pt", "ro", "ru", "sk", "sl", "sv", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant"]
    /// 写法与我们不同的几种。
    private static let own = ["zh-Hans": "zh-CHS", "zh-Hant": "zh-CHT", "nb": "no"]

    static func code(_ id: LanguageID) -> String { own[id] ?? id }
    /// 回复里的 `l`，如 `EN2zh-CHS`。大小写不固定。
    static func source(of pair: String) -> LanguageID? {
        guard let code = pair.split(separator: "2").first.map(String.init), code.lowercased() != "auto" else { return nil }
        return own.first { $0.value.lowercased() == code.lowercased() }?.key ?? Languages.normalized(code.lowercased())
    }
}
