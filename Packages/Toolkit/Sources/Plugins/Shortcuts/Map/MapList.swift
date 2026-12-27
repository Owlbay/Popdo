import Contracts
import CoreGraphics
import KeyDirectory
import Words

/// 列表里的组，次序就是显示的次序。原始值存在偏好里。
enum MapGroup: String, Codable, CaseIterable { case conflict, app, own, fixed, system }

/// 选中一行能去哪里（规格第 6 节）。
enum Destination: Equatable {
    case bind, edit(ActionID), enable(ComponentID), systemSettings(KeyEntry), allow, retry

    var title: String {
        switch self {
        case .bind: tr("去设置")
        case .edit: tr("去修改")
        case .enable: tr("去开启")
        case .systemSettings: tr("打开系统设置")
        case .allow: tr("去允许")
        case .retry: tr("重试")
        }
    }
}

/// 一行。
struct MapRow: Equatable {
    enum Icon: Equatable { case none, symbol(String), app }
    var id: String, title: String, detail = "", icon = Icon.none, keys: [Keystroke] = []
    var reason: String?, isConflict = false
    /// 名称变灰；键帽半透明。没在生效又说不出原因的只有后者。
    var isDimmed = false, isCapDimmed = false
    var destination: Destination?

    /// 悬停看的全文。
    var hint: String { detail.isEmpty ? title : "\(title)\n\(detail)" }
    /// 旁白念的：名称，键，原因。
    @MainActor var spoken: String { MapList.spoken([title] + (keys.isEmpty ? [] : [Words.list(keys.map(\.spokenText))]) + (reason.map { [$0] } ?? [])) }
}

/// 从上到下的一格。全部拉平成一列：冲突行换了组也还是同一列里的同一项，不必重建。
struct MapItem: Identifiable, Equatable {
    enum Body: Equatable {
        case title(String, count: Int?, isOpen: Bool, isReading: Bool)
        /// `edges`：这一行是冲突块的头、尾。不在冲突块里为 nil。
        case row(MapRow, edges: Edges?)
        case tail
    }
    struct Edges: OptionSet, Equatable { let rawValue: Int; static let top = Self(rawValue: 1), bottom = Self(rawValue: 2) }
    var group: MapGroup?
    var body: Body, height: CGFloat

    var id: String { switch body { case .title: Self.title(of: group!); case .row(let row, _): row.id; case .tail: "tail" } }
    var row: MapRow? { if case .row(let row, _) = body { row } else { nil } }
    static func title(of group: MapGroup) -> String { "title:\(group.rawValue)" }
}

/// 各部分的尺寸。视图照它画，模型照它算高度与滚动，两边必须一致。
enum MapLayout {
    static let width: CGFloat = 680, input: CGFloat = 60, footer: CGFloat = 38, tallest: CGFloat = 620
    static let padding: CGFloat = 8, row: CGFloat = 36, title: CGFloat = 28, tail: CGFloat = 30
    /// 冲突块之间的空隙；整组后面再多一点。
    static let blockGap: CGFloat = 4, conflictGap: CGFloat = 2
}

/// 把快照排成列表。纯函数，不认识面板。
@MainActor struct MapList {
    var snapshot: KeySnapshot, appName: String?
    /// 没有权限，菜单没去读。
    var needsPermission = false, isReading = false
    var isOpen: (MapGroup) -> Bool
    static let blind = tr("其他应用的全局快捷键查不到")
    /// 旁白依次念的几样。
    nonisolated static func spoken(_ parts: [String]) -> String { parts.dropFirst().reduce(parts.first ?? "") { tr("\($0)，\($1)") } }

    // MARK: 分组

