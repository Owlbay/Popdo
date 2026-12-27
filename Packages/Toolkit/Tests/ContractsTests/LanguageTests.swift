import Foundation
import StageCheck
import Testing

/// 漏掉的字编译器不会提醒，在这里查源码与翻译表（多语言规格第 12 节）。
/// 写死的字与格式只查搬完的目录；用了 `tr` 等写法的句子和翻译表处处都查，没搬完也得对得上。
@Suite struct 界面多语言 {
    static let sources = "Packages/Toolkit/Sources/"
    /// 除中文外要有的语言，与它分几种单复数。加一种语言时在这里加一行。
    static let languages = ["en": ["one", "other"]]
    static let writers: Set<String> = ["tr", "name", "synonyms", "systemName"]

    struct Offence: Equatable { var line: Int, text: String }

    // MARK: 还没搬的目录

    static let unmoved: [String] = {
        let file = 界面用词.root.appending(path: "Verification/Languages/unmoved.txt")
        return (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? ["读不到 unmoved.txt"]
    }()
    /// 列了上级就包括它下面的全部。
    static func isUnmoved(_ path: String, in list: [String]) -> Bool { list.contains { path == $0 || path.hasPrefix($0 + "/") } }
    /// 不存在的、写在别处的、写了两遍的行：删了也不起作用，或者什么都没管住。
    static func wrongLines(in list: [String]) -> [String] {
        list.enumerated().filter { index, path in
            !(path.hasPrefix("App/") || path.hasPrefix(sources)) || path.hasSuffix("/") || list[..<index].contains(path)
                || !FileManager.default.fileExists(atPath: 界面用词.root.appending(path: path).path)
        }.map(\.element)
    }

    @Test func 清单里的目录都真实存在() {
        #expect(Self.wrongLines(in: Self.unmoved).isEmpty, "清单里这几行不对，要写成从仓库根算起的路径，末尾不带斜杠")
    }
    @Test func 清单写错时查得出() {
        let good = Self.sources + "Shared/Words"
        #expect(Self.wrongLines(in: [good]).isEmpty)
        for bad in [Self.sources + "Shared/Wrods", "Shared/Words", good + "/", ""] { #expect(Self.wrongLines(in: [good, bad]) == [bad]) }
        #expect(Self.wrongLines(in: [good, good]) == [good])
    }
    @Test func 列了上级时新建的子目录算还没搬() {
        let list = ["甲/翻译", "甲/外观/一份.swift"]
        #expect(Self.isUnmoved("甲/翻译/新来的/文件.swift", in: list) && Self.isUnmoved("甲/外观/一份.swift", in: list))
        #expect(!Self.isUnmoved("甲/翻译器/文件.swift", in: list) && !Self.isUnmoved("甲/外观/别的.swift", in: list))
    }

    // MARK: 写死的字与格式

    /// 直接收字的系统写法。给它字面量，会去主程序包里找译文，找不到就原样显示。
    static let views: Set<String> = [
        "Text", "Button", "Label", "Toggle", "Picker", "Menu", "TextField", "SecureField", "Section", "GroupBox", "Link", "LabeledContent", "DisclosureGroup", "Stepper", "Slider",
        "DatePicker", "ColorPicker", "ProgressView", "Gauge", "ShareLink", "NavigationLink", "ContentUnavailableView", "ControlGroup", "Tab", "Window", "WindowGroup", "CommandMenu",
        ".help", ".accessibilityLabel", ".accessibilityHint", ".accessibilityValue", ".navigationTitle", ".navigationSubtitle", ".alert", ".confirmationDialog", ".badge",
    ]
    /// 汉字与全角标点。「“”…—·」中英文都用，不算。
    static func isChinese(_ text: String) -> Bool {
        hasHan(text) || text.unicodeScalars.contains { (0x3000...0x303F).contains($0.value) || (0xFF00...0xFFEF).contains($0.value) }
    }
    private static func hasHan(_ text: String) -> Bool { text.unicodeScalars.contains(where: \.properties.isIdeographic) }

    /// 一个字面量是翻译表里的什么。
    enum Role { case key, named, chinese, comment, raw }
    static func role(of literal: 界面用词.Literal) -> Role {
        guard literal.isWhole, let call = literal.calls.first else { return .raw }
        if writers.contains(call.name), call.label == nil { return .key }
        // tr(key: .init("feature.off", defaultValue: "关闭", comment: "…"))
        guard [".init", "LocalizedStringResource"].contains(call.name), literal.calls.count > 1, writers.contains(literal.calls[1].name), literal.calls[1].label == "key" else { return .raw }
        return switch call.label { case nil: .named; case "defaultValue": .chinese; case "comment": .comment; default: .raw }
    }

    /// - Parameter isBase: 取字本身：里面的全角符号是拿来拆、拿来包的，系统的语言与地区也只在那里读。
    static func offences(in source: String, isBase: Bool = false) -> [Offence] {
        let (literals, notes) = 界面用词.scan(source), code = 界面颜色.code(source)
        var found: [Offence] = []
        /// 行尾写明了原因的放过。
        func report(_ line: Int, _ text: String, until end: Int? = nil) {
            if notes[end ?? line]?.contains(/^不译：\s*\S/) != true { found.append(Offence(line: line, text: text)) }
        }
        for (line, note) in notes where note.contains(/^不译\s*[：:]?\s*$/) { found.append(Offence(line: line, text: "「不译」没写原因")) }
        for literal in literals where role(of: literal) == .raw {
            let first = literal.calls.first
            if isBase ? hasHan(literal.value) : isChinese(literal.value) {
                report(literal.line, "没有取字：\(literal.text)", until: literal.end)
            } else if let first, views.contains(first.name), first.label == nil, literal.isWhole, literal.text.contains(where: \.isLetter) {
                report(literal.line, "\(first.name) 里直接写字：\(literal.text)", until: literal.end)
            }
            if ["Locale", ".init"].contains(first?.name), first?.label == "identifier", literal.value.hasPrefix("zh") { report(literal.line, "写死的中文地区", until: literal.end) }
        }
        if !isBase {
            func line(_ place: String.Index) -> Int { code[..<place].count { $0 == "\n" } + 1 }
            let rules: [Regex<Substring>] = [
                /Locale\.(?:current|autoupdatingCurrent|preferredLanguages)\b/, /\blocale:\s*\.(?:current|autoupdatingCurrent)\b/, /\blocalized(?:Standard|CaseInsensitive)?Compare\b/,
                // 只写「.current」的几种：x.locale(.current)、environment(\.locale, .current)、f.locale = .current；let l: Locale = .current、var l: Locale { .current }
                /\.locale\s*[(,=]\s*\.(?:current|autoupdatingCurrent)\b/, /\bLocale\??\s*[={]\s*\.(?:current|autoupdatingCurrent)\b/, /\.localized(?:Standard)?\b/,
            ]
            for match in rules.flatMap({ code.matches(of: $0.wordBoundaryKind(.simple)) }) { report(line(match.startIndex), "跟系统走的写法：\(match.output)") }
            for match in code.matches(of: /\.formatted\(/) where !arguments(after: match.range.upperBound, in: code).contains(/\blocale\b/.wordBoundaryKind(.simple)) {
                report(line(match.range.lowerBound), "没有指定地区的 .formatted")
            }
        }
        return found.sorted { ($0.line, $0.text) < ($1.line, $1.text) }
    }
    /// 从左括号后面读到与它配对的右括号。
    private static func arguments(after start: String.Index, in code: String) -> Substring {
        var depth = 1
        let end = code[start...].firstIndex { if $0 == "(" { depth += 1 } else if $0 == ")" { depth -= 1 }; return depth == 0 }
        return code[start..<(end ?? code.endIndex)]
    }

    @Test(arguments: [
        #"let a = "取消""#, #"case "关闭": 1"#, #"fatalError("不该到这里")"#, #"let a = b.joined(separator: "、")"#, #"let a = "\(b)：\(c)""#,
        #"tr("共\(on ? "开" : "关")")"#.replacingOccurrences(of: #" : "关""#, with: " : b"), #"tr(a == "甲" ? b : c)"#, #"String(localized: "取消")"#, #"names.name("区域截图")"#,
        "f(\"\"\"\n    取消\n    \"\"\")", "a(\"取消\")   // 按钮，不译：内部", "// 不译：内部\nlet a = \"取消\"", "let a = \"取消\" // 不译 : 内部",
        #"Text("Cancel")"#, #"Text("取消")"#, #"Button("Cancel") {}"#, #"Button("Cancel", role: .cancel) {}"#, "Label(\n    \"Copy\", systemImage: \"doc\")", #"Text(on ? "On" : name)"#, #"Text("v\(version)")"#, #"icon.help("Close")"#, #"Toggle(("On"), isOn: $a)"#,
        "Locale.current", "a.locale = Locale.autoupdatingCurrent", "Locale.preferredLanguages.first", "a.folding(options: [], locale: .current)", "count.formatted()", "bytes.formatted(.byteCount(style: .file))",
        #"Locale(identifier: "zh-Hans")"#, #"a.locale(.init(identifier: "zh_CN"))"#, "a.localizedStandardCompare(b)", "a.localizedCompare(b)", "a.localizedCaseInsensitiveCompare(b)", "let a = 1   // 不译：",
        "count.formatted(.number.locale(.current))", "a.locale(\n    .autoupdatingCurrent)", #"a.environment(\.locale, .current)"#, "a.locale = .current", "var a: Locale = .current", "var a: Locale? = .autoupdatingCurrent", "var a: Locale { .current }",
        "a.sorted(using: .localizedStandard)", "a.sorted(using: String.StandardComparator.localized)", "let a = 1   // 不译",
    ]) func 该拦的写法(_ source: String) { #expect(Self.offences(in: source).count == 1, "\(source)") }

    @Test(arguments: [
        #"tr("取消")"#, #"tr("共 \(count) 项")"#, #"name("区域截图")"#, #"f(synonyms("截屏、抓图"), systemName("辅助功能"))"#, #"tr(on ? "开" : (half ? "半开" : "关"))"#, #"tr("外 \(tr("内"))")"#,
        #"tr(key: .init("feature.off", defaultValue: "关闭", comment: "关掉一项功能"))"#, "tr(\"\"\"\n    取消\n    \"\"\")", "// 取消\n/* 取消 */ let a = 1", "f(\"\"\"\n    取消\n    \"\"\")   // 不译：发给模型",
        #"let a = "取消"   // 不译：用户输入"#, #"Text("OK")   // 不译：产品名"#, "let a = Locale.current.region   // 不译：只取地区",
        #"Text(tr("取消"))"#, #"Text(verbatim: "Popdo")"#, #"Text("\(a) → \(b)")"#, #"Toggle("", isOn: $a)"#, #"Label(title, systemImage: "doc")"#, #"Image("cross")"#, #"Text(a == "on" ? b : c)"#, #"run("task")"#, #"let a = "“\(b)”…""#,
        "Words.locale", "count.formatted(.number.locale(Words.locale))", "count.formatted(.number\n    .locale(Words.locale))", #"Locale(identifier: "en_US_POSIX")"#, #"Locale.Language(identifier: "zh-Hans")"#, #""Locale.current""#, "a.localizedStandardContains(b)",
        #"a.environment(\.locale, Words.locale)"#, "a.locale = Words.locale", "var a: Locale { Words.locale }", "var a: Calendar = .current", "a.localizedDescription",
    ]) func 不该拦的写法(_ source: String) { #expect(Self.offences(in: source).isEmpty, "\(source)") }

    @Test func 说得出在哪一行() {
        #expect(Self.offences(in: "let a = /\"/\n/* 一\n二 */\nText(\"\"\"\n    测试\n    \"\"\")\ncount.formatted()").map(\.line) == [4, 7])
    }
    @Test func 取字本身可以读系统的地区() {
        #expect(Self.offences(in: #"let a = Locale.current, b = "［\(c)］""#, isBase: true).isEmpty)
        #expect(Self.offences(in: #"let a = "取消""#, isBase: true).count == 1)
    }

    // MARK: 代码与翻译表对得上

    /// 代码里要取的一条。`chinese` 只有另起键名的才有。
    struct Used: Equatable { var line: Int, key: String, chinese: String? = nil, isNamed = false }
    static func used(in source: String) -> [Used] {
        var found: [Used] = []
        for literal in 界面用词.scan(source).literals {
            switch role(of: literal) {
            case .key: found.append(Used(line: literal.line, key: literal.value))
            case .named: found.append(Used(line: literal.line, key: literal.value, isNamed: true))
            case .chinese: if let last = found.indices.last, found[last].isNamed { found[last].chinese = literal.value }
            case .raw where literal.isWhole && literal.calls.first?.label == "key" && writers.contains(literal.calls.first?.name ?? ""):   // tr(key: "feature.off")
                found.append(Used(line: literal.line, key: literal.value, isNamed: true))
            case .comment, .raw: break
            }
        }
        return found
    }

    /// 占位符：`%@`、`%lld`、`%1$@`、`%.1f`。
    static func placeholders(in text: String) -> [(range: Range<String.Index>, order: Int?, type: String)] {
        text.matches(of: /%%|%(?:(\d+)\$)?[-+0#,']*\d*(?:\.\d+)?((?:hh|h|ll|l|q|z|t|j|L)?[@diouxXeEfFgGaAcCsSp])/).compactMap { match in
            match.output.2.map { (match.range, match.output.1.flatMap { Int($0) }, String($0)) }
        }
    }
    /// 翻译表的键换成与代码里相同的样子：占位符都是一个 `slot`。
    static func shape(_ key: String) -> String {
        var text = "", rest = key.startIndex
        for one in placeholders(in: key) { text += key[rest..<one.range.lowerBound] + String(界面用词.slot); rest = one.range.upperBound }
        return (text + key[rest...]).replacingOccurrences(of: "%%", with: "%")
    }

    /// 代码里有、表里没有的，与反过来的。换了插值的类型（%lld 变成 %@）时两个键形状相同，另靠 sync.sh 标的 stale 与 `doubled` 查：
    /// 一个字面量只有一个键，形状相同的键比字面量多，就有不用的。
    static func gaps(_ used: [Used], _ table: Catalog) -> (missing: [Offence], unused: [String], doubled: [String]) {
        let keys = Dictionary(grouping: table.strings.keys, by: shape), wanted = Set(used.map(\.key))
        let doubled = keys.filter { shape, same in same.count > max(1, used.count { $0.key == shape }) }.values.map { $0.sorted().joined(separator: "、") }.sorted()
        let missing = used.compactMap { one -> Offence? in
            guard one.isNamed else { return keys[one.key] == nil ? Offence(line: one.line, text: "表里没有：\(one.key)") : nil }
            guard let chinese = one.chinese else { return Offence(line: one.line, text: "另起键名的没写 defaultValue：\(one.key)") }
            if (one.key + chinese).unicodeScalars.contains(界面用词.slot) { return Offence(line: one.line, text: "另起键名的不能带插值：\(one.key)") }
            guard let entry = table.strings[one.key] else { return Offence(line: one.line, text: "表里没有：\(one.key)") }
            return entry.localizations?["zh-Hans"]?.stringUnit?.value == chinese ? nil : Offence(line: one.line, text: "表里的中文和代码不同：\(one.key)")
        }
        return (missing, table.strings.filter { key, entry in entry.extractionState == "stale" || !wanted.contains(shape(key)) && !wanted.contains(key) }.keys.sorted(), doubled)
    }

    @Test func 代码与表互相对得上() throws {
        let source = #"""
        tr("共 \(count) 项"); tr(on ? "开" : "关"); tr("进度 100%，剩 \(left)")
        tr(key: .init("feature.off", defaultValue: "关闭", comment: "关掉一项功能"))
        tr("说\"好\"\n\u{4E00}")
        tr("""
            第一行 \
            接着
              缩进
            """)
        name("区域截图"); synonyms("截屏、抓图"); systemName("辅助功能"); Self.name("不算"); tr("外 \(tr("内"))")
        """#
        let keys = ["共 %lld 项", "开", "关", "进度 100%%，剩 %1$@", "说\"好\"\n一", "第一行 接着\n  缩进", "区域截图", "截屏、抓图", "辅助功能", "外 %@", "内"]
        let named = #""feature.off": {"localizations": {"zh-Hans": {"stringUnit": {"state": "new", "value": "关闭"}}}}"#
        func table(_ keys: [String], _ named: String) throws -> Catalog {
            try Catalog(#"{"strings": {"# + (keys.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) + ": {}" } + [named]).joined(separator: ",") + "}}")
        }
        let whole = Self.gaps(Self.used(in: source), try table(keys, named))
        #expect(whole.missing.isEmpty && whole.unused.isEmpty, "\(whole)")
        let lacking = Self.gaps(Self.used(in: source), try table(Array(keys.dropFirst()) + ["旧的 %@"], named.replacingOccurrences(of: "关闭", with: "关掉")))
        #expect(lacking.missing == [Offence(line: 1, text: "表里没有：共 \(界面用词.slot) 项"), Offence(line: 2, text: "表里的中文和代码不同：feature.off")])
        #expect(lacking.unused == ["旧的 %@"])
        let bare = Self.used(in: #"tr(key: "a.b"); tr(key: .init("a.c", defaultValue: "共 \(n) 项"))"#)
        #expect(Self.gaps(bare, try table([], named)).missing.map(\.text) == ["另起键名的没写 defaultValue：a.b", "另起键名的不能带插值：a.c"])
    }

    @Test func 换了插值的类型后旧的一条查得出() throws {
        func gaps(_ source: String, _ table: String) throws -> (missing: [Offence], unused: [String], doubled: [String]) { Self.gaps(Self.used(in: source), try Catalog(#"{"strings": {\#(table)}}"#)) }
        let once = #"tr("共 \(String(n)) 项")"#, twice = once + #"; tr("共 \(n) 项")"#
        let marked = try gaps(once, #""共 %@ 项": {}, "共 %lld 项": {"extractionState": "stale"}"#)
        #expect(marked.missing.isEmpty && marked.unused == ["共 %lld 项"])
        #expect(try gaps(once, #""共 %@ 项": {}, "共 %lld 项": {}"#).doubled == ["共 %@ 项、共 %lld 项"])   // 标记被人去掉了
        for (source, table) in [(once, #""共 %@ 项": {"extractionState": "manual"}"#), (twice, #""共 %@ 项": {}, "共 %lld 项": {}"#), (once + once, #""共 %@ 项": {}"#)] {
            let good = try gaps(source, table)
            #expect(good.missing.isEmpty && good.unused.isEmpty && good.doubled.isEmpty, "\(source) \(table)")
        }
    }

    // MARK: 翻译表自己

    /// `.xcstrings` 里用得到的几样。
    struct Catalog: Decodable {
        struct Entry: Decodable { var extractionState: String?; var localizations: [String: Localization]? }
        struct Localization: Decodable {
            struct Unit: Decodable { var state: String, value: String }
            struct Variations: Decodable { var plural: [String: Localization]?; var device: [String: Localization]? }
            struct Substitution: Decodable { var argNum: Int?; var formatSpecifier: String; var variations: Variations }
            var stringUnit: Unit?
            var variations: Variations?
            var substitutions: [String: Substitution]?
            /// 全部写着的字，`path` 是在哪种单复数、哪种设备下。
            var units: [(path: String, unit: Unit)] {
                var all = stringUnit.map { [("", $0)] } ?? []
                for branch in [variations?.plural, variations?.device] { for (name, one) in branch ?? [:] { all += one.units.map { ("\(name)\($0.path)", $0.unit) } } }
                return all.sorted { $0.0 < $1.0 }
            }
            /// 连同替换进去的那几段，用来比两处是不是一样。
            var wording: [String] {
                units.map { "\($0.path) \($0.unit.value)" } + (substitutions ?? [:]).sorted { $0.key < $1.key }.flatMap { name, one in Localization(variations: one.variations).units.map { "\(name).\($0.path) \($0.unit.value)" } }
            }
        }
        var strings: [String: Entry]
        init(_ json: String) throws { strings = try JSONDecoder().decode(Self.self, from: Data(json.utf8)).strings }
    }

    /// 一句英文的毛病：汉字、全角标点、禁用词、三个点。
    static func misspelt(_ english: String) -> [String] {
        (isChinese(english) ? ["有汉字或全角标点"] : []) + (english.contains("...") ? ["三个点要写成 …"] : [])
            + english.matches(of: /(?i)\b(?:please|sorry|successfully|plug-?ins?|enabl(?:e|es|ed|ing)|disabl(?:e|es|ed|ing)|mactoolkit)\b/.wordBoundaryKind(.simple)).map { "禁用词 \($0.output)" }
    }
    /// 第几个参数是什么类型。`%#@名字@` 换成它替的那个参数。
    private static func types(in text: String, _ parts: [String: Catalog.Localization.Substitution] = [:]) -> [String] {
        var text = text
        for (name, part) in parts { text = text.replacingOccurrences(of: "%#@\(name)@", with: "%\(part.argNum.map { "\($0)$" } ?? "")\(part.formatSpecifier)") }
        return placeholders(in: text).enumerated().map { index, one in "\(one.order ?? index + 1) \(one.type)" }.sorted()
    }

    static func flaws(_ key: String, _ entry: Catalog.Entry) -> [String] {
        let all = entry.localizations ?? [:]
        var found: [String] = []
        let own = types(in: all["zh-Hans"]?.stringUnit?.value ?? key)
        for language in all.keys.sorted() where language != "zh-Hans" && languages[language] == nil { found.append("\(language) 不在要查的语言里") }
        for (language, plurals) in languages.sorted(by: { $0.key < $1.key }) {
            let text = all[language], units = text?.units ?? [], parts = text?.substitutions ?? [:]
            let pieces = parts.mapValues { Catalog.Localization(variations: $0.variations).units }
            let every = units + pieces.values.joined()
            guard !units.isEmpty, every.allSatisfy({ !$0.unit.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ["translated", "needs_review"].contains($0.unit.state) }) else { found.append("\(language) 没有译"); continue }
            for (path, unit) in units where types(in: unit.value, parts) != own { found.append("\(language) \(path) 占位符和中文不同：\(unit.value)") }
            for (name, piece) in pieces where !piece.allSatisfy({ $0.unit.value.contains("%arg") }) { found.append("\(language) 替换段 \(name) 里少了 %arg") }
            // 每个整数都要分单复数；整句没有字的（3 / 10）不用。
            let numbers = own.filter { $0.contains(/[diu]$/) }
            func isPlural(_ branch: [String: Catalog.Localization]?) -> Bool { Set(plurals).isSubset(of: Set((branch ?? [:]).keys)) }
            let isWhole = numbers.count == 1 && (isPlural(text?.variations?.plural) || text?.variations?.device?.values.allSatisfy { isPlural($0.variations?.plural) } == true)
            let inParts = Set(parts.values.filter { isPlural($0.variations.plural) }.map { "\($0.argNum ?? 1) \($0.formatSpecifier)" })
            let hasWords = every.contains { $0.unit.value.replacing(/%#@\w+@|%arg/, with: "").replacing(/%(?:\d+\$)?(?:ll|l)?[@diuf]/, with: "").contains(where: \.isLetter) }
            if hasWords, !isWhole, !Set(numbers).isSubset(of: inParts) { found.append("\(language) 带数量，没写单复数") }
            if language == "en" { found += every.flatMap { misspelt($0.unit.value) } }
        }
        if ([key] + all.values.flatMap { $0.units.map(\.unit.value) }).contains(where: { placeholders(in: $0).contains { $0.type.contains(/[eEfFgGaA]$/) } }) { found.append("小数没有先格式化") }
        return found
    }

    /// 简写：一条中文与它的英文。
    private static func entry(_ english: String) -> String { #"{"localizations": {"en": \#(english)}}"# }
    private static func unit(_ value: String, _ state: String = "translated") -> String { #"{"stringUnit": {"state": "\#(state)", "value": "\#(value)"}}"# }
    private static func plural(_ one: String, _ other: String) -> String { #"{"variations": {"plural": {"one": \#(unit(one)), "other": \#(unit(other))}}}"# }
    private static let parts = #"{"stringUnit": {"state": "translated", "value": "%#@a@ in %#@b@"}, "substitutions": {"a": {"argNum": 1, "formatSpecifier": "lld", "variations": {"plural": {"one": \#(unit("%arg file")), "other": \#(unit("%arg files"))}}}, "b": {"argNum": 2, "formatSpecifier": "lld", "variations": {"plural": {"one": \#(unit("%arg folder")), "other": \#(unit("%arg folders"))}}}}}"#

    @Test(arguments: [
        ("取消", "{}"), ("取消", entry(unit(""))), ("取消", entry(unit(" ", "needs_review"))), ("取消", entry(unit("Cancel", "new"))), ("取消", #"{"shouldTranslate": false}"#),
        ("取消", #"{"localizations": {"en": \#(unit("Cancel")), "ja": \#(unit("Cancel"))}}"#),
        ("删除「%@」", entry(unit("Delete"))), ("删除「%@」", entry(unit("Delete “%lld”"))), ("「%@」改成「%@」", entry(unit("“%1$@” to “%1$@”"))), ("进度 100%", entry(unit("%@ 100%"))),
        ("共 %lld 项", entry(unit("%lld items"))), ("共 %lld 项", entry(#"{"variations": {"plural": {"other": \#(unit("%lld items"))}}}"#)), ("共 %lld 项", entry(plural("One item", "%lld items"))),
        ("%lld 个目录，%lld 个文件", entry(plural("%1$lld folder, %2$lld files", "%1$lld folders, %2$lld files"))), ("%lld 个文件，%lld 个目录", entry(parts.replacingOccurrences(of: "%arg folders", with: "folders"))),
        ("剩余 %lf 秒", entry(unit("%lf seconds left"))), ("剩余 %.1f 秒", entry(unit("%.1f seconds left"))),
        ("取消", entry(unit("取消"))), ("取消", entry(unit("Cancel。"))), ("取消", entry(unit("“Cancel”，now"))), ("设置", entry(unit("Settings..."))),
        ("请稍后", entry(unit("Please wait"))), ("开启", entry(unit("Enable"))), ("已关闭", entry(unit("disabled"))), ("功能", entry(unit("Plugins"))), ("好了", entry(unit("Copied successfully"))),
    ]) func 该拦的译文(_ key: String, _ json: String) throws {
        let table = try Catalog(#"{"strings": {"\#(key)": \#(json)}}"#)
        #expect(Self.flaws(key, try #require(table.strings[key])).count == 1, "\(key) \(json)")
    }

    @Test(arguments: [
        ("取消", entry(unit("Cancel"))), ("取消", entry(unit("Cancel", "needs_review"))), ("设置…", entry(unit("Settings…"))), ("删除「%@」", entry(unit("Delete “%@”"))),
        ("「%@」改成「%@」", entry(unit("“%2$@” from “%1$@”"))), ("进度 100%", entry(unit("100% done"))), ("共 %lld 项", entry(plural("%lld item", "%lld items"))), ("%lld / %lld", entry(unit("%lld / %lld"))),
        ("%@ 有 %lld 项", entry(plural("%2$lld item in %1$@", "%2$lld items in %1$@"))), ("%lld 个文件，%lld 个目录", entry(parts)), ("剩余 %@ 秒", entry(unit("%@ seconds left"))), ("能不能用", entry(unit("Ability, disability, pleased"))),
        ("feature.off", #"{"localizations": {"zh-Hans": \#(unit("关闭", "new")), "en": \#(unit("Turn Off"))}}"#),
    ]) func 不该拦的译文(_ key: String, _ json: String) throws {
        let table = try Catalog(#"{"strings": {"\#(key)": \#(json)}}"#)
        #expect(Self.flaws(key, try #require(table.strings[key])).isEmpty, "\(key) \(json)")
    }

    // MARK: 各处译得一样

    /// 用词表里的一条。键名为空的以中文原文为键；英文两个的是单数与复数。
    struct Term: Equatable { var chinese: String, key: String?, english: [String], aliases = "" }
    /// 表头同时有「中文」「英文」的才是词条，按表头的名字找列。
    static func terms(in glossary: String) -> [Term] {
        var heads: [String] = [], found: [Term] = []
        for line in glossary.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("|") else { heads = []; continue }
            let cells = line.split(separator: "|", omittingEmptySubsequences: false).dropFirst().dropLast().map { $0.trimmingCharacters(in: .whitespaces) }
            if heads.isEmpty { heads = cells; continue }
            func cell(_ head: String) -> String? { heads.firstIndex(of: head).flatMap { cells.indices.contains($0) ? cells[$0] : nil } }
            guard let chinese = cell("中文"), let english = cell("英文"), !chinese.allSatisfy({ "-: ".contains($0) }) else { continue }
            found.append(Term(chinese: chinese, key: cell("键名")?.trimmingCharacters(in: ["`"]), english: english.components(separatedBy: " ／ "), aliases: cell("英文别名") ?? ""))
        }
        return found
    }

    /// 同一个键译得不一样的，与没照用词表写的。`tables` 的键是模块名。
    static func conflicts(_ tables: [String: Catalog], _ terms: [Term]) -> [String] {
        var seen: [String: (module: String, wording: [String])] = [:], found: [String] = []
        let glossary = Dictionary(terms.map { ($0.key ?? $0.chinese, $0) }) { first, _ in first }
        for (module, table) in tables.sorted(by: { $0.key < $1.key }) {
            for (key, entry) in table.strings.sorted(by: { $0.key < $1.key }) {
                guard let text = entry.localizations?["en"], !text.units.isEmpty else { continue }   // 没译的另有一条查
                if let first = seen[key], first.wording != text.wording { found.append("「\(key)」在 \(first.module) 与 \(module) 译得不同") } else { seen[key] = seen[key] ?? (module, text.wording) }
                guard let term = glossary[key] else { continue }
                for (path, unit) in text.units where unit.value != (path.hasPrefix("one") ? term.english[0] : term.english.last) { found.append("\(module)「\(key)」没照用词表：\(unit.value)") }
            }
        }
        return found
    }

    private static let glossary = """
        | 中文 | 英文 | 用在哪 | 英文别名 |
        |---|---|---|---|
        | 截图 | Screenshot | 甲 | snip |
        | %lld 项 | %lld item ／ %lld items | 乙 | — |

        | 中文 | 英文 | 键名 |
        |---|---|---|
        | 关闭 | Turn Off | `feature.off` |

        | 中文 | 备选 |
        |---|---|
        | 不算 | No |
        """
    @Test func 认得用词表() {
        #expect(Self.terms(in: Self.glossary) == [
            Term(chinese: "截图", key: nil, english: ["Screenshot"], aliases: "snip"), Term(chinese: "%lld 项", key: nil, english: ["%lld item", "%lld items"], aliases: "—"), Term(chinese: "关闭", key: "feature.off", english: ["Turn Off"]),
        ])
    }
    @Test func 译得不同与没照用词表的都查得出() throws {
        func table(_ entries: [String: String]) throws -> Catalog { try Catalog(#"{"strings": {"# + entries.map { "\"\($0.key)\": \(Self.entry($0.value))" }.joined(separator: ",") + "}}") }
        let terms = Self.terms(in: Self.glossary), good = try table(["截图": Self.unit("Screenshot"), "%lld 项": Self.plural("%lld item", "%lld items"), "feature.off": Self.unit("Turn Off"), "关闭": Self.unit("Close"), "复制": Self.unit("Copy")])
        #expect(Self.conflicts(["甲": good, "乙": good], terms).isEmpty)
        #expect(Self.conflicts(["甲": good, "乙": try table(["复制": Self.unit("Duplicate")])], terms).count == 1)
        for bad in ["截图": Self.unit("Capture"), "%lld 项": Self.plural("%lld thing", "%lld items"), "feature.off": Self.unit("Off")] { #expect(Self.conflicts(["甲": try table([bad.key: bad.value])], terms).count == 1, "\(bad)") }
    }

    /// 图标按钮的检查靠 `Text`、标题认出有字，换成取字的写法后仍要认得。
    @Test(arguments: [#"Button(tr("复制")) { copy() }"#, #"Button { copy() } label: { Text(tr("复制")) }"#, #"Button(tr("复制"), systemImage: "doc") { copy() }"#, #"Button { copy() } label: { Label(tr("复制"), systemImage: "doc") }"#])
    func 取了字的按钮仍算有字(_ source: String) { #expect(图标按钮的名称.offences(in: 界面颜色.code(source)).isEmpty) }
    @Test func 只在旁白里取字的图标按钮仍要提示() {
        #expect(图标按钮的名称.offences(in: 界面颜色.code(#"Button { copy() } label: { Image(systemName: "doc") }.accessibilityLabel(tr("复制"))"#)).count == 1)
    }

    // MARK: 查真实的源码

    /// 源码按翻译表归好：App 的字在 AppWords 里，其余各在自己的模块。测试用的替身不进产品，不查。
    private static let modules: [(name: String, folder: String, files: [(path: String, text: String)])] = {
        let all = ImportRule.modules(in: 界面用词.root.appending(path: sources))
        return all.sorted { $0.key < $1.key }.map { name, folder in
            let folders = [sources + folder] + (name == "AppWords" ? ["App"] : [])
            let files = folders.flatMap { folder -> [(path: String, text: String)] in
                let found = FileManager.default.enumerator(at: 界面用词.root.appending(path: folder), includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
                return found.filter { $0.pathExtension == "swift" }.compactMap { url in
                    (try? String(contentsOf: url, encoding: .utf8)).map { (url.path().replacingOccurrences(of: 界面用词.root.path(), with: ""), $0) }
                }
            }
            return (name, sources + folder, files)
        }
    }()
    private static func table(in folder: String) throws -> Catalog? {
        let file = 界面用词.root.appending(path: folder + "/Localizable.xcstrings")
        return FileManager.default.fileExists(atPath: file.path) ? try Catalog(String(contentsOf: file, encoding: .utf8)) : nil
    }

    @Test func 搬完的目录里没有写死的字与格式() {
        let files = Self.modules.flatMap(\.files)
        let moved = files.filter { !Self.isUnmoved($0.path, in: Self.unmoved) }
        for one in ["Shared/Words/Words.swift", "Shared/AppWords/AppWords.swift", "Services/LoginItem/LoginItem.swift"] { #expect(moved.contains { $0.path == Self.sources + one }, "\(one) 没有查到") }
        #expect(files.contains { $0.path.hasPrefix("App/") })   // 目录写错时不至于空跑
        let wrong = moved.flatMap { file in Self.offences(in: file.text, isBase: file.path.hasPrefix(Self.sources + "Shared/Words/")).map { "\(file.path):\($0.line) \($0.text)" } }
        #expect(wrong.isEmpty, "改用 tr 等写法与 Words.locale；确实不该改的，行尾写「// 不译：原因」：\n\(wrong.sorted().joined(separator: "\n"))")
    }

    /// 应用里选了语言后它只剩那一种，「译成」与听写的默认会跟着界面走。测试进程里两者相同，比值查不出，只能查源码；没搬完的目录也查。
    static func readsAppLanguages(_ source: String) -> Bool { 界面颜色.code(source).contains(/\bLocale\s*\.\s*preferredLanguages\b/.wordBoundaryKind(.simple)) }
    @Test func 系统首选语言只从一处读() {
        #expect(Self.readsAppLanguages("{ Locale.preferredLanguages }") && !Self.readsAppLanguages("// Locale.preferredLanguages\nenvironment.preferredLanguages()"))
        let users = Self.modules.flatMap(\.files).filter { Self.readsAppLanguages($0.text) }.map(\.path)
        #expect(users == [Self.sources + "Shared/Words/Words.swift"], "改用 Words.systemLanguages")
    }

    @Test func 代码里的每句都在表里_表里的每条都在用() throws {
        var wrong: [String] = [], count = 0
        for module in Self.modules {
            let table = try Self.table(in: module.folder) ?? Catalog(#"{"strings": {}}"#)
            var wanted: [Used] = []
            for file in module.files {
                let used = Self.used(in: file.text)
                wrong += Self.gaps(used, table).missing.map { "\(file.path):\($0.line) \($0.text)" }
                wanted += used
            }
            count += wanted.count
            let (_, unused, doubled) = Self.gaps(wanted, table), file = "\(module.folder)/Localizable.xcstrings"
            wrong += unused.map { "\(file) 代码已不用，删掉：\($0)" } + doubled.map { "\(file) 只差占位符，有代码已不用的，删掉：\($0)" }
        }
        #expect(count > 0)
        #expect(wrong.isEmpty, "先编译，再运行 Verification/Languages/sync.sh <模块>：\n\(wrong.sorted().joined(separator: "\n"))")
    }

    @Test func 每条译文都齐全() throws {
        let wrong = try Self.modules.flatMap { module in
            try (Self.table(in: module.folder)?.strings ?? [:]).flatMap { key, entry in Self.flaws(key, entry).map { "\(module.name)「\(key)」\($0)" } }
        }
        #expect(wrong.isEmpty, "\(wrong.sorted().joined(separator: "\n"))")
    }

    @Test func 同一个中文各处译得一样() throws {
        let tables = try Dictionary(uniqueKeysWithValues: Self.modules.compactMap { module in try Self.table(in: module.folder).map { (module.name, $0) } })
        #expect(tables["LoginItem"] != nil && tables["AppWords"] != nil)
        let wrong = Self.conflicts(tables, [])
        #expect(wrong.isEmpty, "\(wrong.joined(separator: "\n"))")
    }

    static let glossaryFile = 界面用词.root.appending(path: "specs/multilingual/glossary.md")
    /// 用词表由另一张卡写，还没有它时显示为跳过。
    @Test(.enabled(if: FileManager.default.fileExists(atPath: glossaryFile.path), "还没有 specs/multilingual/glossary.md"))
    func 用词表里有的照抄() throws {
        let terms = Self.terms(in: try String(contentsOf: Self.glossaryFile, encoding: .utf8))
        #expect(terms.count > 100)
        let tables = try Dictionary(uniqueKeysWithValues: Self.modules.compactMap { module in try Self.table(in: module.folder).map { (module.name, $0) } })
        let wrong = terms.flatMap { term in (term.english + [term.aliases]).flatMap(Self.misspelt).map { "用词表「\(term.chinese)」\($0)" } } + Self.conflicts(tables, terms)
        #expect(wrong.isEmpty, "\(wrong.joined(separator: "\n"))")
    }
}
