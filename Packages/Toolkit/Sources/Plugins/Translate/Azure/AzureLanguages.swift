import Foundation
import TranslateCommon

/// 语言代码。官方表里有一百多种，这里取常用的，菜单才翻得动；没列的源语言仍可以交给它自己认。
enum AzureLanguages {
    static let all: [LanguageID] = ["ar", "bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "he", "hi", "hu", "id", "it", "ja", "ko", "lt", "lv", "nb", "nl",
                                    "pl", "pt", "ro", "ru", "sk", "sl", "sv", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant"]

    /// 写法与应用内一致，只有葡萄牙语分两种：`pt` 是巴西的，照系统地区选；说不准的用巴西的。
    static func target(_ id: LanguageID, region: String?) -> String {
        id == "pt" && (region == "PT" || region.flatMap { Locale.Language(identifier: "pt-\($0)").parent?.minimalIdentifier } == "pt-PT") ? "pt-pt" : id
    }
}
