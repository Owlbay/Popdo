import Contracts
import Foundation
import Synchronization
import UniformTypeIdentifiers
import Words

/// 一次文件查询要满足的条件（FIL-03）。界面上的标签与输入框里剩下的文字合在一起就是它。
public struct FileQuery: Sendable, Equatable {
    /// 限定到的那个确切目录。
    public struct Place: Sendable, Hashable {
        /// 属于哪个已添加的目录；nil 时 `path` 是绝对路径。
        public var root: UUID?
        /// 有 `root` 时相对它，不带开头的斜杠，空的就是它自己。
        public var path: String
        public init(root: UUID?, path: String) { self.root = root; self.path = path }
    }
    /// 都要命中名称或拼音。照用户写的原样，拿去比之前过一遍 `needle`。
    public var words: [String]
    /// `words` 里哪些是引号里的整句：只比名称，不看拼音。
    public var phrases: Set<String>
    /// 上级目录的线索，从外到里，不必相邻。同样是原样。
    public var folders: [String]
    /// 命中任一个即可。已折叠，不带点。
    public var extensions: [String]
    /// 种类、日期同样命中任一个即可；大小要都满足，两个合起来是一段范围。
    public var types: [FileType], periods: [FilePeriod], sizes: [FileSize]
    /// 名称字面不能含有，不看拼音。原样。
    public var excluded: [String]
    public var place: Place?
    /// 有确切位置时，没拆开的整串。这一层里名称与它完全相同的，不受排除词与筛选影响：与第一个相同的是第 0 级，与第二个相同的是第 1 级，别的都排在它们后面。
    /// 第二个只在提走过筛选时才有，是剩在输入框里的那一段。
    public var literals: [String]
    /// 只要文件夹，或只要文件；nil 是两类都要，各有各的条数。
    public var category: SearchCategory?
    /// 只找目录：还没写文件名，或正在选目录。
    public var onlyFolders: Bool {
        get { category == .folders }
        set { if newValue { category = .folders } else if onlyFolders { category = nil } }
    }
    public init(words: [String] = [], folders: [String] = [], extensions: [String] = [], excluded: [String] = [], place: Place? = nil, onlyFolders: Bool = false,
                phrases: Set<String> = [], types: [FileType] = [], periods: [FilePeriod] = [], sizes: [FileSize] = [], literals: [String] = [], category: SearchCategory? = nil) {
        self.words = words; self.folders = folders; self.extensions = extensions; self.excluded = excluded; self.place = place
        self.phrases = phrases; self.types = types; self.periods = periods; self.sizes = sizes; self.literals = literals
        self.category = onlyFolders ? .folders : category
    }
    /// 只影响按名称搜索，正文命中的日志照样列出。两路都在截取前 200 项以前应用，不从索引删除，明确指定后缀时仍能找到。
    fileprivate var omitted: Set<String> = []
    public mutating func hideGeneratedFiles() {
        guard !words.isEmpty, !onlyFolders, folders.isEmpty, extensions.isEmpty, types.isEmpty, place == nil else { return }
        omitted = ["log", "tmp", "temp", "part", "crdownload", "swp", "o", "pcm", "swiftmodule", "swiftdoc", "swiftsourceinfo", "swiftdeps", "pyc", "class"]
        for word in words {
            let text = needle(word)
            if let dot = text.lastIndex(of: ".") { omitted.remove(String(text[text.index(after: dot)...])) }
            else { omitted.remove(text) }
        }
    }
    /// 同样的条件，不隐藏那些文件：用户固定的、从这里打开过的照样要找得到。
    public var showingGenerated: FileQuery { var query = self; query.omitted = []; return query }

