import Foundation

/// 整串当一件事看的输入，如算式、网址：里面的斜杠不是路径，不从里面提标签。只看字，不看磁盘。
enum WholeInput {
    static func isWhole(_ text: String) -> Bool { isMath(text) || isWeb(text) }

    /// 像网址，不管写没写完：写了协议的，打到第一个斜杠时就要认得出来。
    static func isWeb(_ text: String) -> Bool {
        let start = text.drop(while: \.isWhitespace).lowercased()
        return start.hasPrefix("http:/") || start.hasPrefix("https:/") || web(text) != nil
    }
    /// 没写协议的只认这些后缀。与文件后缀撞名的不收，如 `zip`、`mov`、`md`、`app`、`ai`、`au`、`sh`、`so`、`cc`。
    private static let domains: Set<Substring> = [
        "com", "cn", "net", "org", "io", "co", "dev", "edu", "gov", "info", "me", "tv", "xyz", "top", "biz", "site", "online", "tech", "shop", "wiki", "blog", "cloud", "gg", "to", "im", "fm",
        "hk", "tw", "jp", "kr", "uk", "de", "fr", "ru", "us", "ca", "nz", "sg", "my", "th", "vn", "nl", "se", "no", "fi", "dk", "ch", "at", "be", "es", "it", "ie",
    ]
    /// `.au` 也是音频文件的后缀（`bell.au`），前一段是这几个时才认，如 `example.com.au`。
    private static func isAustralian(_ labels: [Substring]) -> Bool {
        labels.count > 2 && labels.last == "au" && ["com", "net", "org", "edu", "gov"].contains(labels[labels.count - 2])
    }
    /// 要打开的网址；不是网址的为 nil。协议只认 `http`、`https`，没写的补 `https`。
    static func web(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: \.isWhitespace) else { return nil }
        if ["http://", "https://"].contains(where: text.lowercased().hasPrefix) { return URL(string: text).flatMap { $0.host()?.isEmpty == false ? $0 : nil } }
        // 冒号后面只能是端口：`file:`、`javascript:`、别的应用的协议都过不了这一关。
        let parts = text.prefix { !"/?#".contains($0) }.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 && parts[1].allSatisfy(\.isNumber) && UInt16(parts[1]) != nil else { return nil }
        let labels = parts[0].lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }),
              labels == ["localhost"] ? parts.count == 2 : labels.count > 1 && (domains.contains(labels[labels.count - 1]) || isAustralian(labels)) else { return nil }
        return URL(string: "https://" + text)
    }

    /// 像算式，不管写没写完：逐字打到斜杠时就要认得出来。`/` 开头的是路径。
    static func isMath(_ text: String) -> Bool {
        var rest = Substring(text).drop(while: \.isWhitespace)
        while rest.last?.isWhitespace == true { rest.removeLast() }
        guard let first = rest.first, "0123456789.(+-".contains(plain(first)) else { return false }
        if rest.last.map(plain) == "=" { rest.removeLast() }
        return rest.allSatisfy { "0123456789.,()+-*/^% ".contains(plain($0)) }
    }
    /// 全角的、排版用的写法换成键盘上的那个，空白都算空格。
    static func plain(_ character: Character) -> Character {
        if character.isWhitespace { return " " }
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return character }
        switch scalar.value {
        case 0xD7: return "*"        // ×
        case 0xF7: return "/"        // ÷
        case 0x2212: return "-"      // −，从计算器里复制出来的负号
        case 0xFF01...0xFF5E: return Character(Unicode.Scalar(scalar.value - 0xFEE0)!)
        default: return character
        }
    }
}
