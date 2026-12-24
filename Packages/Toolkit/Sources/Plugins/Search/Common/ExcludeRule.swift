import Foundation
import Synchronization
import UniformTypeIdentifiers

/// 一条「不查找」规则（FIL-02）。全局只有一份，独立索引与系统搜索都照它。
public enum ExcludeRule: Codable, Hashable, Sendable {
    /// 名称以点开头或带隐藏标志的目录。
    case hidden
    /// 应用这类包的内部。包本身照样列出。
    case packages
    /// 目录名，不分大小写。
    case name(String)
    /// 文件后缀，不带点。
    case suffix(String)
    /// 某个目录，绝对路径。
    case path(String)

    public static let folderNames: [ExcludeRule] = [.name(".git"), .name("node_modules"), .name(".build")]
    public static let defaults: [ExcludeRule] = [.hidden] + folderNames + [.packages]

    /// 输入框里写的：`*.` 开头是后缀，含斜杠是目录路径，其余是目录名。路径不完整、没有内容返回 nil。
    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("*.") {
            let suffix = text.dropFirst(2)
            if suffix.isEmpty || suffix.contains(where: { "*/".contains($0) }) { return nil }
            self = .suffix(suffix.lowercased())
        } else if text.dropLast(text.reversed().prefix { $0 == "/" }.count).contains("/") {
            let full = text.hasPrefix("~/") ? URL.homeDirectory.path + text.dropFirst() : text
            guard full.hasPrefix("/") else { return nil }
            self = .path("/" + full.split(separator: "/").joined(separator: "/"))
        } else {
            let name = text.filter { $0 != "/" }
            if name.isEmpty || name == "~" || name.contains("*") { return nil }
            self = .name(name)
        }
    }
    public var title: String {
        switch self {
        case .hidden: "隐藏文件夹"
        case .packages: "应用包内部"
        case .name(let name): name
        case .suffix(let suffix): "*.\(suffix)"
        case .path(let path): path.hasPrefix(URL.homeDirectory.path + "/") ? "~" + path.dropFirst(URL.homeDirectory.path.count) : path
        }
    }
}

/// 一组规则的判断。扫描时逐项问 `verdict`，拿到完整路径时问 `allows`，两边因此不会各说各话。
public struct ExcludeFilter: Sendable {
    public struct Verdict: Sendable, Equatable {
        /// 这一项自己列不列出来。
        public var isListed: Bool
        /// 要不要往里走。文件总是假。
        public var isEntered: Bool
        static let blocked = Verdict(isListed: false, isEntered: false)
    }
    private let skipsHidden, skipsPackages: Bool
    private let names, paths: Set<String>, suffixes: [String]
    public init(_ rules: [ExcludeRule]) {
        skipsHidden = rules.contains(.hidden); skipsPackages = rules.contains(.packages)
        names = Set(rules.compactMap { if case .name(let name) = $0 { name.lowercased() } else { nil } })
        paths = Set(rules.compactMap { if case .path(let path) = $0 { path.lowercased() } else { nil } })
        suffixes = rules.compactMap { if case .suffix(let suffix) = $0 { ".\(suffix.lowercased())" } else { nil } }
    }

    /// - Parameter isHidden: 带不带隐藏标志，用到才问。点开头的不必看。
    public func verdict(_ name: String, at path: String, isFolder: Bool, isHidden: @autoclosure () -> Bool) -> Verdict {
        let lower = name.lowercased()
        guard isFolder else { return Verdict(isListed: !suffixes.contains(where: lower.hasSuffix), isEntered: false) }
        if names.contains(lower) || !paths.isEmpty && paths.contains(path.lowercased()) || skipsHidden && (lower.hasPrefix(".") || isHidden()) { return .blocked }
        guard Packages.contains(name) else { return Verdict(isListed: true, isEntered: true) }
        // 应用由应用来源列出，文件来源从不列它（APP-01）。
        return Verdict(isListed: !lower.hasSuffix(".app") && !suffixes.contains(where: lower.hasSuffix), isEntered: !skipsPackages)
    }
    /// 从 `base` 往下逐段看。`base` 是用户自己选的目录，它本身和它的上级不受规则约束。
    /// - Parameter isHidden: 参数是目录的路径。
    public func allows(_ path: String, under base: String, isFolder: Bool, isHidden: (String) -> Bool) -> Bool {
        guard path != base else { return true }
        let start = base == "/" ? "" : base
        guard path.hasPrefix(start + "/") else { return false }
        let parts = path.dropFirst(start.count + 1).split(separator: "/").map(String.init)
        var current = start
        for (index, part) in parts.enumerated() {
            current += "/\(part)"
            let isLast = index == parts.count - 1, verdict = verdict(part, at: current, isFolder: !isLast || isFolder, isHidden: isHidden(current))
            guard isLast ? verdict.isListed : verdict.isEntered else { return false }
        }
        return true
    }
}

/// 按后缀认「看起来像一个文件的目录」。不看盘：查到的路径里每一段都要问。
public enum Packages {
    private static let known = Mutex<[String: Bool]>([:])
    public static func contains(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        let suffix = name[name.index(after: dot)...].lowercased()
        if let answer = known.withLock({ $0[suffix] }) { return answer }
        let answer = UTType(filenameExtension: suffix, conformingTo: .directory)?.conforms(to: .package) ?? false
        known.withLock { $0[suffix] = answer }
        return answer
    }
}
