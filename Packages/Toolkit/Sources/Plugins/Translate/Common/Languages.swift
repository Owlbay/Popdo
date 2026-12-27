import Foundation
import NaturalLanguage
import Words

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
    /// 系统首选语言，与界面选了哪种无关。
    public static func system(_ preferred: [String] = Words.systemLanguages) -> LanguageID { normalized(preferred.first ?? "zh-Hans") }

    /// 显示用的语言名，跟界面语言。
    public static func name(_ id: LanguageID) -> String { name(id, in: Words.locale) }
    static func name(_ id: LanguageID, in locale: Locale) -> String { locale.localizedString(forIdentifier: id) ?? id }
    /// 写进模型指令的语言名，固定中文：换界面语言不该改变译文。
    public static func promptName(_ id: LanguageID) -> String { name(id, in: Locale(identifier: "zh-Hans")) }   // 不译：发给模型
    /// 菜单里的次序：系统首选语言最前，其余按名称。
    public static func sorted(_ ids: some Sequence<LanguageID>, system: LanguageID = Languages.system(), locale: Locale = Words.locale) -> [LanguageID] {
        ids.sorted { a, b in
            if (a == system) != (b == system) { return a == system }
            return Words.compare(name(a, in: locale), name(b, in: locale), locale: locale) == .orderedAscending
        }
    }
}

/// 发给外接服务之前，在本机认原文是什么语言。认出来的只用来显示和判断要不要发，不发出去。
extension Languages {
    /// 原文整段是什么语言，以及是不是每一段都已经是目标语言。
    public static func recognize(_ segments: [String], to target: LanguageID) -> (detected: LanguageID?, isSame: Bool) {
        let detected = detect(segments.joined(separator: "\n"), to: target)
        guard detected == target else { return (detected, false) }
        // 混排时整段认出的只是占多数的那种。还有别的语言就得照发，这时说原文是目标语言反而误导，当不知道。
        return segments.allSatisfy { isWritten($0, in: target) } ? (target, true) : (nil, false)
    }
    /// 拿不准就不算，多弹一次确认框好过不让发。一行里夹着的中文、俄文会被拉丁字母盖过去，所以去掉拉丁字母再认一次。
    private static func isWritten(_ segment: String, in language: LanguageID) -> Bool {
        [segment, segment.replacing(#/\p{Latin}+/#, with: " ")].allSatisfy { !$0.contains(where: \.isLetter) || detect($0, to: language) == language }
    }
    /// 没把握就当不知道。
    private static func detect(_ text: String, to target: LanguageID) -> LanguageID? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let found = recognizer.languageHypotheses(withMaximum: 3).map { (id: normalized($0.rawValue), share: $1) }
        if isChinese(target), found.reduce(0, { $0 + (isChinese($1.id) ? $1.share : 0) }) >= 0.9, reads(text, as: target) { return target }
        return found.first { $0.share >= 0.9 }?.id
    }

    public static func isChinese(_ id: LanguageID) -> Bool { id.hasPrefix("zh") }
    /// 这段中文换成那种写法也还是原样。「你好」「完成」简繁同形，识别器只能两边各猜一半。
    public static func reads(_ text: String, as script: LanguageID) -> Bool {
        text.applyingTransform(StringTransform(script == "zh-Hant" ? "Hans-Hant" : "Hant-Hans"), reverse: false) == text
    }
}
