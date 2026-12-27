import AppWords
import Observation

/// 「语言」选项。应用里换不了正在用的语言，选了只记下来，重新打开才生效（specs/multilingual/spec.md 第 4 节）。
@MainActor @Observable final class LanguageCenter {
    /// 应用有的几种，按 `Language` 里的次序。
    let languages: [Language]
    /// 选着的那一种，空就是跟随系统。
    private(set) var selection: Language?
    /// 走「重新打开」。
    let reopen: () -> Void
    private let atLaunch: Language?
    private let load: () -> [String]?, save: ([String]?) -> Void

    /// - Parameters:
    ///   - declared: 主程序包声明的语言。
    ///   - load: 应用自己偏好域里的那一份，没有就是空。不能给合并后的值：没选过时会读到系统的语言。
    ///   - save: 空就是删掉。
    init(declared: [String], load: @escaping () -> [String]?, save: @escaping ([String]?) -> Void, reopen: @escaping () -> Void) {
        let found = declared.compactMap(Language.init(identifier:))
        languages = Language.allCases.filter(found.contains)
        self.load = load; self.save = save; self.reopen = reopen
        atLaunch = Self.option(load(), among: languages)
        selection = atLaunch
    }
    /// 系统设置写的值带地区，对不上的（繁体、日文等）当作没选。
    private static func option(_ stored: [String]?, among languages: [Language]) -> Language? {
        stored?.first.flatMap(Language.init(identifier:)).flatMap { languages.contains($0) ? $0 : nil }
    }

    var canChoose: Bool { languages.count > 1 }
    /// 比的是选项，不去算会变成哪种语言：系统给的预测与真正启动的结果可能相反（实测）。
    var needsReopen: Bool { selection != atLaunch }
    /// 系统设置里也能给这个应用单独选语言，回到页面时重读。
    func read() { selection = Self.option(load(), among: languages) }
    func choose(_ language: Language?) {
        save(language.map { [$0.rawValue] })
        selection = language
    }
}

extension Language {
    /// 用它自己的文字写，在哪种界面下都一样。
    var ownName: String {
        switch self {
        case .zhHans: "简体中文"   // 不译：语言自己的名字
        case .en: "English"   // 不译：语言自己的名字
        }
    }
}