    /// 有没有后缀、种类、日期、大小。
    public var hasFilters: Bool { !extensions.isEmpty || !types.isEmpty || !periods.isEmpty || !sizes.isEmpty }
    /// 有没有能拿去找的条件。只写了排除词不算：那等于列出全部文件。
    public var isSearchable: Bool { !words.isEmpty || hasFilters || !folders.isEmpty || place != nil }
    /// 只写了条件、没写要找的字：最近改的在前，不管常不常用。只有上级线索不算；在文件夹里的照那里自己的次序。
    public var isByTime: Bool { place == nil && words.isEmpty && hasFilters }
    /// 上面那种次序：改得晚的在前，不知道时间的最后；同时改的再比名称，短的在前。索引挑名额、几路合并、最后列出都用它。分不出先后的是 nil。
    public static func isNewer(_ a: Date?, than b: Date?, names: @autoclosure () -> (String, String)) -> Bool? {
        if a != b { return (a ?? .distantPast) > (b ?? .distantPast) }
        let (s, t) = names()
        return s.count != t.count ? s.count < t.count : s == t ? nil : s < t
    }
    /// 没有任何限定，只有词。
    public var isPlain: Bool { folders.isEmpty && !hasFilters && excluded.isEmpty && place == nil }
    /// `words`、`excluded` 里的一个拿去比名称时的写法。引号里两头的空格也算数，`Names.fold` 会把它去掉，所以垫一下。里面有斜杠的，名称也要先过一遍 `slashed`。
    public func needle(_ word: String) -> String {
        let fold = phrases.contains(word) ? String(Names.fold("|\(word)|").dropFirst().dropLast()) : Names.fold(word)
        return fold.contains("/") ? Self.slashed(fold) : fold
    }
    /// 访达里名称的「/」在磁盘上存成「:」，全角的「／」折叠后才是「/」。要找的字里有斜杠时两边都这样换，两种都对得上。
    static func slashed(_ fold: String) -> String { fold.replacingOccurrences(of: ":", with: "/") }
    /// 名称里含哪一种写法都算：「截图」与「截屏」是一回事（决策 16），只这一对。头一个是原字；没写这两个词的只有它。
    public static func spellings(_ word: String) -> [String] {
        guard word.contains("截图") || word.contains("截屏") else { return [word] }   // 不译：认用户打的字
        return [word, word.components(separatedBy: "截图").map { $0.replacingOccurrences(of: "截屏", with: "截图") }.joined(separator: "截屏")]   // 不译：认用户打的字
    }
    /// 看起来像一个文件的文件夹归文件。
    public static func category(of name: String, _ kind: FileHit.Kind) -> SearchCategory { kind == .folder && !Packages.contains(name) ? .folders : .files }
}

// MARK: 筛选

/// 文件的种类。先照系统登记的文件类型认，系统归不进任何一类的后缀再查 `extras`。
public enum FileType: String, Sendable, CaseIterable {
    case image, movie, audio, document, archive, code
    public var title: String { switch self { case .image: tr("图片"); case .movie: tr("影片"); case .audio: tr("音频"); case .document: tr("文稿"); case .archive: tr("压缩包"); case .code: tr("代码") } }
    /// 属于这一类的系统类型，下级的也算。系统搜索拿它当条件，只会多给，多的由 `FileMatcher` 去掉。
    public var identifiers: [String] { roots + (Self.extraIdentifiers[self] ?? []) }
    /// 只有系统自己分好的，认种类时用。
    private var roots: [String] {
        switch self {
        case .image: ["public.image"]
        case .movie: ["public.movie"]
        case .audio: ["public.audio"]
        case .document: ["public.composite-content", "public.presentation", "public.spreadsheet", "public.text"]
        case .archive: ["public.archive"]
        // 末一个：`.ts` 在系统里先算影片。
        case .code: Self.sources + Self.configurations + ["public.mpeg-2-transport-stream"]
        }
    }
    private static let sources = ["public.source-code", "public.script"]
    private static let configurations = ["public.json", "public.yaml", "public.toml", "public.xml", "com.apple.property-list", "com.microsoft.ini", "public.html", "public.css",
                                         "com.apple.xcode.strings-text", "com.apple.xcode.configsettings", "public.patch-file"]

    init?(written text: String) {
        guard let type = Self(rawValue: text) ?? Self.spoken[text] else { return nil }
        self = type
    }
    /// 界面上的写法与日常的叫法。中文、英文都认，与界面是什么语言无关，所以不从翻译表里取。
    private static let spoken: [String: FileType] = [
        "图片": .image, "照片": .image, "图像": .image, "images": .image, "photo": .image, "photos": .image, "picture": .image, "pictures": .image,   // 不译：认用户打的字
        "影片": .movie, "视频": .movie, "录像": .movie, "movies": .movie, "video": .movie, "videos": .movie,   // 不译：认用户打的字
        "音频": .audio, "音乐": .audio, "录音": .audio, "music": .audio, "recording": .audio, "recordings": .audio,   // 不译：认用户打的字
        "文稿": .document, "文档": .document, "documents": .document, "doc": .document, "docs": .document,   // 不译：认用户打的字
        "压缩包": .archive, "压缩文件": .archive, "archives": .archive,   // 不译：认用户打的字
        "代码": .code, "源码": .code, "source": .code,   // 不译：认用户打的字
    ]
    private struct Suffix: Hashable { var text: String, isFolder: Bool }
    private static let known = Mutex<[Suffix: FileType?]>([:])
    /// 只看名称，不读文件。文件夹与链接不属于任何一类，照片图库这类包照它的类型。
    public static func of(_ name: String, _ kind: FileHit.Kind) -> FileType? {
        guard kind != .link, let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let suffix = Suffix(text: name[name.index(after: dot)...].lowercased(), isFolder: kind == .folder)
        if let answer = known.withLock({ $0[suffix] }) { return answer }
        let answer = look(suffix)
        known.withLock { $0[suffix] = .some(answer) }
        return answer
    }
    private static func look(_ suffix: Suffix) -> FileType? { registered(suffix) ?? (suffix.isFolder ? nil : listed[suffix.text]) }
    private static func registered(_ suffix: Suffix) -> FileType? {
        guard !suffix.text.isEmpty, let type = UTType(filenameExtension: suffix.text, conformingTo: suffix.isFolder ? .directory : .data), type.isDeclared, !suffix.isFolder || type.conforms(to: .package) else { return nil }
        func conforms(_ type: UTType, _ identifiers: [String]) -> Bool { identifiers.contains { UTType($0).map(type.conforms) ?? false } }
        // 一个后缀可以登记成几种东西。有一种是源码就算代码：`.ts` 登记过 TypeScript，在开发者的电脑里几乎不会是影片。
        if UTType.types(tag: suffix.text, tagClass: .filenameExtension, conformingTo: nil).contains(where: { conforms($0, sources) }) { return .code }
        // 有先后：SVG 也是 XML，新版 Word 文稿也是压缩包，网页也是文字。
        return [FileType.image, .movie, .audio, .code, .document, .archive].first { conforms(type, $0.roots) }
    }
}

