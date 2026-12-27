import Foundation
import TranslateCommon

/// 语言代码。官方表里有几百种，这里取常用的，菜单才翻得动；没列的源语言仍可以交给它自己认。
enum NiuLanguages {
    static let all: [LanguageID] = ["ar", "bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "he", "hi", "hu", "id", "it", "ja", "ko", "lt", "lv", "nb", "nl",
                                    "pl", "pt", "ro", "ru", "sk", "sl", "sv", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant"]
    /// 写法与我们不同的几种。
    private static let own = ["zh-Hans": "zh", "zh-Hant": "cht", "nb": "no"]

    static func code(_ id: LanguageID) -> String { own[id] ?? id }
    /// 回复里的 `from`。文档没说自动识别时会不会换成认出的那种，照样写着 `auto` 就当没说。
    static func source(_ code: String) -> LanguageID? {
        let code = code.lowercased()
        guard !code.isEmpty, code != "auto" else { return nil }
        return own.first { $0.value == code }?.key ?? Languages.normalized(code)
    }
}
