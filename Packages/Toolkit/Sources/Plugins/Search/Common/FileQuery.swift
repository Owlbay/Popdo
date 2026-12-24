import Contracts
import Foundation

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
    /// 都要命中名称或拼音。照用户写的原样，比之前先过 `Names.fold`。
    public var words: [String]
    /// 上级目录的线索，从外到里，不必相邻。同样是原样。
    public var folders: [String]
    /// 命中任一个即可。已折叠，不带点。
    public var extensions: [String]
    /// 名称字面不能含有，不看拼音。原样。
    public var excluded: [String]
    public var place: Place?
    /// 只找目录：还没写文件名，或正在选目录。
    public var onlyFolders: Bool
    public init(words: [String] = [], folders: [String] = [], extensions: [String] = [], excluded: [String] = [], place: Place? = nil, onlyFolders: Bool = false) {
        self.words = words; self.folders = folders; self.extensions = extensions; self.excluded = excluded; self.place = place; self.onlyFolders = onlyFolders
    }
    /// 有没有能拿去找的条件。只写了排除词不算：那等于列出全部文件。
    public var isSearchable: Bool { !words.isEmpty || !extensions.isEmpty || !folders.isEmpty || place != nil }
    /// 没有任何限定，只有词。
    public var isPlain: Bool { folders.isEmpty && extensions.isEmpty && excluded.isEmpty && place == nil }
}

// MARK: 语法

extension FileQuery {
    /// 纯函数。空格分开的词取交集；最后一个斜杠前的是目录线索，后面的照常认；`ext:pdf` 限后缀；`-草稿` 排除。
    public static func parse(_ text: String) -> FileQuery {
        var query = FileQuery()
        for term in terms(text) {
            let (folders, last) = split(term.text)
            query.folders += folders
            if last.isEmpty { continue }
            if let suffix = suffix(last) { query.extensions.append(suffix) }
            else if let word = exclusion(last) { query.excluded.append(word) }
            else { query.words.append(last) }
        }
        return query
    }
    public init(_ request: SearchRequest) {
        self = .parse(request.text)
        var clues: [String] = []
        for condition in request.tokens.compactMap(FileToken.init) {
            switch condition {
            case .folder(let name): clues.append(name)
            case .suffix(let suffix): extensions.append(suffix)
            case .place(let place): self.place = place
            case .choosing: break
            }
        }
        folders = clues + folders
    }

    /// 已经写完整的条件提成标签：斜杠打出来了的每一段目录，后面跟了空白的 `ext:pdf`。`-草稿` 留在文字里。没有可提的返回 nil。
    public static func lift(_ text: String) -> (tokens: [SearchToken], rest: String)? {
        var tokens: [SearchToken] = [], rest = ""
        for term in terms(text) {
            let (folders, last) = split(term.text)
            tokens += folders.map { FileToken.folder($0).token }
            if !term.space.isEmpty, let suffix = suffix(last) { tokens.append(FileToken.suffix(suffix).token); continue }
            if folders.isEmpty { rest += term.text + term.space } else if !last.isEmpty { rest += last + term.space }
        }
        return tokens.isEmpty ? nil : (tokens, rest)
    }

