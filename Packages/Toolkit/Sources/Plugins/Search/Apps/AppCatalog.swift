import Foundation
import SearchCommon
import Words

/// 一份装着的应用。同名、同包标识的不同路径各算一份（APP-02）。
struct InstalledApp: Sendable, Identifiable, Equatable {
    var id: String { path }
    var path, real: String
    var modified: Date?
    var info: AppInfo
    /// 在哪个应用文件夹里，如「个人 / 应用程序」。
    var place: String
    /// 几个名称各一份，去重。
    var keys: [NameKey]
    /// 各名称的英文缩写。不进 `NameKey`：那是和索引库共用的，改了要整库重扫。
    var abbreviations: [String] = []
}

/// 本次运行读到的全部应用。只在内存里，不落盘。
struct AppCatalog: Sendable, Equatable {
    var apps: [InstalledApp] = []

    /// 在后台调用。路径与修改时间都没变的沿用 `old` 里的，不重读包信息。
    static func read(adding folders: [String], from disk: any AppFolders, reusing old: AppCatalog?) throws -> AppCatalog {
        let known = Dictionary((old?.apps ?? []).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<String> = [], apps: [InstalledApp] = []
        for folder in AppFolder.all(adding: folders, disk: disk) {
            for root in folder.roots {
                try Task.checkCancellation()
                for found in disk.list(root) where seen.insert(found.real).inserted {
                    try Task.checkCancellation()
                    let place = folder.place(of: found.path, disk: disk) ?? folder.title
                    if var same = known[found.path], same.real == found.real, same.modified == found.modified, found.modified != nil {
                        same.place = place
                        apps.append(same)
                    } else if let info = disk.read(found.path) {
                        var keys: [NameKey] = []
                        for key in ([info.name] + info.others).map(Names.key) where !keys.contains(key) { keys.append(key) }
                        apps.append(InstalledApp(path: found.path, real: found.real, modified: found.modified, info: info, place: place, keys: keys,
                                                 abbreviations: Set(([info.name] + info.others).flatMap(abbreviations)).sorted()))
                    }
                }
            }
        }
        return AppCatalog(apps: apps)
    }

    /// 「Visual Studio Code」得 vsc、vscode。小写接大写处分与不分各算一次，GitHub Desktop 才 gd、ghd 都有。
    private static func abbreviations(_ name: String) -> [String] {
        let words = name.split { $0.isWhitespace || $0 == "-" || $0 == "_" }
        let humps = words.flatMap { word in
            word.reduce(into: [Substring]()) { parts, character in
                if let last = parts.last?.last, !(last.isLowercase && character.isUppercase) { parts[parts.count - 1].append(character) }
                else { parts.append(Substring(String(character))) }
            }
        }
        return [words, humps].flatMap { split -> [String] in
            let words = split.map { Names.fold(String($0)).filter { $0.isASCII && ($0.isLetter || $0.isNumber) } }.filter { !$0.isEmpty }
            guard words.count > 1 else { return [] }
            // 数字整个留下：Final Cut Pro 11 是 fcp11。
            let initials = words.map { $0.allSatisfy(\.isNumber) ? $0 : String($0.prefix(1)) }
            return [initials.joined(), initials.dropLast().joined() + words[words.count - 1]].filter { $0.count(where: \.isLetter) > 1 }
        }
    }

    struct Match { var app: InstalledApp, level: Int; /* 靠别名命中的才有 */ var alias: String?; /* 打错了字猜的 */ var isGuess = false }

    /// 空输入的「应用」：全部，按名称排，数字照访达的次序。
    func all() -> [Match] {
        let locale = Words.locale
        return apps.enumerated().sorted { a, b in
            let order = Words.compare(a.element.info.name, b.element.info.name, locale: locale)
            return order == .orderedSame ? a.offset < b.offset : order == .orderedAscending
        }.map { Match(app: $0.element, level: 0) }
    }

    /// 几个词都要命中，级别取最差的一个；整句另比一次，名称里有空格的应用才有「完全相同」。
    /// 同一级别里固定的在前，再是常打开的。
    func matches(_ text: String, aliases: [AliasRecord], pins: [PinnedApp] = [], opens: OpenRanks = OpenRanks()) -> [Match] {
        let whole = Names.fold(text), words = whole.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        func level(_ keys: [NameKey], _ abbreviations: [String]) -> Int? {
            // 缩写只认开头，和拼音首字母前缀同级；认中间的话「sc」也会找出 Visual Studio Code。
            func best(_ needle: String) -> Int? {
                (keys.compactMap { Names.level($0, needle) } + (abbreviations.contains { $0.hasPrefix(needle) } ? [2] : [])).min()
            }
            let each = words.map(best)
            return [best(whole), each.contains(nil) ? nil : each.compactMap(\.self).max()].compactMap(\.self).min()
        }
        let aliases = aliases.map { (record: $0, key: Names.key($0.alias)) }
        return apps.enumerated().compactMap { index, app -> (index: Int, rest: Int, score: Double, match: Match)? in
            let score = opens.score(app.path, id: app.info.bundleID), rest = pins.contains { $0.matches(app) } ? 0 : 1
            let plain = level(app.keys, app.abbreviations)
            let own = aliases.first { $0.record.matches(app) }
            if let own, let level = level(app.keys + [own.key], app.abbreviations), level < plain ?? .max { return (index, rest, score, Match(app: app, level: level, alias: own.record.alias)) }
            return plain.map { (index, rest, score, Match(app: app, level: $0)) }
        }
        // 固定的、常打开的在前，再是名称短的；完全同名的按应用文件夹的次序。
        .sorted { a, b in
            let (x, y) = (a.match.app.info.name, b.match.app.info.name)
            return (a.match.level, a.rest, -a.score, x.count, x, a.index) < (b.match.level, b.rest, -b.score, y.count, y, b.index)
        }
        .map(\.match)
    }

    /// 打错字时猜的，至多三个，差得少的在前，再是常打开的。只在 `matches` 一个也没有时用。
    /// 比名称、名称里的每个词、全拼，以及它们同样长的开头；缩写与别名太短，不比。
    func guesses(_ text: String, opens: OpenRanks = OpenRanks()) -> [Match] {
        let whole = Names.fold(text), needle = Array(whole.utf8), spelled = Array(Names.spelling(whole).utf8)
        let letters = needle.count { Self.isLetter($0) }, limit = letters < 4 ? 0 : letters < 8 ? 1 : 2
        guard limit > 0, needle.allSatisfy({ $0 < 0x80 }) else { return [] }
        return apps.enumerated().compactMap { index, app -> (index: Int, typos: Int, score: Double, match: Match)? in
            var best = limit + 1
            func compare(_ needle: [UInt8], _ name: [UInt8], _ start: Int, _ end: Int) {
                if best > 0, let typos = Self.typos(needle, 0, name, start, end, limit: best - 1) { best = typos }
                if best > 0, end - start > needle.count, let typos = Self.typos(needle, 0, name, start, start + needle.count, limit: best - 1) { best = typos }
            }
            for key in app.keys {
                let name = Array(key.fold.utf8)
                compare(needle, name, 0, name.count)
                var start = 0, end = 0
                while end <= name.count {
                    if end == name.count || !Self.isWord(name[end]) {
                        if start < end, end - start < name.count { compare(needle, name, start, end) }
                        start = end + 1
                    }
                    end += 1
                }
                if !key.py.isEmpty { compare(spelled, Array(key.py.utf8), 0, key.py.utf8.count) }
            }
            return best > limit ? nil : (index, best, opens.score(app.path, id: app.info.bundleID), Match(app: app, level: 3, isGuess: true))
        }
        .sorted { a, b in
            let (x, y) = (a.match.app.info.name, b.match.app.info.name)
            return (a.typos, -a.score, x.count, x, a.index) < (b.typos, -b.score, y.count, y, b.index)
        }
        .prefix(3).map(\.match)
    }
    private static func isLetter(_ byte: UInt8) -> Bool { byte >= 0x61 && byte <= 0x7A }
    /// 汉字等也算在词里，不从中间断开。
    private static func isWord(_ byte: UInt8) -> Bool { isLetter(byte) || byte >= 0x30 && byte <= 0x39 || byte >= 0x80 }
    /// `a` 从第 `i` 个起，与 `b` 从第 `j` 个到 `end` 之前，差几处：换、多、少一个字母，或相邻两个打反，各算一处。超过 `limit` 是 nil。
    /// 传下标不切片：每打一个字都要比几千次。
    private static func typos(_ a: [UInt8], _ i: Int, _ b: [UInt8], _ j: Int, _ end: Int, limit: Int) -> Int? {
        guard limit >= 0, abs((a.count - i) - (end - j)) <= limit else { return nil }
        var i = i, j = j
        while i < a.count, j < end, a[i] == b[j] { i += 1; j += 1 }
        if i == a.count || j == end { return a.count - i + end - j }
        guard limit > 0 else { return nil }
        var best = limit + 1
        func skip(_ x: Int, _ y: Int) { if let rest = typos(a, i + x, b, j + y, end, limit: best - 2) { best = rest + 1 } }
        if i + 1 < a.count, j + 1 < end, a[i] == b[j + 1], a[i + 1] == b[j] { skip(2, 2) }
        skip(1, 1); skip(1, 0); skip(0, 1)
        return best > limit ? nil : best
    }
}
