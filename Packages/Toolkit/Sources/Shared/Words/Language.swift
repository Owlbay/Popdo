/// 界面有哪几种语言。加一种就在这里加一行，再补各表的译文。
public enum Language: String, CaseIterable, Sendable {
    case zhHans = "zh-Hans", en

    /// 从系统给的语言值认：只看语言和文字，不看地区。`zh-CN`、`zh-Hans-JP` 是简体，`en-GB` 是英文；繁体、日文等都不是，得 nil。
    public init?(identifier: String) {
        let language = Locale.Language(identifier: identifier)
        switch (language.languageCode, language.script) {
        case (.chinese, .hanSimplified): self = .zhHans
        case (.english, _): self = .en
        default: return nil
        }
    }
}
