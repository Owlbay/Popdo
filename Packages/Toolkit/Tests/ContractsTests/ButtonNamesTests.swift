import Foundation
import Testing

/// 只有图标的按钮，悬停时要说得出名称（界面规格 B27）。扫描源码：没画出来的界面也查得到。
/// 按钮里没有写字的视图、整条写法里又没有 `.help(…)` 就算漏。AppKit 的图标按钮由 `FloatingBarButton` 自带提示；直接继承系统按钮的类自己要设 `toolTip`，写着字的列进 `written`。
@Suite struct 图标按钮的名称 {
    /// 直接继承系统按钮、但自己写着字的类，不必有提示。不再有这个类、或它设了提示，测试都失败。
    static let written: Set<String> = [
        "App/Onboarding/PurposeView.swift Button",   // 勾选框，标题就是选项
        界面颜色.sources + "Plugins/Record/GIF/GIFPanel.swift GIFControl", 界面颜色.sources + "Shared/Look/Forms.swift ChoiceButton",
    ]

    /// 一段代码：小括号、花括号成对地读。传进来的已经去掉注释与字符串，剩下的括号都配对。
    private struct Reader {
        let code: [Character]
        var at: Int
        mutating func space() { while at < code.count, code[at].isWhitespace { at += 1 } }
        /// 从一个左括号读到与它配对的右括号，给出里面的内容。
        mutating func group() -> String {
            var depth = 0
            let start = at + 1
            while at < code.count {
                if "({[".contains(code[at]) { depth += 1 } else if ")}]".contains(code[at]) { depth -= 1 }
                at += 1
                if depth == 0 { return String(code[start..<at - 1]) }
            }
            return String(code[min(start, code.count)...])
        }
        mutating func word() -> String {
            let start = at
            while at < code.count, code[at].isLetter || code[at].isNumber || code[at] == "_" { at += 1 }
            return String(code[start..<at])
        }
        /// 一次调用：参数与后面跟着的闭包，没写标签的闭包名字是空的。
        mutating func call() -> (arguments: String, closures: [(name: String, body: String)]) {
            var arguments = "", closures: [(String, String)] = []
            if at < code.count, code[at] == "(" { arguments = group() }
            while true {
                let back = at
                space()
                let name = word()
                if !name.isEmpty { guard !closures.isEmpty, at < code.count, code[at] == ":" else { at = back; break }; at += 1; space() }
                guard at < code.count, code[at] == "{" else { at = back; break }
                closures.append((name, group()))
            }
            return (arguments, closures)
        }
        /// 写在小括号里的闭包：`Button(action: a, label: { … })`。里层调用的同名参数不算。
        static func closure(_ label: String, in arguments: String) -> String? {
            var reader = Reader(code: Array(arguments), at: 0)
            while reader.at < reader.code.count {
                reader.space()
                let word = reader.word()
                reader.space()
                guard reader.at < reader.code.count else { break }
                if word == label, reader.code[reader.at] == ":" {
                    reader.at += 1; reader.space()
                    if reader.at < reader.code.count, reader.code[reader.at] == "{" { return reader.group() }
                } else if "({[".contains(reader.code[reader.at]) { _ = reader.group() } else if word.isEmpty { reader.at += 1 }
            }
            return nil
        }
    }

