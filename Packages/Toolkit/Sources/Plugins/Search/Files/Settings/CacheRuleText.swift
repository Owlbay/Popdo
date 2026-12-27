import Foundation
import SearchCommon
import Words

/// 内置规则写给人看的样子，照 `specs/search-navigation/rules.md` 的说法。
enum CacheRuleText {
    /// 界面上的组名照画板；规则表里那一组叫「Flutter 与 Dart」。
    static func title(_ group: CacheRule.Group) -> String { group == .dart ? "Flutter" : group.title }

    /// 这一组认哪些名称、要什么标志，一种情形一行。
    static func lines(_ group: CacheRule.Group) -> [String] {
        CacheRule.all.filter { $0.group == group }.flatMap { rule in
            rule.cases.map { item in
                var line = Words.list(item.matches.map(text))
                if item.isCaseSensitive { line = tr("\(line)（分大小写）") }
                if !item.except.isEmpty { line = tr("\(line)，不含 \(Words.list(item.except.map(text))) 自己") }
                if rule.keepsTopFiles { line = tr("\(line)，第一层的文件照收") }
                return item.signs.isEmpty ? line : tr("\(line)：\(text(item.signs))")
            }
        }
    }
    /// 折行只在名称之间断：点开头的名称前面系统不肯断，有空格也不断，连字符与斜杠后面却会断，名称因此被拆成两半。汉字后面的空格不管，中文排得好好的。
    static func wrapping(_ line: String) -> String {
        line.replacing("、", with: "、\u{200B}").replacing(/([!-~]) \./) { "\($0.1) \u{200B}." }.replacing("-", with: "-\u{2060}").replacing("/", with: "/\u{2060}")   // 不译：断行用的标点
    }
    private static func text(_ match: Case.Match) -> String {
        switch match {
        case .any: tr("任意名称")
        case .name(let name): name
        case .prefix(let start): start + "*"
        case .suffix(let end): "*" + end
        case .nested(let parent, let name): "\(parent)/\(name)"
        case .home(let path): "~/" + path
        }
    }
    /// 任一成立就算。只有一处不同的并成一句，不然同一个文件名要念好几遍。
    private static func text(_ signs: [Sign]) -> String {
        func choices(_ list: [[String]]) -> [String] { list.map { joined($0) { tr("\($0) 和 \($1)") } }.reduce(into: []) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } } }
        let beside = choices(signs.map(\.beside)), inside = choices(signs.map { $0.inside + ($0.tag.map { [$0.file] } ?? []) })
        let isAlike = Set(signs.map(\.beside)).count == 1 || Set(signs.map { $0.inside }).count == 1
        guard isAlike, let first = signs.first else { return joined(signs.map { text([$0]) }) { tr("\($0)，或\($1)") } }
        var parts: [String] = []
        if !beside.isEmpty { parts.append(tr("旁边有 \(either(beside))")) }
        if !inside.isEmpty { parts.append(tr("里面有 \(either(inside))")) }
        // 英文写 and 会读成几样同时没有才算。
        if !first.insideAbsent.isEmpty { parts.append(tr("没有 \(Words.language == .zhHans ? Words.list(first.insideAbsent) : either(first.insideAbsent))")) }
        return joined(parts) { tr("\($0)，且\($1)") }
    }
    private static func either(_ list: [String]) -> String {
        guard list.count > 2 else { return joined(list) { tr("\($0) 或 \($1)") } }
        return tr("\(list.dropLast(2).joined(separator: tr("、")))、\(list[list.count - 2]) 或 \(list.last!)")   // 英文从三样起，or 前面要逗号
    }
    private static func joined(_ parts: [String], _ pair: (String, String) -> String) -> String { parts.dropFirst().reduce(parts.first ?? "", pair) }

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