    /// 照组排好的全部。`hits` 是查找命中的条目，nil 即没在查找。没有命中返回空。
    func grouped(hits: ((KeyEntry) -> Bool)? = nil) -> [MapItem] {
        let blocks = conflicts(), paired = Set(blocks.joined().map(\.id))
        var items: [MapItem] = []
        // 冲突是一件事：命中任一方就整块留下。
        let shown = hits.map { hits in blocks.filter { $0.contains(where: hits) } } ?? blocks
        if !shown.isEmpty { items.append(title(.conflict, tr("冲突"), count: shown.count)) }
        for (index, block) in shown.enumerated() {
            for entry in block {
                var edges: MapItem.Edges = []
                if entry.id == block.first?.id { edges.insert(.top) }
                if entry.id == block.last?.id { edges.insert(.bottom) }
                let gap = edges.contains(.bottom) ? MapLayout.blockGap + (index == shown.count - 1 ? MapLayout.conflictGap : 0) : 0
                items.append(MapItem(group: .conflict, body: .row(entry.isConflict ? row(entry) : rival(entry), edges: edges), height: MapLayout.row + gap))
            }
        }
        func add(_ group: MapGroup, _ name: String, _ rows: [MapRow], count: Int?) {
            items.append(title(group, name, count: count))
            if isOpen(group) { items += rows.map { MapItem(group: group, body: .row($0, edges: nil), height: MapLayout.row) } }
        }
        for group in MapGroup.allCases where group != .conflict {
            let all = snapshot.entries.filter { $0.group == group }
            let entries = all.filter { !paired.contains($0.id) && hits?($0) != false }
            let rows = entries.map(row)
            if hits != nil { if !rows.isEmpty { add(group, name(of: group), rows, count: rows.count) }; continue }
            switch group {
            case .conflict: break
            case .own:
                if all.isEmpty { add(group, name(of: group), [MapRow(id: "notice:own", title: tr("还没有设置快捷键"), destination: .bind)], count: nil) }
                else if !rows.isEmpty { add(group, name(of: group), rows, count: rows.count) }   // 全在冲突组里就没有这一组
            case .fixed: if !rows.isEmpty { add(group, name(of: group), rows, count: rows.count) }
            case .app:
                guard appName != nil else { break }
                if needsPermission || snapshot.app == .needsPermission {
                    add(group, name(of: group), [MapRow(id: "notice:app", title: tr("需要「\(Permission.accessibility.nameInSettings)」权限"), destination: .allow)], count: nil)
                } else if case .unreadable(let name) = snapshot.app, !isReading {
                    add(group, self.name(of: group), [MapRow(id: "notice:app", title: tr("读不了「\(name)」的菜单"), isDimmed: true, destination: .retry)], count: nil)
                } else if case .loaded = snapshot.app { add(group, name(of: group), rows, count: rows.count) }
                else { add(group, name(of: group), [], count: nil) }
            case .system:
                if !snapshot.hasSystem { add(group, name(of: group), [], count: nil) } else if !rows.isEmpty { add(group, name(of: group), rows, count: rows.count) }
            }
        }
        return items.isEmpty ? [] : items + [Self.tail]
    }
    /// 一个键一块：没生效的动作在前，占着它的那一方在后。查得出是谁的几块排前面，两方都能改。
    private func conflicts() -> [[KeyEntry]] {
        var blocks: [[KeyEntry]] = []
        for entry in snapshot.entries where entry.isConflict {
            if let index = blocks.firstIndex(where: { $0[0].keys == entry.keys }) { blocks[index].append(entry) } else { blocks.append([entry]) }
        }
        let paired = blocks.map { block in
            block.reduce(into: block) { block, entry in
                guard case .usedBy(let id) = entry.trouble, !block.contains(where: { $0.id == id }), let owner = snapshot.entries.first(where: { $0.id == id }) else { return }
                block.append(owner)
            }
        }
        return paired.filter { $0.count > 1 } + paired.filter { $0.count == 1 }
    }
    private func title(_ group: MapGroup, _ name: String, count: Int?) -> MapItem {
        MapItem(group: group, body: .title(name, count: count, isOpen: group == .conflict || isOpen(group), isReading: group == .app && isReading), height: MapLayout.title)
    }
    private func name(of group: MapGroup) -> String {
        switch group { case .conflict: tr("冲突"); case .own: "Popdo"; case .fixed: tr("固定按键"); case .app: appName ?? ""; case .system: tr("系统") }
    }
    private static let tail = MapItem(group: nil, body: .tail, height: MapLayout.tail)

    // MARK: 反查

    /// 一个键的全部归属，次序与变不变灰都听目录的。没查到返回空。
    func owners(of key: Keystroke) -> [MapItem] {
        let rows = snapshot.owners(of: key).map { owner -> MapRow in
            let entry = owner.entry, isOurs = entry.group == .own || entry.group == .fixed
            var row = rival(entry)
            // 自己的行有自己的原因时写那一句；别人的只说有没有被盖住，盖住它的就在上面。
            row.reason = (isOurs ? row.reason : nil) ?? (owner.isCovered ? tr("被盖住") : nil)
            // 变灰也一样。固定按键不参与排序，目录从不说它被盖住，只能听它自己的。
            row.isDimmed = (owner.isCovered || isOurs && row.isDimmed) && !entry.isConflict
            if entry.group == .app { row.icon = .app }
            return row
        }
        return rows.isEmpty ? [] : rows.map { MapItem(group: nil, body: .row($0, edges: nil), height: MapLayout.row) } + [Self.tail]
    }

    // MARK: 一行

    private func row(_ entry: KeyEntry) -> MapRow {
        var row = MapRow(id: entry.id, title: entry.title, detail: entry.detail, keys: entry.keys, reason: snapshot.reason(for: entry), isConflict: entry.isConflict,
                         destination: destination(of: entry))
        switch entry.source {
        case .own: if !entry.symbol.isEmpty { row.icon = .symbol(entry.symbol) }
        case .system, .service, .appShortcut, .reserved: row.icon = .symbol("gearshape")
        case .fixed, .app: break
        }
        switch entry.trouble {
        case .coveredBy, .featureOff, .needs: row.isDimmed = true; row.isCapDimmed = true
        case .idle: row.isCapDimmed = true
        case nil, .maybeSystem, .usedBy, .fixedKey, .reservedBySystem, .occupied, .refusedBySystem, .unusable: break
        }
        return row
    }
    /// 键已经写在别处（冲突的上一行、查找框），改写它属于谁。
    private func rival(_ entry: KeyEntry) -> MapRow {
        var row = row(entry)
        row.keys = []
        switch entry.source {
        case .own: row.detail = "Popdo"
        case .fixed: row.detail = "Popdo · \(entry.detail)"
        case .system, .service, .appShortcut: row.detail = tr("系统 · \(entry.detail)")
        case .app: row.detail = [appName ?? "", entry.detail].filter { !$0.isEmpty }.joined(separator: " · ")
        case .reserved: break
        }
        return row
    }
    private func destination(of entry: KeyEntry) -> Destination? {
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
    var group: MapGroup {
        switch source {
        case .own: .own
        case .fixed: .fixed
        case .app: .app
        case .system, .service, .appShortcut, .reserved: .system
        }
    }
}
