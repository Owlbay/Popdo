import Contracts
import Foundation
import Words

/// 读进内存的短语，备好了拿来比。纯数据，任何线程都能用。备它要转写全部名称，放在后台做。
struct PhraseSearch: Sendable {
    struct Hit: Sendable, Equatable {
        var id: UUID
        var name: String
        /// 第二行。没起标题、又是名称命中的没有。
        var detail: String?
        var level: Int
    }
    /// 至多列几条。
    static let limit = 5
    /// 只有内容命中时，从命中处往前带几个字。
    static let lead = 10
    /// 第二行至多几个字。面板从开头省略，太长就只看得见末尾，所以在这里截到放得下（规格决策 16，P05 去掉）。
    static let detailLimit = 40

    /// 按名称排好。`CommandSearch.ranked` 同级保持传入的次序，比完就不用再排。
    private let phrases: [(phrase: Phrase, name: String, folded: [UInt8])]
    /// 转写好的名称，次序同上。跟着这一份一起丢掉。
    private let names: CommandSearch.Prepared

    init(_ phrases: [Phrase]) async {
        let sorted = phrases.map { (phrase: $0, name: $0.name) }.sorted { Words.compare($0.name, $1.name) == .orderedAscending }
        // 转写最慢，写满时要近 0.2 秒；折内容同时做，不接在它后面。
        async let folded = sorted.map { Self.fold($0.phrase.text) }
        names = CommandSearch.Prepared(sorted.map { [$0.name] })
        self.phrases = zip(sorted, await folded).map { ($0.phrase, $0.name, $1) }
    }

    /// 名称命中的全部，好的在前。
    func named(_ query: String) -> [Hit] {
        CommandSearch.ranked(names, query: query).map { index, level in
            let (phrase, name, _) = phrases[index]
            return Hit(id: phrase.id, name: name, detail: phrase.title == nil ? nil : Self.line(phrase.text[...]), level: level)
        }
    }
    /// 接上只有内容命中的。够列、也知道还有没列的就停；Task 取消也停，抛 `CancellationError`。
    func adding(contentOf query: String, to named: [Hit]) throws -> [Hit] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { return named }
        var hits = named
        let known = Set(named.map(\.id)), folded = Self.fold(query)
        for (phrase, name, text) in phrases where !known.contains(phrase.id) {
            if hits.count > Self.limit { break }
            try Task.checkCancellation()
            // 先按字节筛：`range(of:)` 要慢几十倍，只用来在筛中的里面找位置。
            guard Self.contains(text, folded), let found = phrase.text.range(of: query, options: Self.loose) else { continue }
            hits.append(Hit(id: phrase.id, name: name, detail: Self.excerpt(phrase.text, at: found.lowerBound), level: 4))
        }
        return hits
    }

    /// 不分大小写与全半角，不比拼音。
    private static let loose: String.CompareOptions = [.caseInsensitive, .widthInsensitive]
    /// 同一个字的几种写法也归成一种，与 `range(of:)` 认的一样。
    private static func fold(_ text: String) -> [UInt8] { Array(text.folding(options: loose, locale: nil).precomposedStringWithCanonicalMapping.utf8) }
    private static func contains(_ text: [UInt8], _ query: [UInt8]) -> Bool {
        text.withUnsafeBytes { text in query.withUnsafeBytes { memmem(text.baseAddress, text.count, $0.baseAddress, $0.count) != nil } }
    }

    static func excerpt(_ text: String, at place: String.Index) -> String {
        let start = text.index(place, offsetBy: -lead, limitedBy: text.startIndex) ?? text.startIndex
        return (start == text.startIndex ? "" : "…") + line(text[start...])
    }
    /// 换行写成空格，放不下的截掉。
    private static func line(_ text: Substring) -> String {
        let shown = text.prefix(detailLimit)
        return String(shown.map { $0.isNewline ? " " : $0 }) + (shown.endIndex < text.endIndex ? "…" : "")
    }
}
