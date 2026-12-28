import Foundation

/// 把模型的写法收拾成人写的样子：`x ^ { 2 }` 写成 `x^{2}`，`\cfrac` 写成 `\frac`。只动写法，不动内容。
enum LatexTidy {
    private static let functions: Set<String> = ["sin", "cos", "tan", "cot", "sec", "csc", "sinh", "cosh", "tanh", "arcsin", "arccos", "arctan", "log", "ln", "lg", "exp", "lim", "max", "min",
                                                 "sup", "inf", "det", "arg", "gcd", "dim", "ker", "deg", "Pr"]
    /// 大括号里面最多再套两层。
    private static let group = #"\{((?:[^{}]|\{(?:[^{}]|\{[^{}]*\})*\})*)\}"#
    /// 按次序换。模型有时把印得略粗的字母写成 `\boldsymbol`，真的粗体它写 `\mathbf`。
    private static let swaps: [(NSRegularExpression, String)] = [
        (#"\\cfrac(?![a-zA-Z])"#, #"\\frac"#),
        (#"\\(?:boldsymbol|bm)\s*"# + group, "{$1}"),
        (#"\\root\s*([^\\{}]+?|"# + group + #")\s*\\of(?![a-zA-Z])"#, #"\\sqrt[$1]"#),
        (#"\\underset\s*"# + group + #"\s*\{\s*\\overset\s*"# + group + #"\s*\{\s*(\\sum|\\prod|\\int)\s*\}\s*\}"#, "$3_{$1}^{$2}"),
        (#"\\stackrel\s*\{\s*\\rightarrow\s*\}\s*"# + group, #"\\vec{$1}"#),
        // 字母之间模型自己加的细缝。
        (#"(?<!\\)\\!"#, " "),
        (#"\\\\\s*(\\end\s*\{)"#, "$1"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }
    private static let named = try! NSRegularExpression(pattern: #"\\(?:operatorname\s*\*?|mathrm)\s*\{\s*([a-zA-Z](?:\s*[a-zA-Z])*)\s*\}"#)
    private static let single = try! NSRegularExpression(pattern: #"^\s*\\begin\s*\{aligned\}(.*)\\end\s*\{aligned\}\s*$"#, options: .dotMatchesLineSeparators)

    static func tidy(_ raw: String) -> String {
        var text = raw
        for (pattern, new) in swaps { text = pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: new) }
        text = functionNames(text)
        // 只有一行的公式不用对齐环境。
        if let match = single.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let body = Range(match.range(at: 1), in: text), !text[body].contains(#"\\"#), !text[body].contains(#"\begin"#) {
            text = String(text[body]).replacing("&", with: " ").trimmingCharacters(in: .whitespaces)
            if let inner = unwrapped(text) { text = inner }
        }
        return compact(text)
    }
    /// `\operatorname { s i n }` 写成 `\sin`，不是函数名的只去掉字母间的空格。
    private static func functionNames(_ text: String) -> String {
        var out = "", end = text.startIndex
        for match in named.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let all = Range(match.range, in: text), let word = Range(match.range(at: 1), in: text) else { continue }
            let name = text[word].filter { !$0.isWhitespace }, command = text[all].hasPrefix(#"\mathrm"#) ? #"\mathrm"# : #"\operatorname"#
            out += text[end..<all.lowerBound] + (functions.contains(name) ? #"\"# + name + " " : command + "{" + name + "}")
            end = all.upperBound
        }
        return out + text[end...]
    }
    /// 整条包在一对大括号里时去掉它。
    private static func unwrapped(_ text: String) -> String? {
        guard text.first == "{", text.last == "}" else { return nil }
        var depth = 0
        for index in text.indices {
            if text[index] == "{" { depth += 1 } else if text[index] == "}" { depth -= 1 }
            if depth == 0, text.index(after: index) != text.endIndex { return nil }
        }
        return String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
    }
    /// 去掉空白，只在命令后面跟着字母的地方留一个：`\alpha x` 连起来就成了另一个命令。`\ ` 本身是一个空格命令。
    private static func compact(_ text: String) -> String {
        var out = "", isCommand = false, isEscaped = false, hasSpace = false
        for character in text {
            if isEscaped {
                isEscaped = false
                out.append(character.isWhitespace ? " " : character)
                isCommand = character.isASCII && character.isLetter
                continue
            }
            if character.isWhitespace { hasSpace = true; continue }
            if hasSpace, isCommand, character.isLetter { out.append(" ") }
            if character == "\\" { isEscaped = true; isCommand = false } else if !character.isLetter || hasSpace { isCommand = false }
            hasSpace = false
            out.append(character)
        }
        return out
    }
}
