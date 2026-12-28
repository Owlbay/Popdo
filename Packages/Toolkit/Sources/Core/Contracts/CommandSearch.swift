import Foundation
import Synchronization
import Words

/// 名称与别名在其他界面语言里的字，只供搜索：不显示，也不念。用到才读表，读过就记住。
/// 相等是指同一份，不为比较去读表。
public struct SearchNames: Sendable, Equatable {
    private final class Page: Sendable, Equatable {
        static func == (a: Page, b: Page) -> Bool { a === b }
        private let read: @Sendable () -> [String], kept = Mutex<[String]?>(nil)
        init(_ read: @escaping @Sendable () -> [String]) { self.read = read }
        var words: [String] {
            kept.withLock { kept in
                if let kept { return kept }
                let words = read()
                kept = words
                return words
            }
        }
    }
    private var titlePages: [Page] = [], aliasPages: [Page] = []

    public init(title: [String] = [], aliases: [String] = []) {
        if !title.isEmpty { titlePages = [Page { title }] }
        if !aliases.isEmpty { aliasPages = [Page { aliases }] }
    }
    public init(_ title: Name, _ aliases: Synonyms? = nil) {
        titlePages = [Page { title.others }]
        if let aliases { aliasPages = [Page { aliases.others }] }
    }
    /// 再加上另几份的别名，不加它们的名称。这时还不读表。
    public func adding(aliasesOf others: [SearchNames]) -> SearchNames {
        var all = self
        all.aliasPages += others.flatMap(\.aliasPages)
        return all
    }

    public var title: [String] { titlePages.flatMap(\.words) }
    public var aliases: [String] { aliasPages.flatMap(\.words) }
    /// 没有带着其他语言的字。问它不会去读表。
    var isEmpty: Bool { titlePages.isEmpty && aliasPages.isEmpty }
}

/// 命令搜索的排序（HST-02、APP-03、QCK-04）。纯函数，只看描述，不碰业务实例。
/// 顺序：别名或全名完全相同 → 前缀 → 拼音首字母 → 包含（含插件名、全拼）。同级时当前语言命中的在前，再保持传入顺序。
/// 整句没有命中任何一条时按空格分词，每个词都要命中。
/// 其他语言的名称也认，但收紧，不然误中太多（多语言规格第 7 节）。
public enum CommandSearch {
    public static func rank(_ actions: [ActionDescriptor], query: String,
                            pluginTitle: (ActionID) -> String? = { _ in nil }) -> [ActionDescriptor] {
        ranked(actions, query: query, pluginTitle: pluginTitle).map(\.action)
    }
    /// 同上，另给出匹配级别 0 至 3，与 `SearchResult.level` 同一把尺。空输入全部算 0。
    public static func ranked(_ actions: [ActionDescriptor], query: String,
                              pluginTitle: (ActionID) -> String? = { _ in nil }) -> [(action: ActionDescriptor, level: Int)] {
        order(actions.count, query) { index, needles in
            let action = actions[index]
            // 只记清单里的名称：别处临时拼来比的字（别的应用的菜单）不能一直留着。
            let keeps = !action.searchNames.isEmpty
            let names = ([action.title] + action.aliases).map { spelling(of: $0, keeps: keeps) }
            let plugin = pluginTitle(action.id).map { spelling(of: $0, keeps: keeps) }
            // 每个词都要命中名称、叫法、功能名或其他语言的名称之一，整条取最差的那一级。
            var level = 0, isForeign = 0
            for needle in needles {
                var own = names.compactMap { score($0, needle) }.min()
                if own == nil, let plugin, score(plugin, needle) != nil { own = 3 }
                let other = own == 0 ? nil : (action.searchNames.title + action.searchNames.aliases).compactMap { strictScore(spelling(of: $0, keeps: true), needle) }.min()
                guard let best = [own, other].compactMap(\.self).min() else { return nil }
                level = max(level, best); isForeign = max(isForeign, own == best ? 0 : 1)
            }
            return (level, isForeign)
        }.map { (actions[$0.index], $0.level) }
    }

