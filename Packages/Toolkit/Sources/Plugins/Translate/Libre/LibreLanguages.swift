import Foundation
import TranslateCommon

/// 语言代码。它有五十多种，这里取常用的，菜单才翻得动；没列的源语言仍可以交给它自己认。
/// 每台服务器装了哪些模型不一样，没装的由它报错。
enum LibreLanguages {
    static let all: [LanguageID] = ["ar", "bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "he", "hi", "hu", "id", "it", "ja", "ko", "lt", "lv", "nb", "nl",
                                    "pl", "pt", "ro", "ru", "sk", "sl", "sv", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant"]
    /// 老版本只认这两个；新版本改叫 `zh-Hans`、`zh-Hant`，这两个照样收。
    private static let own = ["zh-Hans": "zh", "zh-Hant": "zt"]

    static func code(_ id: LanguageID) -> String { own[id] ?? id }
    /// 新旧两种写法都认。
    static func id(_ code: String) -> LanguageID {
        let code = code.lowercased()
        return own.first { $0.value == code }?.key ?? Languages.normalized(code)
    }
}
