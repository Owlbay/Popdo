import Foundation
import Testing

/// 界面里不写死颜色，只用 `Look` 的用途名，换主题时才跟得上（主题规格第 4 节）。
@Suite struct 界面颜色 {
    static let sources = "Packages/Toolkit/Sources/"
    static let folders = ["App/", sources]
    /// 颜色数据本身；测试用的替身与帮手不进产品界面。
    static let skipped = ["Colors", "Theme", "Themes", "FixedColors"].map { sources + "Shared/Look/\($0).swift" } + [sources + "TestSupport/"]

    enum Reason: String {
        case mark = "画在桌面或用户画面上的标记"
        case output = "会进导出或复制内容的"
        case backing = "贴着用户图片的衬底与描边"
        case menuBar = "跟菜单栏深浅走的"
        case prompt = "系统提示窗里的内容"
    }
    /// 例外，一行一个文件：属于哪一类，允许哪几种写法。写法不再出现、或文件里多出别的写法，测试都失败。
    static let exceptions: [String: (reason: Reason, allowed: Set<String>)] = [
        "App/ContentIntake/IntakeView.swift": (.backing, [".black", ".white"]),
        "App/Settings/Unsaved/UnsavedSheet.swift": (.backing, [".black"]),
        "App/Shell/StatusMenu.swift": (.menuBar, [".black", ".white", "srgbRed:", "NSColor(name:", "bestMatch(from:"]),
        "App/Shell/System/SystemPrompts.swift": (.prompt, [".secondary"]),
        sources + "Services/Providers/Samples.swift": (.output, ["CGColor(gray:", ".black"]),
        // 放大镜：格线与屏幕以外的部分。
        sources + "Services/Selection/OverlayParts.swift": (.mark, ["NSColor(white:", "underPageBackgroundColor"]),
        // 选中的对象、把手、裁剪的三分线。
        sources + "Plugins/Capture/Editor/CanvasView.swift": (.mark, [".white", "srgbRed:"]),
        sources + "Plugins/Capture/Editor/Document.swift": (.output, [".red", ".orange", ".yellow", ".green", ".blue", ".purple", ".black", ".white", "srgbRed:"]),
        sources + "Plugins/Capture/Editor/Painter.swift": (.output, [".black", ".white", "CGColor(gray:"]),
        sources + "Plugins/Capture/Editor/TextLayout.swift": (.output, [".red"]),
        sources + "Plugins/Capture/Pin/PinBoard.swift": (.output, ["textBackgroundColor"]),
        sources + "Plugins/Capture/Pin/TextPage.swift": (.output, ["textBackgroundColor", "NSColor(name:", "NSColor(white:", "bestMatch(from:"]),
        sources + "Plugins/Capture/Pin/PinMarks.swift": (.mark, ["CGColor(gray:", "srgbRed:"]),
        // 截到的图里透明的地方露出的白底。
        sources + "Plugins/Capture/Common/LongOverview.swift": (.backing, ["CGColor(gray:", ".white"]),
        sources + "Plugins/Capture/Scroll/LongPage.swift": (.backing, [".white"]),
        sources + "Plugins/Clipboard/History/Panel/HistoryPanelView.swift": (.backing, [".black"]),
        // 缩略图与动图的透明处铺白。
        sources + "Plugins/Clipboard/History/Store/Blobs.swift": (.output, ["CGColor(gray:"]),
        sources + "Plugins/Record/GIF/VideoFile.swift": (.output, ["CGColor(gray:"]),
        // 调色板里三个分量的字段名，不是界面颜色。
        sources + "Plugins/Record/GIF/GIFPalette.swift": (.output, [".red", ".green", ".blue"]),
        // 原图上的框与它的白描边。
        sources + "Plugins/OCR/Vision/OriginalView.swift": (.mark, ["srgbRed:", "CGColor(gray:", ".white"]),
        // 进度条上的圆钮固定是白的，靠投影和一圈细边与底下的条分开；条的颜色随主题变。
        sources + "Plugins/Record/Common/PlaybackBar.swift": (.mark, [".white", ".black"]),
        // 白图标衬在固定的 recordingRed 上。
        sources + "Plugins/Speech/Dictation/StripView.swift": (.mark, [".white"]),
    ]

    struct Offence: Equatable { var line: Int, text: String }

