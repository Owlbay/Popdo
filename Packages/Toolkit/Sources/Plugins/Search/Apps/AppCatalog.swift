import Foundation
import SearchCommon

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
                        apps.append(InstalledApp(path: found.path, real: found.real, modified: found.modified, info: info, place: place, keys: keys))
                    }
                }
            }
        }
        return AppCatalog(apps: apps)
    }

    struct Match { var app: InstalledApp, level: Int; /* 靠别名命中的才有 */ var alias: String? }

    /// 空输入的「应用」：全部，按名称排，数字照访达的次序。
    func all() -> [Match] {
        apps.enumerated().sorted { a, b in
            let order = a.element.info.name.localizedStandardCompare(b.element.info.name)
            return order == .orderedSame ? a.offset < b.offset : order == .orderedAscending
        }.map { Match(app: $0.element, level: 0) }
    }

    /// 几个词都要命中，级别取最差的一个；整句另比一次，名称里有空格的应用才有「完全相同」。
    func matches(_ text: String, aliases: [AliasRecord]) -> [Match] {
        let whole = Names.fold(text), words = whole.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        func level(_ keys: [NameKey]) -> Int? {
            func best(_ needle: String) -> Int? { keys.compactMap { Names.level($0, needle) }.min() }
            let each = words.map(best)
            return [best(whole), each.contains(nil) ? nil : each.compactMap(\.self).max()].compactMap(\.self).min()
        }
        let aliases = aliases.map { (record: $0, key: Names.key($0.alias)) }
        return apps.enumerated().compactMap { index, app -> (index: Int, match: Match)? in
            let plain = level(app.keys)
            let own = aliases.first { $0.record.matches(app) }
            if let own, let level = level(app.keys + [own.key]), level < plain ?? .max { return (index, Match(app: app, level: level, alias: own.record.alias)) }
            return plain.map { (index, Match(app: app, level: $0)) }
        }
        // 名称短的在前；完全同名的按应用文件夹的次序。
        .sorted { a, b in
            let (x, y) = (a.match.app.info.name, b.match.app.info.name)
            return (a.match.level, x.count, x, a.index) < (b.match.level, y.count, y, b.index)
        }
        .map(\.match)
    }
}
