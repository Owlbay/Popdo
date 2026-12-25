import Foundation
import Testing

/// 界面改版换掉的旧词不再写回来（界面规格第 2 节）。只看字符串字面量，注释和标识符不算。
/// 放在包测试里：放在应用测试里时，宿主会停在打开源码目录上。
@Suite struct 界面用词 {
    static let root = (0..<5).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
    static let banned = ["MacToolkit", "「一下」", "插件中心", "图钉", "实色遮挡", "拷贝", "停用", "启用"]
    /// 按旧名搜索的入口要留着：动作别名里可以带这两个旧叫法，别的旧词照样不行。
    static let oldNames: Set<String> = ["图钉", "插件中心"]

    struct Literal: Equatable {
        var line: Int
        /// 去掉插值与转义的字。
        var text: String
        var isAlias: Bool
        // 以下给「界面多语言」用。
        /// 编译器看到的原文，每处插值换成一个 `slot`，与翻译表的键对得上。
        var value = ""
        /// 收尾的引号在第几行。
        var end = 0
        /// 直接当参数用（三元的两支也算），不是拿来比较或接在后面的。
        var isWhole = false
        /// 在哪几层调用里，从里到外；到插值、中括号、花括号为止。
        var calls: [Call] = []
    }
    /// 一次调用和其中的参数名。用点调用的名字带着点：`.help`、`.init`。
    struct Call: Equatable { var name: String, label: String? }
    static let slot: Unicode.Scalar = "\u{FFFC}"

    static func literals(in source: String) -> [Literal] { scan(source).literals }

    /// 插值里的代码照常扫，里面的字符串另算一条。
    /// - Returns: `notes` 是各行 `//` 后面的话。
    static func scan(_ source: String) -> (literals: [Literal], notes: [Int: String]) {
        /// 一层括号。`name` 为空的是中括号、花括号、插值。
        struct Frame { var name: String?, start: Int, isAliases = false }
        let s = Array(source.unicodeScalars), escape: Unicode.Scalar = "\u{E000}"
        var i = 0, line = 1, code: [Unicode.Scalar] = [], frames: [Frame] = [], found: [Literal] = [], notes: [Int: String] = [:]
        func starts(_ token: String) -> Bool {
            var k = i
            for c in token.unicodeScalars {
                guard k < s.count, s[k] == c else { return false }
                k += 1
            }
            return true
        }
        func advance(_ n: Int = 1) {
            for _ in 0..<n where i < s.count {
                if s[i] == "\n" { line += 1 }
                i += 1
            }
        }
        func isWord(_ c: Unicode.Scalar) -> Bool { c == "_" || c.properties.isAlphabetic || c.properties.numericType != nil }
        func last() -> Unicode.Scalar? { code.last { !$0.properties.isWhitespace } }
        func label(of frame: Frame) -> String? {
            let argument = code[frame.start...].drop { $0.properties.isWhitespace }, word = argument.prefix(while: isWord)
            guard !word.isEmpty, argument.dropFirst(word.count).first(where: { !$0.properties.isWhitespace }) == ":" else { return nil }
            return String(String.UnicodeScalarView(word))
        }
        func open(_ bracket: Unicode.Scalar) {
            var frame = Frame(name: nil, start: code.count + 1)
            if bracket == "(" {
                let word = code.reversed().prefix(while: isWord)
                // 只为分组的括号：`tr(a ? "甲" : (b ? "乙" : "丙"))`，看外面那层。
                if word.isEmpty { frame.name = last().map { ")]}>\"".unicodeScalars.contains($0) } == true ? nil : "" }
                else { frame.name = (code.dropLast(word.count).last == "." ? "." : "") + String(String.UnicodeScalarView(word.reversed())) }
            }
            if bracket == "[", last() == ":", let outer = frames.last { frame.isAliases = label(of: outer) == "aliases" }
            frames.append(frame)
        }
        func calls() -> [Call] {
            var all: [Call] = [], argument: String?
            for frame in frames.reversed() {
                guard let name = frame.name else { break }
                argument = argument ?? label(of: frame)
                if name.isEmpty { continue }
                all.append(Call(name: name, label: argument)); argument = nil
            }
            return all
        }
        /// 不是字符串（一行里没有配对的引号，如正则里的），退回原处当代码读。
        func string() -> Bool {
            let back = (i: i, line: line, code: code.count, found: found.count, frames: frames, notes: notes)
            var hashes = 0
            while starts("#") { hashes += 1; advance() }
            let quote = starts("\"\"\"") ? "\"\"\"" : "\"", pounds = String(repeating: "#", count: hashes)
            var text = String.UnicodeScalarView(), value = String.UnicodeScalarView()
            let isWhole = last().map { "(,?:".unicodeScalars.contains($0) } == true, calls = calls()
            let isAlias = frames.last?.isAliases == true || calls.first?.name == "synonyms"
            if starts(quote) {
                advance(quote.count)
                while i < s.count, quote.count == 3 || s[i] != "\n" {
                    if starts(quote + pounds) {
                        advance(quote.count + hashes)
                        found.append(Literal(line: back.line, text: String(text), isAlias: isAlias, value: resolved(value, isBlock: quote.count == 3, escape: escape), end: line, isWhole: isWhole, calls: calls))
                        code += "\"\"".unicodeScalars
                        return true
                    }
                    if starts("\\" + pounds) {
                        advance(1 + hashes)
                        if starts("(") {
                            advance(); value.append(slot)
                            frames.append(Frame(name: nil, start: code.count))
                            scan(untilClosing: true)
                        } else if i < s.count { value += [escape, s[i]]; advance() }
                    } else {
                        text.append(s[i]); value.append(s[i])
                        advance()
                    }
                }
            }
            (i, line, frames, notes) = (back.i, back.line, back.frames, back.notes)
            code.removeSubrange(back.code...); found.removeSubrange(back.found...)
            return false
        }
        func scan(untilClosing: Bool) {
            let base = frames.count
            while i < s.count {
                if starts("//") {
                    advance(2)
                    var note = String.UnicodeScalarView()
                    while i < s.count, s[i] != "\n" { note.append(s[i]); advance() }
                    notes[line] = String(note).trimmingCharacters(in: .whitespaces)
                } else if starts("/*") {
                    var nested = 0
                    repeat {
                        if starts("/*") { nested += 1; advance(2) } else if starts("*/") { nested -= 1; advance(2) } else { advance() }
                    } while nested > 0 && i < s.count
                } else if s[i] == "\"" || starts("#\"") || starts("##"), string() {
                    continue
                } else {
                    switch s[i] {
                    case "(", "[", "{": open(s[i])
                    case ")" where untilClosing && frames.count == base: advance(); frames.removeLast(); return
                    case ")", "]", "}": if frames.count > (untilClosing ? base : 0) { frames.removeLast() }
                    case ",": if !frames.isEmpty { frames[frames.count - 1].start = code.count + 1 }
                    default: break
                    }
                    code.append(s[i])
                    advance()
                }
            }
        }
        scan(untilClosing: false)
        return (found, notes)
    }
    /// 去掉多行写法的缩进，再还原转义。
    private static func resolved(_ raw: String.UnicodeScalarView, isBlock: Bool, escape: Unicode.Scalar) -> String {
        var raw = raw
        if isBlock {
            var lines = raw.split(separator: "\n", omittingEmptySubsequences: false).dropFirst()
            let indent = lines.popLast()?.count ?? 0
            raw = String.UnicodeScalarView(lines.map { $0.dropFirst(indent) }.joined(separator: ["\n"]))
        }
        var result = String.UnicodeScalarView(), rest = raw[...]
        while let c = rest.popFirst() {
            guard c == escape, let kind = rest.popFirst() else { result.append(c); continue }
            switch kind {
            case "n": result.append("\n")
            case "t": result.append("\t")
            case "r": result.append("\r")
            case "0": result.append("\0")
            case "\n": break   // 行尾的反斜杠：接着写下一行
            case "u":
                let hex = rest.dropFirst().prefix { $0 != "}" }
                rest = rest.dropFirst(hex.count + 2)
                if let scalar = UInt32(String(String.UnicodeScalarView(hex)), radix: 16).flatMap(Unicode.Scalar.init) { result.append(scalar) }
            default: result.append(kind)
            }
        }
        return String(result)
    }