/// 什么时候改的。标签里存的就是 `rawValue`，认之前会折叠，所以一律小写。
public enum FilePeriod: String, Sendable, CaseIterable {
    case today, yesterday, dayBefore = "daybefore", sevenDays = "7d", week, lastWeek = "lastweek", month, year
    public var title: String {
        switch self {
        case .today: tr("今天"); case .yesterday: tr("昨天"); case .dayBefore: tr("前天"); case .sevenDays: tr("最近 7 天")
        case .week: tr("本周"); case .lastWeek: tr("上周"); case .month: tr("本月"); case .year: tr("今年")
        }
    }
    init?(written text: String) {
        guard let period = Self(rawValue: text) ?? Self.spoken[text] else { return nil }
        self = period
    }
    /// 界面上的写法，同 `FileType.spoken`。空格是分词用的，「最近 7 天」要连着写。
    private static let spoken: [String: FilePeriod] = [
        "今天": .today, "昨天": .yesterday, "前天": .dayBefore, "daybeforeyesterday": .dayBefore, "2daysago": .dayBefore,   // 不译：认用户打的字
        "最近7天": .sevenDays, "7天": .sevenDays, "last7days": .sevenDays, "7days": .sevenDays,   // 不译：认用户打的字
        "本周": .week, "thisweek": .week, "上周": .lastWeek, "本月": .month, "thismonth": .month, "今年": .year, "thisyear": .year,   // 不译：认用户打的字
    ]
    /// 一周从哪天起、一天从几点起，都照用户的日历与时区。
    public func range(_ now: Date = .now, _ calendar: Calendar = .current) -> Range<Date> {
        let (unit, back): (Calendar.Component, Int) = switch self {
        case .today: (.day, 0); case .yesterday: (.day, 1); case .dayBefore: (.day, 2); case .sevenDays: (.day, 6)
        case .week: (.weekOfYear, 0); case .lastWeek: (.weekOfYear, 1); case .month: (.month, 0); case .year: (.year, 0)
        }
        guard let day = calendar.date(byAdding: unit, value: -back, to: now), let found = calendar.dateInterval(of: unit, for: day) else { return now..<now }
        return found.start..<(self == .sevenDays ? now : found.end)
    }
}

/// 多大。十进制，与访达一致；文件夹没有大小。
public struct FileSize: Sendable, Hashable {
    /// 两个字的在前：认的时候从头比。
    public enum Relation: String, Sendable, CaseIterable { case atLeast = ">=", atMost = "<=", more = ">", less = "<" }
    public var relation: Relation, bytes: Int64
    public init(_ relation: Relation, _ bytes: Int64) { self.relation = relation; self.bytes = bytes }
    /// `>100mb`。没写比较号、没写单位的都算没写完整。
    init?(written text: String) {
        guard let relation = Relation.allCases.first(where: { text.hasPrefix($0.rawValue) }) else { return nil }
        let rest = text.dropFirst(relation.rawValue.count), number = rest.prefix { "0123456789.".contains($0) }
        guard let unit = ["b": 1, "kb": 1e3, "mb": 1e6, "gb": 1e9, "tb": 1e12][rest.dropFirst(number.count)], number.first != ".", number.last != ".", let count = Double(number) else { return nil }
        let bytes = (count * unit).rounded()
        guard bytes < 9e18 else { return nil }
        self.init(relation, Int64(bytes))
    }
    public func accepts(_ size: Int64) -> Bool { switch relation { case .atLeast: size >= bytes; case .atMost: size <= bytes; case .more: size > bytes; case .less: size < bytes } }
    var title: String { relation.rawValue + Words.size(bytes) }
}

// MARK: 语法