    /// 去掉注释与字符串，行数不变。字符串插值里的是代码，留着：`"\(Text(a).foregroundStyle(.secondary))"` 也要拦。
    static func code(_ source: String) -> String {
        let bytes = Array(source.utf8), newline = UInt8(ascii: "\n")
        var kept: [UInt8] = [], at = 0
        func has(_ text: String) -> Bool { bytes[at...].starts(with: text.utf8) }
        func skip(_ count: Int = 1) { for _ in 0..<count where at < bytes.count { if bytes[at] == newline { kept.append(newline) }; at += 1 } }
        /// 读到文件末尾；在插值里则读到与它配对的右括号。
        func readCode(isInterpolation: Bool = false) {
            var depth = 0
            while at < bytes.count {
                if has("//") { while at < bytes.count, bytes[at] != newline { at += 1 }; continue }
                if has("/*") { while at < bytes.count, !has("*/") { skip() }; skip(2); continue }
                if has("\"") || has("#"), readString() { continue }
                if has("(") { depth += 1 } else if has(")") { if depth == 0, isInterpolation { return }; depth -= 1 }
                kept.append(bytes[at]); at += 1
            }
        }
        /// 不是字符串、或一行里没有配对的引号（正则里的），退回原处当代码读。
        func readString() -> Bool {
            let start = (at: at, kept: kept.count), hashes = String(repeating: "#", count: bytes[at...].prefix { $0 == UInt8(ascii: "#") }.count)
            at += hashes.count
            let quote = has("\"\"\"") ? "\"\"\"" : "\"", escape = "\\" + hashes
            if has(quote) {
                at += quote.count; kept += Array("\"\"".utf8)
                while at < bytes.count, quote.count == 3 || bytes[at] != newline {
                    if has(quote + hashes) { at += quote.count + hashes.count; return true }
                    if has(escape + "(") {
                        at += escape.count + 1; kept.append(UInt8(ascii: "("))
                        readCode(isInterpolation: true); kept.append(UInt8(ascii: ")")); at += 1
                    } else { skip(has(escape) ? escape.count + 1 : 1) }
                }
            }
            at = start.at; kept.removeSubrange(start.kept...)
            return false
        }
        readCode()
        return String(decoding: kept, as: UTF8.self)
    }
    static func offences(in source: String, isInner: Bool = false) -> [Offence] {
        let code = code(source).replacing(/(?:shadowColor = |shadow\(color: )\w*\.black\b/.wordBoundaryKind(.simple), with: "")   // 投影总是黑的
        var rules: [Regex<Substring>] = [
            // 用数值造的颜色，参数名各写法不同；自造的动态色。
            /(?:\b(?:NS|CG)?Color(?:\.init)?|\.init)\(\s*(?:[\w.]+,\s*)?(?:red|white|gray|hue|hex|colorSpace|genericGray\w*|genericCMYK\w*)\s*:/, /\bNSColor(?:\.init)?\(\s*name\s*:/,
            /\b(?:srgb|genericGamma22|displayP3|device|calibrated)(?:Red|White|Hue|Cyan)\s*:/, /\bbestMatch\(from:/,
            // 系统的底色、具名颜色、次要色、占位色。
            /\b(?:window|text|control|underPage)BackgroundColor\b/, /\b(?:secondaryLabel|placeholderText)Color\b/, /\.secondary\b/,
            /\bsystem(?:Red|Green|Blue|Orange|Yellow|Brown|Pink|Purple|Teal|Indigo|Mint|Cyan|Gray)\b/,
            /\.(?:red|green|blue|orange|yellow|brown|pink|purple|teal|indigo|mint|cyan|magenta|gray|darkGray|lightGray)\b/,
            /\.(?:black|white)\b/,
            // 系统的占位字：颜色不随主题变，用 `setPlaceholder`。
            /\bplaceholderString\s*=(?!=)/,
        ]
        if isInner { rules.append(/_spi\(Appearance\)/) }
        // 默认的词界按语言学算，`NSColor.systemRed` 中间的点不算断开，会漏。
        return rules.flatMap { code.matches(of: $0.wordBoundaryKind(.simple)) }.map { match in
            Offence(line: code[..<match.startIndex].count { $0 == "\n" } + 1, text: match.output.filter { !$0.isWhitespace })
        }.sorted { ($0.line, $0.text) < ($1.line, $1.text) }
    }

    @Test(arguments: [
        "NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)", "CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)", "NSColor(\n    red: 1, green: 0, blue: 0, alpha: 1)", "Color(red: 1, green: 0, blue: 0)",
        "Color(.displayP3, red: 1, green: 0, blue: 0)", "NSColor(white: 0, alpha: 1)", "Color(white: 0.5)", "CGColor(gray: 0, alpha: 1)", "NSColor(hue: 0, saturation: 0, brightness: 0, alpha: 1)", "Color(hue: 0, saturation: 0, brightness: 0)",
        "NSColor(calibratedWhite: 0, alpha: 1)", "let a: NSColor = .init(deviceRed: 1, green: 0, blue: 0, alpha: 1)", "NSColor(name: nil) { _ in a }", "$0.bestMatch(from: [.aqua, .darkAqua])",
        "NSColor.windowBackgroundColor", "Color(nsColor: .textBackgroundColor)", "view.backgroundColor = .controlBackgroundColor", "NSColor.systemRed", "icon.contentTintColor = .systemOrange", "Color.red", "Text(a).foregroundStyle(.green)",
        "Text(a).foregroundStyle(.secondary)", "row(symbol, .secondary, title)", "label.textColor = .secondaryLabelColor", "Color(nsColor: .placeholderTextColor)",
        "Color.black", "layer.borderColor = .white", "NSColor.black.withAlphaComponent(0.2)", "a.shadowColor = .black; a.backgroundColor = .black",
        "Color.init(red: 1, green: 0, blue: 0)", "let c: Color = .init(red: 1, green: 0, blue: 0)", "let c: NSColor = .init(white: 0.5, alpha: 1)", "x.fill(.init(red: 0.1, green: 0.2, blue: 0.3))", "x.fill(.init(.sRGB, red: 0.1, green: 0.2, blue: 0.3))",
        "let c: CGColor = .init(gray: 0, alpha: 1)", "let c: NSColor = .init(hue: 0, saturation: 0, brightness: 0, alpha: 1)",
        #"Text("\(a ? "https://x" : "b")").foregroundStyle(.secondary)"#, #"Text("\(Text("(\(a))").foregroundStyle(.secondary)) //")"#, ##"Text(#"a"\#(b)//"#).foregroundStyle(.secondary)"##,
        "Text(\"\"\"\n    \"//\" .secondary\n    \"\"\").foregroundStyle(.secondary)", "a.split(/\"/); b = .secondary",
        "field.placeholderString = \"查找\"", "field.placeholderString=model.placeholder",
    ]) func 该拦的(_ source: String) { #expect(Self.offences(in: source).count == 1, "\(source)") }

    @Test(arguments: [
        "// NSColor.systemRed，.secondary", "/* Color.red\n .secondary */ let a = 1", "let a = 1   // Color(red: 1, green: 0, blue: 0)", "Text(\"Color.red .secondary\")",
        #"Text("\(a ? "Color.red" : "b") .secondary")"#, ##"Text(#"" .secondary"#)"##, "let a = \"\"\"\n    \"Color.red\" .secondary\n    \"\"\"", ".init(name: a, title: b)", "#selector(show)",
        "ToolButton(kind: .plain)", "layer?.shadowColor = .black", "layer.shadowColor = NSColor.black.cgColor", "image.shadow(color: .black.opacity(0.2), radius: 5, y: 2)",
        "Text(a).foregroundStyle(.quiet).background(.page)", "Color(nsColor: .labelColor)", "NSColor.separatorColor", "Color.accentColor", "view.background(.quaternary)", "NSColor.selectedContentBackgroundColor", "NSColor.unemphasizedSelectedContentBackgroundColor",
        "NSColor.secondarySystemFill", "panel.backgroundColor = .clear", "Color(cgColor: ink.cgColor)", "color.redComponent",
        "field.setPlaceholder(\"查找\")", "field.placeholderString == a", "field.placeholderString==a", "field.placeholderString != a", "field.placeholderAttributedString = a",
    ]) func 不该拦的(_ source: String) { #expect(Self.offences(in: source, isInner: true).isEmpty, "\(source)") }

    @Test func 行号不受注释与字符串影响() {
        #expect(Self.offences(in: "/* 一\n二 */\nlet a = \"//\"; b = .secondary\n\nColor.red") == [Offence(line: 3, text: ".secondary"), Offence(line: 5, text: ".red")])
        #expect(Self.offences(in: "let a = \"\"\"\n  一 \\\n  \\(b)\n  \"\"\"\nColor.red") == [Offence(line: 5, text: ".red")])
    }
    @Test func 全部主题只有应用层看得见() {
        let source = "@_spi(Appearance) import Look"
        #expect(Self.offences(in: source, isInner: true).count == 1 && Self.offences(in: source).isEmpty)
    }

    @Test func 源码里没有写死的颜色() throws {
        let allowed = Self.exceptions.mapValues(\.allowed)
        var wrong: [String] = [], unused = allowed
        for folder in Self.folders {
            let all = FileManager.default.enumerator(at: 界面用词.root.appending(path: folder), includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
            let files = all.filter { $0.pathExtension == "swift" }
            #expect(!files.isEmpty, "\(folder) 里没找到源码")   // 目录写错时不至于空跑
            for file in files {
                let path = file.path().replacingOccurrences(of: 界面用词.root.path(), with: "")
                if Self.skipped.contains(where: path.hasPrefix) { continue }
                let isInner = ["Core/", "Services/", "Plugins/"].contains { path.hasPrefix(Self.sources + $0) }
                for offence in Self.offences(in: try String(contentsOf: file, encoding: .utf8), isInner: isInner) {
                    unused[path]?.remove(offence.text)
                    if allowed[path]?.contains(offence.text) != true { wrong.append("\(path):\(offence.line) \(offence.text)") }
                }
            }
        }
        wrong += unused.flatMap { path, texts in texts.map { "例外表里多余：\(path) \($0)" } }
        #expect(wrong.isEmpty, "\(wrong.sorted().joined(separator: "\n"))")
    }
}