    static func offences(in literal: Literal) -> [String] {
        // 保存用的临时文件名不给人看。环境变量 MACTOOLKIT_ 全大写，本来就匹配不上。
        let text = literal.text.replacingOccurrences(of: ".MacToolkit-", with: "")
        return banned.filter { text.contains($0) && !(literal.isAlias && oldNames.contains($0)) }
    }

    @Test func 扫描认得注释插值与别名() {
        let source = #"""
        // "注释里的图钉"
        /* "块注释" /* 嵌套 */ "还在注释里" */
        let a = "甲\"乙\(name("丙"))丁"
        f(aliases: ["隐藏图钉", /* 旧名 */ "停用"], title: "图钉")
        """#
        let found = Self.literals(in: source)
        #expect(found.map(\.text) == ["丙", "甲乙丁", "隐藏图钉", "停用", "图钉"])
        #expect(found.map(\.line) == [3, 3, 4, 4, 4])
        #expect(found.map(\.isAlias) == [false, false, true, true, false])
        #expect(found.map { Self.offences(in: $0) } == [[], [], [], ["停用"], ["图钉"]])
        #expect(Self.offences(in: Literal(line: 1, text: ".MacToolkit-.partial", isAlias: false)).isEmpty)
        #expect(Self.literals(in: "#\"井号\"里的引号\"#\n\"\"\"\n多行\n\"\"\"").map(\.text) == ["井号\"里的引号", "\n多行\n"])
        #expect(Self.literals(in: #"f(aliases: synonyms("图钉、停用"), title: tr("图钉"))"#).map { Self.offences(in: $0) } == [["停用"], ["图钉"]])
    }

    @Test func 界面字符串里没有旧词() throws {
        var offences: [String] = []
        for directory in ["App", "Packages/Toolkit/Sources"] {
            let files = FileManager.default.enumerator(at: Self.root.appending(path: directory), includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
            let sources = files.filter { $0.pathExtension == "swift" }
            #expect(!sources.isEmpty, "\(directory) 里没找到源码")   // 目录写错时不至于空跑
            for file in sources {
                for literal in Self.literals(in: try String(contentsOf: file, encoding: .utf8)) where !Self.offences(in: literal).isEmpty {
                    offences.append("\(file.path().replacingOccurrences(of: Self.root.path(), with: "")):\(literal.line) \(literal.text)")
                }
            }
        }
        #expect(offences.isEmpty, "\(offences.sorted().joined(separator: "\n"))")
    }
}