extension FileQuery {
    /// 纯函数，不看磁盘。空格分开的词取交集；最后一个斜杠前的是目录线索，后面的照常认；`-草稿` 排除；引号里的是一整句；整串以 `/`、`~/` 开头的是路径。
    public static func parse(_ text: String) -> FileQuery { FileQuery(text, [], nil) }
    public init(_ request: SearchRequest) {
        // 要几类的，文件夹与文件里只有一类在内时等于只看那一类。
        let own = request.scope?.intersection([.folders, .files])
        self.init(request.text, request.tokens, request.category ?? (own?.count == 1 ? own?.first : nil))
    }
    private init(_ text: String, _ tokens: [SearchToken], _ category: SearchCategory?) {
        self.init(category: category == .folders || category == .files ? category : nil)
        // 先照提标签那样提一遍，提没提过因此总是同一个查询。
        let lifted = Self.lift(text, at: tokens.last { if case .place? = FileToken($0) { true } else { false } }) ?? ([], text), all = tokens + lifted.tokens
        for token in all { if let condition = FileToken(token) { add(condition) } }
        for term in Self.terms(lifted.rest) {
            if term.isOpen { words += term.quoted.split(whereSeparator: \.isWhitespace).map(String.init) }
            if let phrase = term.phrase { words.append(phrase); phrases.insert(phrase) }
            if term.text.isEmpty { continue }
            if let conditions = Self.conditions(term.text) { conditions.forEach { add($0) } }
            else if let word = Self.exclusion(term.text) { excluded.append(word) }
            else { words.append(term.text) }
        }
        guard let here = all.last(where: { if case .place? = FileToken($0) { true } else { false } }) else { return }
        let whole = Self.restored(lifted.rest, all, at: here)
        literals = (whole == lifted.rest ? [whole] : [whole, lifted.rest]).filter { !$0.isEmpty }
    }
    private mutating func add(_ condition: FileToken) {
        switch condition {
        case .folder(let name): folders.append(name)
        case .suffix(let suffix): extensions.append(suffix)
        case .type(let type): types.append(type)
        case .modified(let period): periods.append(period)
        case .size(let size): sizes.append(size)
        case .place(let place): self.place = place
        case .choosing, .only: break
        }
    }

    /// 已经写完整的条件提成标签：斜杠打出来了的每一段目录，后面跟了空白的筛选。`-草稿` 与引号里的留在文字里。没有可提的返回 nil。
    /// - Parameter place: 现在所在的文件夹。在里面时斜杠是往下走，答的是新位置；只吃掉斜杠、位置没变的，把它原样放回来。
    public static func lift(_ text: String, at place: SearchToken? = nil) -> (tokens: [SearchToken], rest: String)? {
        let folder: String? = if case .place(let place)? = place.flatMap(FileToken.init), place.root == nil { place.path } else { nil }
        var tokens: [SearchToken] = [], rest = "", written = text
        let found = locate(text, at: folder), isInside = found != nil || folder != nil
        var here = place
        if let found {
            here = found.folder == folder ? place! : FileToken.place(Place(root: nil, path: found.folder)).token
            tokens.append(here!)
            written = found.rest
        }
        for term in terms(written) {
            if !isInside, term.text.isEmpty, term.quoted.isEmpty { continue }
            let (folders, last) = isInside ? ([], term.text) : split(term.text)
            tokens += folders.map { FileToken.folder($0).token }
            if term.quoted.isEmpty, !term.space.isEmpty, let conditions = conditions(last) {
                var lifted = conditions.map(\.token)
                if let here { lifted[0].id += "\0\(here.value)\0\(rest.count)\0\(term.text)\(term.space)" }
                tokens += lifted
            } else if folders.isEmpty { rest += term.text + term.quoted + term.space } else if !last.isEmpty || !term.quoted.isEmpty { rest += last + term.quoted + term.space }
        }
        return tokens.isEmpty ? nil : (tokens, rest)
    }
    /// 名称里也会有「大小:>1mb 」这样的字，在文件夹里打到一半就被提走了。提的时候在编号后面记着是在哪个文件夹、哪个位置、什么字，这里放回去，才比得出完全相同的名称。
    private static func restored(_ text: String, _ tokens: [SearchToken], at place: SearchToken) -> String {
        tokens.reversed().reduce(text) { text, token in
            let parts = token.id.split(separator: "\0", omittingEmptySubsequences: false)
            guard parts.count == 4, parts[1] == place.value, let offset = Int(parts[2]), let index = text.index(text.startIndex, offsetBy: offset, limitedBy: text.endIndex) else { return text }
            return "\(text[..<index])\(parts[3])\(text[index...])"
        }
    }

