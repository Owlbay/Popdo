import Foundation
import TranslateCommon

/// 语言代码。官方 SDK 的类型表里有一百多种，这里取常用的，菜单才翻得动；没列的源语言仍可以交给它自己认。
enum DeepLLanguages {
    static let all: [LanguageID] = ["ar", "bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "he", "hi", "hu", "id", "it", "ja", "ko", "lt", "lv", "nb", "nl",
                                    "pl", "pt", "ro", "ru", "sk", "sl", "sv", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant"]

    /// 源语言不分地区与简繁。
    static func source(_ id: LanguageID) -> String { (id.split(separator: "-").first.map(String.init) ?? id).uppercased() }
    /// 英语、葡萄牙语要写明变体，照系统地区选；说不准的用美国、巴西的。
    static func target(_ id: LanguageID, region: String?) -> String {
        switch id {
        // 跟着美国拼写的地区，系统直接归在 en 下；其余归在 en-001（国际英语）下。
        case "en": region.flatMap { Locale.Language(identifier: "en-\($0)").parent?.minimalIdentifier }.map { $0 == "en" } ?? true ? "EN-US" : "EN-GB"
        case "pt": region == "PT" || region.flatMap { Locale.Language(identifier: "pt-\($0)").parent?.minimalIdentifier } == "pt-PT" ? "PT-PT" : "PT-BR"
        default: id.uppercased()
        }
    }
    /// 它只说是中文，不分简繁，这时返回 nil。
    static func detected(_ code: String) -> LanguageID? {
        let id = code.lowercased()
        return id == "zh" ? nil : Languages.normalized(id)
    }
}
