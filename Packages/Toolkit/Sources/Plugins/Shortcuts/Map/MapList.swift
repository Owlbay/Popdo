import Contracts
import KeyDirectory
import Words

/// 选中一行能去哪里（shortcut-map 规格第 6 节）。
enum Destination: Equatable {
    case bind, edit(ActionID), enable(ComponentID), systemSettings(KeyEntry), allow

    var title: String {
        switch self {
        case .bind: tr("去设置")
        case .edit: tr("去修改")
        case .enable: tr("去开启")
        case .systemSettings: tr("打开系统设置")
        case .allow: tr("去允许")
        }
    }
}

/// 一行。
struct MapRow: Identifiable, Equatable {
    var id: String
    /// 显示的名称。固定按键带着所在界面。
    var name: String
    /// 悬停看的：全名与所在菜单。
    var hint: String
    /// 修饰键与主键分两段画，主键才对得齐。
    var modifiers = "", key = ""
    /// 旁白念的键。
    var spokenKeys = ""
    var reason: String?, isConflict = false
    /// 现在按了没用，键和名称都变灰；只有键变淡的是被盖住，或没在生效又说不出原因。
    var isDimmed = false, isKeyDimmed = false
    var destination: Destination?
    /// 末尾那句选不了。
    var isSelectable = true

    /// 旁白念的：名称，键，原因。
    var spoken: String { MapList.spoken([name, spokenKeys, reason ?? "", isDimmed ? tr("现在不能用") : ""].filter { !$0.isEmpty }) }
}

/// 一组。`title` 为空的只有末尾那句。
struct MapGroup: Identifiable, Equatable {
    enum Kind { case app, conflict, own, fixed, system, tail }
    var id: String, kind: Kind, title: String? = nil
    /// 底栏里写的短名，不给就是标题。
    var short: String?
    /// 应用自己的那个菜单。
    var hasIcon = false
    var rows: [MapRow]

    /// 只取分栏要看的。
    var sheet: SheetGroup {
        SheetGroup(id: id, title: title, rows: rows.map { row in
            // 冲突行第二行写原因；末尾那句英文长，要折成两行。
            kind == .conflict || kind == .tail ? .init(id: row.id) { $0.rowHeight * 2 - 6 } : .init(id: row.id)
        })
    }
}

/// 把快照排成一组一组。纯函数，不认识面板，也不管在查什么：查找时次序不变。
@MainActor struct MapList {
    /// 左边占两栏的说明：为什么没有当前应用的快捷键。
    enum Notice: Equatable { case needsPermission(app: String), unreadable(app: String), noKeys(app: String) }

    /// 首屏内容，与接在右边的。
    var front: [MapGroup] = [], rest: [MapGroup] = []
    var notice: Notice?
    /// 几个键没生效。两个动作抢同一个键算一个。
    var conflicts = 0

    static let blind = tr("其他应用的全局快捷键查不到")
    /// 旁白依次念的几样。
    nonisolated static func spoken(_ parts: [String]) -> String { parts.dropFirst().reduce(parts.first ?? "") { tr("\($0)，\($1)") } }

    /// - Parameter needsPermission: 没有权限，菜单没去读。
    init(_ snapshot: KeySnapshot, appName: String?, needsPermission: Bool = false) {
        func row(_ entry: KeyEntry) -> MapRow { Self.row(entry, in: snapshot) }
        func isIn(_ kind: MapGroup.Kind) -> (KeyEntry) -> Bool { { $0.kind == kind } }

        if let appName {
            if needsPermission || snapshot.app == .needsPermission { notice = .needsPermission(app: appName) }
            else if case .unreadable = snapshot.app { notice = .unreadable(app: appName) }
            else {
                front = Self.menus(snapshot.entries.filter(isIn(.app)), row)
                // 一项都没读到又没读完时，说不准它有没有。
                if front.isEmpty, case .loaded(_, partial: false) = snapshot.app { notice = .noKeys(app: appName) }
            }
        }

        let own = snapshot.entries.filter(isIn(.own)), broken = own.filter(\.isConflict)
        if !broken.isEmpty {
            conflicts = Set(broken.flatMap(\.keys)).count
            // 查得出是谁的排前面，两方都能改。
            let known = broken.filter { if case .usedBy = $0.trouble { true } else { false } }, rest = broken.filter { !known.contains($0) }
            front.append(MapGroup(id: "conflict", kind: .conflict, title: tr("冲突"), rows: (known + rest).map(row)))
        }
        if own.isEmpty {
            let none = tr("还没有设置快捷键")
            front.append(MapGroup(id: "own", kind: .own, title: "Popdo", rows: [MapRow(id: "notice:own", name: none, hint: none, destination: .bind)]))
        } else if broken.count < own.count {
            front.append(MapGroup(id: "own", kind: .own, title: "Popdo", rows: own.filter { !$0.isConflict }.map(row)))
        }

        let fixed = snapshot.entries.filter(isIn(.fixed)), system = snapshot.entries.filter(isIn(.system))
        if !fixed.isEmpty { rest.append(MapGroup(id: "fixed", kind: .fixed, title: tr("Popdo 固定按键"), short: tr("固定按键"), rows: fixed.map(row))) }
        if !system.isEmpty { rest.append(MapGroup(id: "system", kind: .system, title: tr("系统"), rows: system.map(row))) }
        rest.append(MapGroup(id: "tail", kind: .tail, rows: [MapRow(id: "tail", name: Self.blind, hint: Self.blind, isSelectable: false)]))
    }