    /// 转写好的一批名称，由调用的一方拿着，放手就没了。名称多、又不能一直留着的来源用它，不必每按一键都重新转写。
    /// 造它要转写全部名称，放在后台做。
    public struct Prepared: Sendable {
        fileprivate let items: [[Spelling]]
        /// - Parameter items: 每条的名称与别名。
        public init(_ items: [[String]]) { self.items = items.map { $0.map { Spelling($0, keeps: false) } } }
    }
    /// 与上面同一把尺，结果也一样，只是不看功能名与其他语言的名称。`index` 是第几条。
    public static func ranked(_ names: Prepared, query: String) -> [(index: Int, level: Int)] {
        order(names.items.count, query) { index, needles in
            var level = 0
            for needle in needles {
                guard let best = names.items[index].compactMap({ score($0, needle) }).min() else { return nil }
                level = max(level, best)
            }
            return (level, 0)
        }
    }

    /// 先整句比；一条都没有才按空格分词，原来搜得到的输入因此一条不变。空输入全部算 0。
    /// - Parameter match: 第几条对这几个词是哪一级、是不是靠其他语言命中的；nil 是没命中。
    private static func order(_ count: Int, _ query: String, _ match: (Int, [Needle]) -> (level: Int, isForeign: Int)?) -> [(index: Int, level: Int)] {
        let whole = Needle(query)
        guard !whole.text.isEmpty else { return (0..<count).map { ($0, 0) } }
        func matches(_ needles: [Needle]) -> [(index: Int, level: Int)] {
            (0..<count).compactMap { index in match(index, needles).map { ($0.level, $0.isForeign, index) } }.sorted { $0 < $1 }.map { ($0.2, $0.0) }
        }
        let all = matches([whole])
        let words = whole.text.split(whereSeparator: \.isWhitespace).map { Needle(String($0)) }
        return all.isEmpty && words.count > 1 ? matches(words) : all
    }

    /// 一个名称查找时用的几种样子。转写慢，所以记住。
    fileprivate struct Spelling: Sendable {
        /// `words` 是每个单词前都有一个空格的写法，标点也换成空格。它和 `hasHan` 只有比其他语言的名称时用，那些都是记住的。
        let folded: String, initials: String, full: String, words: String, hasHan: Bool
        init(_ name: String, keeps: Bool) {
            folded = fold(name); words = keeps ? spaced(folded) : ""; hasHan = keeps && containsHan(name)
            let syllables = (name.applyingTransform(.toLatin, reverse: false) ?? name)
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).split(separator: " ")
            initials = String(syllables.compactMap(\.first)); full = syllables.joined()
        }
    }
    private static let kept = Mutex<[String: Spelling]>([:])
    private static func spelling(of name: String, keeps: Bool) -> Spelling {
        guard keeps else { return Spelling(name, keeps: false) }
        if let known = kept.withLock({ $0[name] }) { return known }
        let new = Spelling(name, keeps: true)
        kept.withLock { $0[name] = new }
        return new
    }
    private struct Needle {
        let text: String, words: String, hasHan: Bool, letters: Int
        init(_ query: String) { text = fold(query); words = spaced(text); hasHan = containsHan(text); letters = text.count(where: isWordLetter) }
    }

    private static func score(_ name: Spelling, _ needle: Needle) -> Int? {
        if name.folded == needle.text { return 0 }
        if name.folded.hasPrefix(needle.text) { return 1 }
        if name.initials.hasPrefix(needle.text) { return 2 }
        return name.folded.contains(needle.text) || name.full.contains(needle.text) ? 3 : nil
    }
    /// 其他语言的名称：打汉字照常比原文；打字母的，首字母与英文单词至少 2 个、全拼至少 3 个，都只从头算起。
    private static func strictScore(_ name: Spelling, _ needle: Needle) -> Int? {
        guard needle.hasHan || needle.letters >= 2 else { return nil }
        if name.folded == needle.text { return 0 }
        if name.folded.hasPrefix(needle.text) { return 1 }
        if needle.hasHan { return name.folded.contains(needle.text) ? 3 : nil }
        if name.hasHan, name.initials.hasPrefix(needle.text) { return 2 }
        if name.hasHan, needle.letters >= 3, name.full.hasPrefix(needle.text) { return 3 }
        return name.words.contains(needle.words) ? 3 : nil
    }

    private static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces)
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
    }
    private static func containsHan(_ text: String) -> Bool { text.unicodeScalars.contains(where: \.properties.isIdeographic) }
    private static func isWordLetter(_ character: Character) -> Bool { character.isASCII && (character.isLetter || character.isNumber) }
    private static func spaced(_ text: String) -> String { " " + String(text.map { isWordLetter($0) ? $0 : " " }) }
}