    /// 整串是在写位置：到了哪个文件夹，斜杠后面还剩什么。以 `/`、`~/` 开头的是绝对路径；已经在文件夹里的，其余的都是往下走，单独的斜杠吃掉。
    private static func locate(_ text: String, at place: String?) -> (folder: String, rest: String)? {
        let isHome = text.hasPrefix("~/"), isAbsolute = isHome || text.hasPrefix("/") && (place == nil || text.contains { $0 != "/" && !$0.isWhitespace })
        guard let base = isHome ? URL.homeDirectory.path : isAbsolute ? "/" : place, let slash = lastSlash(text) else { return nil }
        let folder = text[..<slash].dropFirst(isHome ? 1 : 0).split(separator: "/").reduce(base == "/" ? "" : base) { "\($0)/\($1)" }
        return (folder.isEmpty ? "/" : folder, String(text[text.index(after: slash)...]))
    }
    /// 最后一个算数的斜杠。引号里的不算；引号还没写完时，后面的都不算。
    private static func lastSlash(_ text: String) -> String.Index? {
        var found: String.Index?, rest = text[...], isStart = true
        while let character = rest.first {
            if isStart, let quote = Quote(rest) {
                guard quote.isClosed else { return found }
                rest = rest[quote.text.endIndex...]
                continue
            }
            if character == "/" { found = rest.startIndex }
            isStart = character == "/" || character.isWhitespace
            rest.removeFirst()
        }
        return found
    }

    /// 一段引号，写在词的开头才算。中文输入法打出来的弯引号也认。
    private struct Quote {
        /// 连同引号；没写完时是后面的全部。
        var text: Substring, isClosed: Bool
        var phrase: String? { isClosed ? String(text.dropFirst().dropLast()) : nil }
        /// 不是引号开头，或引号里什么都没有的，是 nil。只由同一种引号收尾，里面的另一种是普通字；弯引号不分左右，输入法会打反。
        init?(_ rest: Substring) {
            guard let first = rest.first, let own = ["\"", "＂", "“”"].first(where: { $0.contains(first) }) else { return nil }   // 不译：认用户打的字
            guard let end = rest.dropFirst().firstIndex(where: own.contains) else { text = rest; isClosed = false; return }
            if rest[..<end].dropFirst().allSatisfy(\.isWhitespace) { return nil }
            text = rest[...end]; isClosed = true
        }
    }
    /// 一个词。引号里的一句算一个词，前面可以带着目录线索。
    private struct Term {
        var text = "", quoted = "", phrase: String?, isOpen = false
        /// 后面的空白。
        var space = ""
    }
    private static func terms(_ text: String) -> [Term] {
        var found: [Term] = [], rest = text[...]
        while let character = rest.first {
            if character.isWhitespace {
                if found.isEmpty { found.append(Term()) }   // 开头的空白也留着，名称可能就是这样
                found[found.count - 1].space.append(character); rest.removeFirst()
                continue
            }
            if found.last.map({ !$0.space.isEmpty || !$0.quoted.isEmpty }) ?? true { found.append(Term()) }
            let last = found.count - 1, before = found[last].text
            if before.isEmpty || "/／".contains(before.last!) && exclusion(before) == nil && !before.contains("://"), let quote = Quote(rest) {   // 不译：认用户打的字
                found[last].quoted = String(quote.text); found[last].phrase = quote.phrase; found[last].isOpen = !quote.isClosed
                rest = rest[quote.text.endIndex...]
                continue
            }
            found[last].text.append(character); rest.removeFirst()
        }
        return found
    }
    /// 斜杠前面的几段与最后一段。排除词里的斜杠不算路径；网址原样当文字。
    private static func split(_ term: String) -> (folders: [String], last: String) {
        if exclusion(term) != nil || term.contains("://") { return ([], term) }
        var parts = term.split(omittingEmptySubsequences: false) { $0 == "/" || $0 == "／" }.map(String.init)   // 不译：认用户打的字
        guard parts.count > 1 else { return ([], term) }
        let last = parts.removeLast()
        return (parts.filter { !$0.isEmpty && $0 != "~" }, last)
    }
    /// 一个写完整的筛选，并列的后缀各算一个。没写完整、值读不懂的是 nil，照普通文字处理。折叠过再认，全角的冒号、逗号、比较号也算。
    fileprivate static func conditions(_ term: String) -> [FileToken]? {
        let folded = Names.fold(term)
        if folded.hasPrefix("*.") { return suffixes(folded) }
        guard let colon = folded.firstIndex(of: ":") else { return nil }
        let value = String(folded[folded.index(after: colon)...])
        return switch folded[..<colon] {
        case "ext": suffixes(value)
        case "种类", "kind":   // 不译：认用户打的字
            FileType(written: value).map { [.type($0)] }
        case "改于", "dm":   // 不译：认用户打的字
            FilePeriod(written: value).map { [.modified($0)] }
        case "大小", "size":   // 不译：认用户打的字
            FileSize(written: value).map { [.size($0)] }
        default: nil
        }
    }
    private static func suffixes(_ text: String) -> [FileToken]? {
        let all = text.split(separator: ",", omittingEmptySubsequences: false).map { part in String(part.dropFirst(part.hasPrefix("*.") ? 1 : 0).drop { $0 == "." }) }
        return all.contains { $0.isEmpty || $0.contains("*") } ? nil : all.map(FileToken.suffix)
    }
    private static func exclusion(_ term: String) -> String? {
        guard Names.fold(String(term.prefix(1))) == "-", term.count > 1 else { return nil }
        return String(term.dropFirst())
    }
}