    /// 只显示图标的样式可以写在按钮上、样子里、外层容器上，也可以隔着属性；文件里出现了，其中的 `Label` 与带图标的标题就都不算写了字。容器在另一个文件里的查不到。
    private static func hidesTitles(_ code: String) -> Bool { code.contains(/[iI]conOnly/) }
    /// 自己会写字的视图与函数：里面有 `Text`、`Label` 的。
    static func wordy(in code: String, _ kinds: String) -> Set<String> {
        let hidden = hidesTitles(code)
        guard let pattern = try? Regex<(Substring, Substring)>("\\b(?:\(kinds))\\s+(\\w+)") else { return [] }
        return Set(code.matches(of: pattern.wordBoundaryKind(.simple)).compactMap { match in
            guard let open = code[match.range.upperBound...].firstIndex(of: "{") else { return nil }
            var reader = Reader(code: Array(code[open...]), at: 0)
            return hasWords(reader.group(), [], hidden) ? String(match.output.1) : nil
        })
    }
    private static func hasWords(_ code: String, _ wordy: Set<String>, _ hidden: Bool) -> Bool {
        code.matches(of: /\b(\w+)\s*\(/.wordBoundaryKind(.simple)).contains { $0.output.1 == "Text" || $0.output.1 == "Label" && !hidden || wordy.contains(String($0.output.1)) }
    }

    /// 漏了提示的按钮在第几行。
    /// - Parameters:
    ///   - code: 已去掉注释与字符串的源码。
    ///   - views: 别的文件里会写字的视图。
    static func offences(in code: String, views: Set<String> = []) -> [Int] {
        let wordy = views.union(wordy(in: code, "struct|func")), hidden = hidesTitles(code)
        return code.matches(of: /\b(?:Button|Menu)\s*[({]/.wordBoundaryKind(.simple)).compactMap { match -> Int? in
            if code[..<match.range.lowerBound].last == "." { return nil }   // `Question.Button` 这类自己的数据
            var reader = Reader(code: Array(code[match.range.lowerBound...]), at: 0)
            _ = reader.word(); reader.space()
            let (arguments, closures) = reader.call()
            while true {
                reader.space()
                guard reader.at < reader.code.count, reader.code[reader.at] == "." else { break }
                reader.at += 1
                if reader.word() == "help" { return nil }
                _ = reader.call()
            }
            // 只给动作的那种，跟着的闭包就是样子；第一个参数不带标签的是标题。
            let look = closures.first { $0.name == "label" }?.body ?? Reader.closure("label", in: arguments) ?? (arguments.contains(/\baction\s*:/) && arguments.contains(/^\s*\w+\s*:/) ? closures.first?.body : nil)
            guard look.map({ !hasWords($0, wordy, hidden) }) ?? (hidden && arguments.contains(/\b(?:systemImage|image)\s*:/)) else { return nil }
            return line(match.range.lowerBound, in: code)
        }
    }
    private static func line(_ place: String.Index, in code: String) -> Int { code[..<place].count { $0 == "\n" } + 1 }

    /// 直接继承系统按钮、又没设 `toolTip` 的类。画的是图标还是字，源码里看不出来，所以都要交代。
    static func silent(in code: String) -> [(name: String, line: Int)] {
        code.matches(of: /\bclass\s+(\w+)\s*:\s*NS(?:PopUp)?Button\b[^{]*/.wordBoundaryKind(.simple)).compactMap { match in
            var reader = Reader(code: Array(code[match.range.upperBound...]), at: 0)
            // 给别的视图设的（`mark.toolTip = …`）与比较（`==`）都不算。
            return reader.group().contains(/(?:\bself\.|[^.\w])toolTip\s*=(?!=|\s*nil)/.wordBoundaryKind(.simple)) ? nil : (String(match.output.1), line(match.range.lowerBound, in: code))
        }
    }

    @Test(arguments: [
        #"Button { clear() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("关闭")"#,
        #"Button(action: clear) { Image(systemName: "xmark") }"#,
        "Button(role: .cancel, action: clear) {\n    Image(systemName: a ? \"b\" : \"c\")\n}\n.buttonStyle(.plain)\nText(a).help(b)",
        #"Menu { Button("甲") {} } label: { Glyph(size: 1) }.menuIndicator(.hidden)"#,
        #"Button("关闭", systemImage: "xmark") { clear() }.labelStyle(.iconOnly)"#,
        #"Button { clear() } label: { icon("xmark") }; func icon(_ name: String) -> some View { Image(systemName: name) }"#,
        #"Button { clear() } label: { Image(systemName: "xmark") } // .help("关闭")"#,
        #"Button(action: clear, label: { Image(systemName: "xmark") })"#, #"Button(role: .cancel, action: { say(Text("关闭")) }, label: { Image(systemName: "xmark") })"#,
        #"Menu(content: { Button(action: clear, label: { Text("甲") }) }, label: { Image(systemName: "ellipsis") })"#,
        #"Button { clear() } label: { Label("关闭", systemImage: "xmark").labelStyle(.iconOnly) }"#, #"Button(action: clear) { Label("关闭", systemImage: "xmark").labelStyle(IconOnlyLabelStyle()) }"#,
        #"HStack { Button("关闭", systemImage: "xmark") { clear() } }.labelStyle(.iconOnly)"#, #"HStack { Button { clear() } label: { Label("关闭", systemImage: "xmark") }; Button("甲") {} }.labelStyle(.iconOnly)"#,
        #"var body: some View { list.labelStyle(.iconOnly) }; var list: some View { Button("关闭", image: .cross, action: clear) }"#,
    ]) func 该拦的(_ source: String) { #expect(Self.offences(in: 界面颜色.code(source)).count == 1, "\(source)") }

    @Test(arguments: [
        #"Button { clear() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("关闭").accessibilityLabel("关闭")"#,
        "Button(action: clear) { Image(systemName: \"xmark\") }\n    .disabled(a)   // 原因\n    .help(name)",
        #"Button("关闭") { clear() }"#, #"Button("关闭", action: clear)"#, "Button(title, role: .cancel) { clear() }", #"Button("添加", systemImage: "plus") { add() }"#,
        #"Button { clear() } label: { HStack { Text("关闭"); Image(systemName: "xmark") } }"#, #"Button { clear() } label: { Label("关闭", systemImage: "xmark") }"#,
        "Button(action: run) { label(hint) }; func label(_ hint: Hint) -> some View { Text(hint.title) }",
        "Menu { list } label: { Cap(text) }; struct Cap: View { var body: some View { Text(text) } }",
        #"Menu("更多") { list }"#, "let a = Question.Button(id: b)", "func makeNSView(context: Context) -> Button { Button() }", "final class Button: NSButton { init() {} }",
        #"Button(action: clear, label: { Text("关闭") })"#, #"Menu(content: { Button(action: clear, label: { Text("甲") }) }, label: { Label("更多", systemImage: "ellipsis") })"#, #"Button(action: clear, label: { Image(systemName: "xmark") }).help("关闭")"#,
        #"HStack { Button("关闭", systemImage: "xmark") { clear() }.help("关闭"); Button("甲") {}; Button { clear() } label: { Text("乙") } }.labelStyle(.iconOnly)"#,
    ]) func 不该拦的(_ source: String) { #expect(Self.offences(in: 界面颜色.code(source)).isEmpty, "\(source)") }

    @Test(arguments: [
        ("final class Cross: NSButton { init() { imagePosition = .imageOnly; toolTip = nil } }", true), ("final class Cross: NSButton, Named { override func draw(_ rect: NSRect) { icon.draw(in: rect) } }", true),
        ("final class Pop: NSPopUpButton { init() { mark.toolTip = name; if toolTip == name {} } }", true),
        ("final class Cross: NSButton { init() { if words == nil { toolTip = name } } }", false), ("final class Cross: NSButton { init() { self.toolTip = name } }", false), ("final class Cross: FloatingBarButton { init() {} }", false),
    ]) func 按钮类要设提示(_ source: String, isSilent: Bool) { #expect(Self.silent(in: 界面颜色.code(source)).isEmpty != isSilent, "\(source)") }

    @Test func 只有图标的按钮都有悬停提示() throws {
        var sources: [(path: String, code: String)] = []
        for folder in 界面颜色.folders {
            let all = FileManager.default.enumerator(at: 界面用词.root.appending(path: folder), includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
            let files = all.filter { $0.pathExtension == "swift" }
            #expect(!files.isEmpty, "\(folder) 里没找到源码")   // 目录写错时不至于空跑
            sources += try files.map { ($0.path().replacingOccurrences(of: 界面用词.root.path(), with: ""), 界面颜色.code(try String(contentsOf: $0, encoding: .utf8))) }
        }
        let views = sources.reduce(into: Set<String>()) { $0.formUnion(Self.wordy(in: $1.code, "struct")) }
        let missing = sources.flatMap { file in Self.offences(in: file.code, views: views).map { "\(file.path):\($0)" } }
        #expect(missing.isEmpty, "这些按钮只有图标，加上 .help(…)，与旁白名相同：\n\(missing.sorted().joined(separator: "\n"))")
        let silent = sources.flatMap { file in Self.silent(in: file.code).map { (key: "\(file.path) \($0.name)", place: "\(file.path):\($0.line) \($0.name)") } }
        let unnamed = silent.filter { !Self.written.contains($0.key) }.map(\.place)
        #expect(unnamed.isEmpty, "这些按钮类没设 toolTip：只画图标的设成与旁白名相同，写着字的列进 written：\n\(unnamed.sorted().joined(separator: "\n"))")
        #expect(Self.written.subtracting(silent.map(\.key)).isEmpty, "这些例外用不着了")
    }
}
