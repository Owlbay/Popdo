import Foundation
import TranslateCommon

/// 语言代码。官方表里有近两百种，这里取常用的，菜单才翻得动；没列的源语言仍可以交给它自己认。
enum GoogleLanguages {
    static let all: [LanguageID] = ["ar", "bg", "bn", "ca", "cs", "da", "de", "el", "en", "es", "et", "fa", "fi", "fil", "fr", "he", "hi", "hr", "hu", "id", "it", "ja", "ko", "lt", "lv", "ms", "nb", "nl",
                                    "pl", "pt", "ro", "ru", "sk", "sl", "sr", "sv", "ta", "th", "tr", "uk", "ur", "vi", "zh-Hans", "zh-Hant"]

    /// 与它写法不同的几种。挪威语它只列了 `no`。
    private static let codes: [LanguageID: String] = ["zh-Hans": "zh-CN", "zh-Hant": "zh-TW", "nb": "no", "he": "iw"]
    static func code(_ id: LanguageID) -> String { codes[id] ?? id }
    /// `zh` 是它给简体的另一种写法；`und` 是没认出来。
    static func detected(_ code: String) -> LanguageID? {
        switch code {
        case "und", "": nil
        case "zh": "zh-Hans"
        case "tl": "fil"
        default: codes.first { $0.value == code }?.key ?? Languages.normalized(code)
        }
    }
}