/// 文件来源自己的条件标签。标签的 `value` 只有这里读写。
public enum FileToken: Equatable, Sendable {
    public static let source = "files"
    case folder(String)
    case suffix(String)
    case type(FileType)
    case modified(FilePeriod)
    case size(FileSize)
    case place(FileQuery.Place)
    /// 「换个目录…」之后等着选目录；带着原来的文字，选定后放回去。
    case choosing(text: String)
    /// 只看用户点名的这一个，绝对路径。不是位置，也不是筛选；逐字打路径得不到它。
    case only(path: String)

    public init?(_ token: SearchToken) {
        guard token.source == Self.source, let colon = token.value.firstIndex(of: ":") else { return nil }
        let value = String(token.value[token.value.index(after: colon)...])
        switch token.value[..<colon] {
        case "dir": self = .folder(value)
        case "ext": self = .suffix(value)
        case "pick": self = .choosing(text: value)
        case "only":
            guard value.hasPrefix("/") else { return nil }
            self = .only(path: value)
        case "at":
            if value.hasPrefix("/") { self = .place(FileQuery.Place(root: nil, path: value)); return }
            let parts = value.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            guard let root = UUID(uuidString: String(parts[0])) else { return nil }
            self = .place(FileQuery.Place(root: root, path: parts.count > 1 ? String(parts[1]) : ""))
        default:
            guard let condition = FileQuery.conditions(token.value)?.first else { return nil }
            self = condition
        }
    }
    /// 后缀、种类、日期、大小：进了文件夹还留着的。
    public var isFilter: Bool { switch self { case .suffix, .type, .modified, .size: true; case .folder, .place, .choosing, .only: false } }
    /// - Parameter title: 只有确切目录用得上，不给就写目录名。绝对路径的带着从最外层到上一级的各段。
    public func token(title: String? = nil) -> SearchToken {
        // 同一个名称可以出现两次（合同/合同/），所以编号另给。
        func make(_ name: String, _ value: String, symbol: String = "", trail: [SearchToken]? = nil) -> SearchToken {
            SearchToken(id: UUID().uuidString, source: Self.source, title: name, symbol: symbol, value: value, trail: trail, isFilter: isFilter)
        }
        switch self {
        case .folder(let name): return make(name, "dir:\(name)", symbol: "folder")
        case .suffix(let suffix): return make(suffix.uppercased(), "ext:\(suffix)")
        case .type(let type): return make(type.title, "kind:\(type.rawValue)")
        case .modified(let period): return make(period.title, "dm:\(period.rawValue)")
        case .size(let size): return make(size.title, "size:\(size.relation.rawValue)\(size.bytes)b")
        case .choosing(let text): return make(tr("选目录"), "pick:\(text)", symbol: "folder")
        case .only(let path): return make((path as NSString).lastPathComponent, "only:\(path)", symbol: "doc")
        case .place(let place):
            if let root = place.root { return make(title ?? (place.path as NSString).lastPathComponent, "at:\(root)/\(place.path)", symbol: "folder") }
            var steps = FolderNames.steps(place.path).map { make($0.title, "at:\($0.path)", symbol: "folder") }, last = steps.removeLast()
            last.trail = steps
            if let title { last.title = title }
            return last
        }
    }
    public var token: SearchToken { token() }
}

// MARK: 比对

/// 拿一个名称和它的各级上级目录与 `FileQuery` 比，独立索引与系统搜索共用。折叠与日期的起止只算一次。
public struct FileMatcher: Sendable {
    /// `other` 是换成同义词的写法。
    private let query: FileQuery, words: [(needle: String, isPhrase: Bool, other: String?)], folders, suffixes, excluded: [String]
    /// 改于哪几段时间，任一段都行。
    public let periods: [Range<Date>]
    /// 名称不是 `literals` 里的，级别最好到这里。写着「a -v2.txt」时「a.swift」也算完全相同，不压下去就会排到真正那一个的前面。
    public let best: Int
    public init(_ query: FileQuery, now: Date = .now, calendar: Calendar = .current) {
        self.query = query
        words = query.words.map { word in
            let needle = query.needle(word), isPhrase = query.phrases.contains(word)
            return (needle, isPhrase, isPhrase ? nil : FileQuery.spellings(needle).dropFirst().first)
        }
        folders = query.folders.map(Names.fold)
        suffixes = query.extensions.map { ".\($0)" }; excluded = query.excluded.flatMap { FileQuery.spellings(query.needle($0)) }
        periods = query.periods.map { $0.range(now, calendar) }
        best = query.literals.contains { [$0.trimmingCharacters(in: .whitespaces)] != query.words } ? query.literals.count : 0
    }
    /// 只供这次查询使用。原文前缀的级别比拼音更好，短语只比原文，纯筛选不比名称。
    public func keyForCandidate(_ name: String) -> NameKey {
        let folded = Names.fold(name)
        if words.allSatisfy({ $0.isPhrase || folded.hasPrefix($0.needle) }) {
            return NameKey(fold: folded, py: "", ini: "")
        }
        return Names.key(folded: folded)
    }

