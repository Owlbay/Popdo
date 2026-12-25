/// 整串当一件事看的输入，如算式：里面的斜杠不是路径，不从里面提标签。只看字，不看磁盘。
enum WholeInput {
    static func isWhole(_ text: String) -> Bool { isMath(text) }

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