    /// 每个词连同它后面的空白。
    private static func terms(_ text: String) -> [(text: String, space: String)] {
        var found: [(text: String, space: String)] = []
        for character in text {
            if character.isWhitespace { if !found.isEmpty { found[found.count - 1].space.append(character) }; continue }
            if found.isEmpty || !found[found.count - 1].space.isEmpty { found.append(("", "")) }
            found[found.count - 1].text.append(character)
        }
        return found
    }
    /// 斜杠前面的几段与最后一段。排除词里的斜杠不算路径；网址原样当文字。
    private static func split(_ term: String) -> (folders: [String], last: String) {
        if exclusion(term) != nil || term.contains("://") { return ([], term) }
        var parts = term.split(omittingEmptySubsequences: false) { $0 == "/" || $0 == "／" }.map(String.init)
        guard parts.count > 1 else { return ([], term) }
        let last = parts.removeLast()
        return (parts.filter { !$0.isEmpty && $0 != "~" }, last)
    }
    /// 折叠过再认，全角的冒号、减号也算。
    private static func suffix(_ term: String) -> String? {
        let folded = Names.fold(term)
        guard folded.hasPrefix("ext:") else { return nil }
        let value = folded.dropFirst(4).drop { $0 == "." }
        return value.isEmpty ? nil : String(value)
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
    case place(FileQuery.Place)
    /// 「换个目录…」之后等着选目录；带着原来的文字，选定后放回去。
    case choosing(text: String)

    public init?(_ token: SearchToken) {
        guard token.source == Self.source, let colon = token.value.firstIndex(of: ":") else { return nil }
        let value = String(token.value[token.value.index(after: colon)...])
        switch token.value[..<colon] {
        case "dir": self = .folder(value)
        case "ext": self = .suffix(value)
        case "pick": self = .choosing(text: value)
        case "at":
            if value.hasPrefix("/") { self = .place(FileQuery.Place(root: nil, path: value)); return }
            let parts = value.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            guard let root = UUID(uuidString: String(parts[0])) else { return nil }
            self = .place(FileQuery.Place(root: root, path: parts.count > 1 ? String(parts[1]) : ""))
        default: return nil
        }
    }
    /// - Parameter title: 只有确切目录要给：根目录写它的显示名，其余写目录名。
    public func token(title: String? = nil) -> SearchToken {
        let (name, symbol, value) = switch self {
        case .folder(let name): (name, "folder", "dir:\(name)")
        case .suffix(let suffix): (suffix.uppercased(), "", "ext:\(suffix)")
        case .place(let place): ((place.path as NSString).lastPathComponent, "folder", "at:" + (place.root.map { "\($0)/" } ?? "") + place.path)
        case .choosing(let text): ("选目录", "folder", "pick:\(text)")
        }
        // 同一个名称可以出现两次（合同/合同/），所以编号另给。
        return SearchToken(id: UUID().uuidString, source: Self.source, title: title ?? name, symbol: symbol, value: value)
    }
    public var token: SearchToken { token() }
}

// MARK: 比对

/// 拿一个名称和它的各级上级目录与 `FileQuery` 比。折叠只做一次。
public struct FileMatcher: Sendable {
    private let words, folders, suffixes, excluded: [String]
    public init(_ query: FileQuery) {
        words = query.words.map(Names.fold); folders = query.folders.map(Names.fold)
        suffixes = query.extensions.map { ".\($0)" }; excluded = query.excluded.map(Names.fold)
    }
    /// 名称的匹配级别，几个词取最差的一个；只写了后缀时算「包含」。
    public func level(_ key: NameKey) -> Int? {
        guard accepts(key) else { return nil }
        var worst = words.isEmpty ? 3 : 0
        for word in words {
            guard let level = Names.level(key, word) else { return nil }
            worst = max(worst, level)
        }
        return worst
    }
    /// 只看后缀与排除词。正文命中的名称不必含有要找的词。
    public func accepts(_ key: NameKey) -> Bool {
        (suffixes.isEmpty || suffixes.contains(where: key.fold.hasSuffix)) && !excluded.contains(where: key.fold.contains)
    }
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
    /// 家目录里系统自带的几个，访达里显示的是中文名。不问系统：那要读这些受保护的目录。
    public static let home = ["Desktop": "桌面", "Documents": "文稿", "Downloads": "下载", "Movies": "影片", "Music": "音乐", "Pictures": "图片",
                              "Public": "公共", "Library": "资源库", "Applications": "应用程序"]
    /// 「个人 / 文稿 / 合同」；别的盘从盘名写起。
    public static func text(_ path: String) -> String {
        let user = URL.homeDirectory.path, isInHome = path == user || path.hasPrefix(user + "/")
        var parts = path.dropFirst(isInHome ? user.count : 0).split(separator: "/").map(String.init)
        if isInHome {
            if let first = parts.first { parts[0] = home[first] ?? first }
            return (["个人"] + parts).joined(separator: " / ")
        }
        if parts.first == "Volumes", parts.count > 1 { parts.removeFirst() }
        return parts.isEmpty ? "/" : parts.joined(separator: " / ")
    }
}