    /// 一项合不合全部条件（上级另看），合的话是第几级；4 是只有正文命中。
    /// - Parameter isHere: 就在限定的那个文件夹这一层。
    public func level(_ name: String, _ key: NameKey, _ kind: FileHit.Kind, modified: Date?, size: Int64?, isHere: Bool, inContents: Bool = false) -> Int? {
        guard query.category.map({ $0 == FileQuery.category(of: name, kind) }) ?? true else { return nil }
        if isHere, let level = named(name) { return level }
        guard passes(name, kind, modified: modified, size: size, inContents: inContents) else { return nil }
        // 平时隐藏的日志只因为正文才列出来，名称里也有这个词时照样排在后面。
        if inContents, isOmitted(name, kind) { return accepts(key) ? 4 : nil }
        return level(key).map { max($0, best) } ?? (inContents && accepts(key) ? 4 : nil)
    }
    /// 名称就是用户写的那一整串，一个字不差：是第几个整串，就是第几级。
    public func named(_ name: String) -> Int? { query.literals.firstIndex(of: name) }
    /// 是默认隐藏的临时文件、日志或编译产物。
    private func isOmitted(_ name: String, _ kind: FileHit.Kind) -> Bool {
        guard !query.omitted.isEmpty, kind == .file, let dot = name.lastIndex(of: ".") else { return false }
        return query.omitted.contains(name[name.index(after: dot)...].lowercased())
    }
    /// 只看种类、日期、大小。不知道日期、大小的算不符合。
    /// - Parameter inContents: 是正文对上的。搜报错文字常常就是要找日志，这时不隐藏它。
    public func passes(_ name: String, _ kind: FileHit.Kind, modified: Date?, size: Int64?, inContents: Bool = false) -> Bool {
        if isOmitted(name, kind), !(inContents && name.lowercased().hasSuffix(".log")) { return false }
        if !query.types.isEmpty { guard let type = FileType.of(name, kind), query.types.contains(type) else { return false } }
        if !periods.isEmpty { guard let modified, periods.contains(where: { $0.contains(modified) }) else { return false } }
        if !query.sizes.isEmpty { guard kind == .file, let size, query.sizes.allSatisfy({ $0.accepts(size) }) else { return false } }
        return true
    }
    /// 名称的匹配级别，几个词取最差的一个；没写词时算「包含」。
    public func level(_ key: NameKey) -> Int? {
        guard accepts(key) else { return nil }
        var worst = words.isEmpty ? 3 : 0
        for word in words {
            let fold = Self.written(key, for: word.needle)
            // 换了字才对上的一律算「包含」。
            guard let level = Names.level(NameKey(fold: fold, py: word.isPhrase ? "" : key.py, ini: word.isPhrase ? "" : key.ini), word.needle) ?? word.other.flatMap({ fold.contains($0) ? 3 : nil }) else { return nil }
            worst = max(worst, level)
        }
        return worst
    }
    /// `level` 给出的这一级，是不是靠换成同义词才对上的：几个词里有一个是就算。
    public func isReworded(_ key: NameKey, level: Int) -> Bool {
        level == 3 && words.contains { word in word.other != nil && Names.level(NameKey(fold: Self.written(key, for: word.needle), py: key.py, ini: key.ini), word.needle) == nil }
    }
    /// 只看后缀与排除词。正文命中的名称不必含有要找的词。
    public func accepts(_ key: NameKey) -> Bool {
        (suffixes.isEmpty || suffixes.contains(where: key.fold.hasSuffix)) && !excluded.contains { Self.written(key, for: $0).contains($0) }
    }
    private static func written(_ key: NameKey, for needle: String) -> String { needle.contains("/") ? FileQuery.slashed(key.fold) : key.fold }
    /// - Parameter ancestors: 从外到里的上级目录，每个可以有几种叫法。
    public func accepts(ancestors: [[NameKey]]) -> Bool { hasAllClues(ancestors.reduce(0, clues)) }
    /// 又往里走了一级：已经对上几条线索。逐级扫描的一方按目录记着它，不必每个文件从头比。
    public func clues(_ matched: Int, _ names: [NameKey]) -> Int {
        matched < folders.count && names.contains { Names.level($0, folders[matched]) != nil } ? matched + 1 : matched
    }
    public func hasAllClues(_ matched: Int) -> Bool { matched == folders.count }
}

