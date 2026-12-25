import Foundation
import SearchCommon

/// 内置规则写给人看的样子，照 `specs/search-navigation/rules.md` 的说法。
enum CacheRuleText {
    /// 界面上的组名照画板；规则表里那一组叫「Flutter 与 Dart」。
    static func title(_ group: CacheRule.Group) -> String { group == .dart ? "Flutter" : group.title }

    /// 这一组认哪些名称、要什么标志，一种情形一行。
    static func lines(_ group: CacheRule.Group) -> [String] {
        CacheRule.all.filter { $0.group == group }.flatMap { rule in
            rule.cases.map { item in
                var line = item.matches.map(text).joined(separator: "、")
                if item.isCaseSensitive { line += "（分大小写）" }
                if !item.except.isEmpty { line += "，不含 " + item.except.map(text).joined(separator: "、") + " 自己" }
                if rule.keepsTopFiles { line += "，第一层的文件照收" }
                return item.signs.isEmpty ? line : line + "：" + text(item.signs)
            }
        }
    }
    /// 折行只在顿号后面断：点开头的名称前面系统不肯断，连字符与斜杠后面却会断，名称因此被拆成两半。
    static func wrapping(_ line: String) -> String {
        line.replacing("、", with: "、\u{200B}").replacing("-", with: "-\u{2060}").replacing("/", with: "/\u{2060}")
    }
    private static func text(_ match: Case.Match) -> String {
        switch match {
        case .any: "任意名称"
        case .name(let name): name
        case .prefix(let start): start + "*"
        case .suffix(let end): "*" + end
        case .nested(let parent, let name): "\(parent)/\(name)"
        case .home(let path): "~/" + path
        }
    }
    /// 任一成立就算。只有一处不同的并成一句，不然同一个文件名要念好几遍。
    private static func text(_ signs: [Sign]) -> String {
        func choices(_ list: [[String]]) -> [String] { list.map { $0.joined(separator: " 和 ") }.reduce(into: []) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } } }
        let beside = choices(signs.map(\.beside)), inside = choices(signs.map { $0.inside + ($0.tag.map { [$0.file] } ?? []) })
        let isAlike = Set(signs.map(\.beside)).count == 1 || Set(signs.map { $0.inside }).count == 1
        guard isAlike, let first = signs.first else { return signs.map { text([$0]) }.joined(separator: "，或") }
        var parts: [String] = []
        if !beside.isEmpty { parts.append("旁边有 " + either(beside)) }
        if !inside.isEmpty { parts.append("里面有 " + either(inside)) }
        if !first.insideAbsent.isEmpty { parts.append("没有 " + first.insideAbsent.joined(separator: "、")) }
        return parts.joined(separator: "，且")
    }
    private static func either(_ list: [String]) -> String { list.count < 2 ? list.joined() : list.dropLast().joined(separator: "、") + " 或 " + list.last! }

    /// 用户自己的「不查找」里有没有与这一组同名的。
    static func isBlocked(_ group: CacheRule.Group, by rules: [ExcludeRule]) -> Bool {
        let matches = CacheRule.all.filter { $0.group == group }.flatMap(\.cases).flatMap(\.matches), home = URL.homeDirectory.path.lowercased()
        return rules.contains { rule in
            switch rule {
            case .name(let name): matches.contains { blocks(name.lowercased(), $0) }
            // 固定位置能直接写成路径，写它的上级也一样挡着。
            case .path(let path): matches.contains { if case .home(let place) = $0 { "\(home)/\(place.lowercased())/".hasPrefix(path.lowercased() + "/") } else { false } }
            case .hidden, .packages, .suffix: false
            }
        }
    }
    private static func blocks(_ name: String, _ match: Case.Match) -> Bool {
        switch match {
        case .any: false
        case .name(let text): name == text.lowercased()
        case .prefix(let text): name.hasPrefix(text.lowercased())
        case .suffix(let text): name.hasSuffix(text.lowercased())
        case .nested(let parent, let text): name == parent.lowercased() || name == text.lowercased()
        case .home(let path): path.lowercased().split(separator: "/").contains { $0 == name }
        }
    }
}