    // MARK: 菜单

    /// 每个菜单、子菜单一组。菜单自己的项在前，它的子菜单按次序跟在后面。
    private static func menus(_ entries: [KeyEntry], _ row: (KeyEntry) -> MapRow) -> [MapGroup] {
        var found: [(path: [String], entries: [KeyEntry])] = []
        func visit(_ path: [String], _ entries: [KeyEntry]) {
            let own = entries.filter { $0.path.count == path.count }, deeper = entries.filter { $0.path.count > path.count }
            if !own.isEmpty { found.append((path, own)) }
            var seen: Set<String> = []
            for name in deeper.map({ $0.path[path.count] }) where seen.insert(name).inserted { visit(path + [name], deeper.filter { $0.path[path.count] == name }) }
        }
        visit([], entries)
        let titles = titles(of: found.map(\.path))
        return found.enumerated().map { index, menu in
            MapGroup(id: "app:" + menu.path.joined(separator: "\u{1F}"), kind: .app, title: titles[index], hasIcon: index == 0, rows: menu.entries.map(row))
        }
    }
    /// 只写最里一层；同名的往上多写一层，直到分得开或写到了头。
    static func titles(of paths: [[String]]) -> [String] {
        var depths = paths.map { _ in 1 }
        func title(_ index: Int) -> String { paths[index].suffix(depths[index]).joined(separator: " › ") }
        while true {
            let titles = paths.indices.map(title), count = Dictionary(titles.map { ($0, 1) }, uniquingKeysWith: +)
            let vague = paths.indices.filter { count[titles[$0]]! > 1 && depths[$0] < paths[$0].count }
            if vague.isEmpty { return titles }
            for index in vague { depths[index] += 1 }
        }
    }

    // MARK: 一行

    private static func row(_ entry: KeyEntry, in snapshot: KeySnapshot) -> MapRow {
        let isFixed = entry.kind == .fixed, place = entry.kind == .app ? entry.path.joined(separator: " › ") : entry.detail
        let name = isFixed ? "\(entry.title) · \(entry.detail)" : entry.title, reason = snapshot.reason(for: entry)
        var row = MapRow(id: entry.id, name: name, hint: [name, isFixed ? "" : place, entry.isConflict ? reason ?? "" : ""].filter { !$0.isEmpty }.joined(separator: "\n"),
                         spokenKeys: Words.list(entry.keys.map(\.spokenText)), reason: reason, isConflict: entry.isConflict, destination: destination(of: entry, in: snapshot))
        (row.modifiers, row.key) = keys(entry.keys)
        switch entry.trouble {
        case .featureOff, .needs: row.isDimmed = true
        case .coveredBy, .idle: row.isKeyDimmed = true
        case nil, .maybeSystem, .usedBy, .fixedKey, .reservedBySystem, .occupied, .refusedBySystem, .unusable: break
        }
        if !entry.isEnabled { row.isDimmed = true }
        return row
    }
    /// 几个键共用修饰键时主键连着写，如「↑↓←→」；不然一个个写全，如「⌘W Esc」。
    private static func keys(_ keys: [Keystroke]) -> (modifiers: String, key: String) {
        let parts = keys.map { key in
            let main = key.combo.keyText
            return (modifiers: String(key.plainText.dropLast(main.count)), key: main)
        }
        guard let first = parts.first else { return ("", "") }
        if parts.allSatisfy({ $0.modifiers == first.modifiers }) { return (first.modifiers, parts.map(\.key).joined(separator: parts.allSatisfy { $0.key.count == 1 } ? "" : " ")) }
        return ("", keys.map(\.plainText).joined(separator: " "))
    }
    private static func destination(of entry: KeyEntry, in snapshot: KeySnapshot) -> Destination? {
        /// 盖住它的那一方在哪里改。
        func owner(_ id: KeyEntry.ID) -> Destination? {
            guard let owner = snapshot.entries.first(where: { $0.id == id }) else { return nil }
            if case .own(let action) = owner.source { return .edit(action) }
            return .systemSettings(owner)
        }
        switch (entry.source, entry.trouble) {
        case (.own, .featureOff(let component)): return .enable(component)
        case (.own(let action), .needs(let components)): return components.first.map { .enable($0) } ?? .edit(action)
        case (.own(let action), _): return .edit(action)
        case (.service, .coveredBy(let id)), (.appShortcut, .coveredBy(let id)), (.app, .coveredBy(let id)), (.fixed, .coveredBy(let id)): return owner(id)
        case (.system, _), (.service, _), (.appShortcut, _): return .systemSettings(entry)
        case (.fixed, _), (.app, _), (.reserved, _): return nil
        }
    }
}

extension KeyEntry {
    fileprivate var kind: MapGroup.Kind {
        switch source {
        case .own: .own
        case .fixed: .fixed
        case .app: .app
        case .system, .service, .appShortcut, .reserved: .system
        }
    }
}
extension Keystroke {
    /// 地球仪用单色的字形，跟着文字变色；不加这一位系统会画成彩色表情。
    @MainActor var plainText: String { displayText.replacingOccurrences(of: "🌐", with: "🌐\u{FE0E}") }
}