/// 路径给人看的写法。「添加目录」面板与结果行的副标题要一致。
public enum FolderNames {
    /// 一个文件夹在界面上的写法，和它在各种界面语言里的写法。
    private struct Title {
        var text: String, all: [String]
        /// 中文的写法。
        var chinese: String
        init(_ name: Name) { text = name.text; all = [name.text] + name.others; chinese = Words.language == .zhHans ? name.text : name.others.first ?? name.text }
        init(text: String, all: [String]) { self.text = text; self.all = all; chinese = all.first ?? text }
    }
    /// 家目录里系统自带的几个：磁盘上是英文名，访达里照系统语言显示。不问系统：那要读这些受保护的目录。
    private static let known = [
        "Desktop": Title(name("桌面")), "Documents": Title(name("文稿")), "Downloads": Title(name("下载")), "Movies": Title(name("影片")), "Music": Title(name("音乐")),
        "Pictures": Title(text: tr(key: .init("folder.pictures", defaultValue: "图片", comment: "访达里个人文件夹下的「图片」文件夹")), all: Language.allCases.map {
            Words.text(key: .init("folder.pictures", defaultValue: "图片", comment: "访达里个人文件夹下的「图片」文件夹"), in: #bundle, language: $0)   // 不译：已经按键名取字
        }),
        "Public": Title(name("公共")), "Library": Title(name("资源库")), "Applications": Title(name("应用程序")),
    ]
    private static let user = Title(name("个人")), drive = Title(name("iCloud 云盘"))
    /// 磁盘上的名称对界面上的写法。
    public static let home = known.mapValues(\.text)
    /// 磁盘上的名称对它在各种界面语言里的写法，查找时都认。先算好：扫索引、逐项比时每个文件夹都要问。
    public static let aliases = known.reduce(into: [String: [String]]()) { all, entry in all[entry.key] = entry.value.all.filter { $0 != entry.key } }
    /// 我们给它起过名字的那几个文件夹，别的是 nil。
    private static func own(_ path: String) -> Title? {
        let folder = path as NSString
        return path == URL.homeDirectory.path ? user : path == cloud ? drive : folder.deletingLastPathComponent == URL.homeDirectory.path ? known[folder.lastPathComponent] : nil
    }
    /// 偏好里存着的是当时界面上的写法，换了语言就照现在的写；别的文件夹照存下的写。
    /// - Parameter keepsDiskName: 存的就是磁盘上的名称时不换。
    static func current(_ saved: String, at path: String, keepsDiskName: Bool) -> String {
        guard let own = own(path), own.all.contains(saved) || saved == (path as NSString).lastPathComponent, !keepsDiskName || saved != (path as NSString).lastPathComponent else { return saved }
        return own.text
    }
    /// 除了磁盘上的名称，还能照哪些写法找到它：存下的，和各种界面语言里的。
    public static func others(_ saved: String, at path: String) -> [String] {
        let name = (path as NSString).lastPathComponent
        return ([saved] + (own(path)?.all ?? [])).reduce(into: []) { if $1 != name, !$0.contains($1) { $0.append($1) } }
    }
    /// iCloud 云盘。上面三层在访达里看不到，所以与别的盘一样当最外层。
    public static let cloud = URL.homeDirectory.path + "/Library/Mobile Documents/com~apple~CloudDocs"
    /// 从最外层到它自己，一段一个。iCloud 云盘里从它起，个人目录里从「个人」起，别的盘从盘名起，其余从磁盘根起。
    public static func steps(_ path: String) -> [(path: String, title: String)] {
        let user = URL.homeDirectory.path, isInCloud = path == cloud || path.hasPrefix(cloud + "/"), isInHome = path == user || path.hasPrefix(user + "/"), isOnVolume = path.hasPrefix("/Volumes/") && path.split(separator: "/").count > 1
        var current = isInCloud ? cloud : isInHome ? user : isOnVolume ? "/Volumes" : ""
        var steps = isInCloud ? [(path: cloud, title: drive.text)] : isInHome ? [(path: user, title: self.user.text)] : isOnVolume ? [] : [(path: "/", title: "/")]
        for part in path.dropFirst(current.count).split(separator: "/").map(String.init) {
            steps.append((current + "/" + part, (current == user ? home[part] : nil) ?? part))
            current += "/" + part
        }
        return steps
    }
    /// 它自己给用户看的名称。
    public static func title(of path: String) -> String { steps(path).last?.title ?? path }
    /// 替用户起目录名时存下的：一律存中文的。英文的写法多半就是磁盘上的名称，存了它，换回中文时分不清是不是用户要的（见 `current`）。
    public static func savedTitle(of path: String) -> String { own(path)?.chinese ?? title(of: path) }
    /// 「个人 / 文稿 / 合同」；iCloud 云盘与别的盘从自己的名称写起。
    public static func text(_ path: String) -> String {
        let titles = steps(path).map(\.title)
        return titles.dropFirst(titles.count > 1 && titles[0] == "/" ? 1 : 0).joined(separator: " / ")
    }
}
