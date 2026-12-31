import Darwin

/// 一次查询只准备一份。独立索引、系统候选和最后合并时都在取前几项之前判词界。
package struct FileWord: Sendable {
    private let word: String
    private let length: Int
    package let short: Bool

    package init?(_ query: FileQuery) {
        guard query.place == nil, query.words.count == 1 else { return nil }
        word = query.needle(query.words[0])
        // 只对英文单词判界，中文、拼音与复合条件仍走已有的匹配规则。
        guard !word.isEmpty, word.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        length = word.utf8.count
        short = query.isPlain && query.phrases.isEmpty && (2...3).contains(length)
    }

    package enum Match: Int, Sendable {
        case whole, ordinary, fragment

        /// 同一批交给面板后还会按级别排序，整词与首字母同级，整词在前。
        package func level(_ base: Int) -> Int { self == .whole && base == 3 ? 2 : base }
    }

    /// 分隔符、驼峰与中英文交界都算词界。前面没对上时继续找，如「cart-art」里的第二个 art。
    package func match(_ name: String, level: Int) -> Match {
        guard level == 1 || level == 3 else { return .ordinary }
        return name.withCString { base in
            word.withCString { needle in
                var start = base, startsWord = false
                while let at = strcasestr(start, needle) {
                    if at == base || Self.boundary(at) {
                        if Self.boundary(at + length) { return .whole }
                        startsWord = true
                    }
                    start = UnsafePointer(at + length)
                }
                return short && !startsWord && start != base ? .fragment : .ordinary
            }
        }
    }

    /// 只在匹配的两端调用。首字节在外层处理，末尾的零也算分隔符。
    private static func boundary(_ p: UnsafePointer<CChar>) -> Bool {
        let a = Int32(p[-1]), b = Int32(p[0])
        if a <= 0 || b <= 0 || isalpha(a) == 0 || isalpha(b) == 0 { return true }
        return isupper(b) != 0 && (islower(a) != 0 || (p[1] > 0 && islower(Int32(p[1])) != 0))
    }
}
