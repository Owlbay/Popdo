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
        var text: String
        var isAlias: Bool
    }

    /// 插值里的代码照常扫，里面的字符串另算一条。
    static func literals(in source: String) -> [Literal] {
        let s = Array(source.unicodeScalars)
        var i = 0, line = 1, code = "", found: [Literal] = []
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
        func string() {
            var hashes = 0
            while starts("#") { hashes += 1; advance() }
            let quote = starts("\"\"\"") ? "\"\"\"" : "\""
            let pounds = String(repeating: "#", count: hashes)
            let isAlias = code.firstMatch(of: /aliases:\s*\[(\s*""\s*,)*\s*$/) != nil
            let start = line
            var text = String.UnicodeScalarView()
            advance(quote.count)
            while i < s.count, !starts(quote + pounds) {
                if starts("\\" + pounds) {
                    advance(1 + hashes)
                    if starts("(") { advance(); scan(untilClosing: true) } else { advance() }
                } else {
                    text.append(s[i])
                    advance()
                }
            }
            advance(quote.count + hashes)
            found.append(Literal(line: start, text: String(text), isAlias: isAlias))
            code += "\"\""
        }
        func scan(untilClosing: Bool) {
            var depth = 0
            while i < s.count {
                if starts("//") {
                    while i < s.count, s[i] != "\n" { advance() }
                } else if starts("/*") {
                    var nested = 0
                    repeat {
                        if starts("/*") { nested += 1; advance(2) } else if starts("*/") { nested -= 1; advance(2) } else { advance() }
                    } while nested > 0 && i < s.count
                } else if starts("\"") || starts("#\"") || starts("##") {
                    string()
                } else {
                    if s[i] == "(" { depth += 1 }
                    if s[i] == ")" {
                        if untilClosing && depth == 0 { advance(); return }
                        depth -= 1
                    }
                    code.unicodeScalars.append(s[i])
                    advance()
                }
            }
        }
        scan(untilClosing: false)
        return found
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
