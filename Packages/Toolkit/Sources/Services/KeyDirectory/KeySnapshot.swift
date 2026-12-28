import Contracts
import Foundation
import Words

public struct KeyEntry: Identifiable, Sendable, Equatable {
    /// 系统快捷键、服务、App 快捷键要分开：它们谁先收到各不相同，只有系统快捷键才会让 Popdo 的键成冲突。
    public enum Source: Sendable, Equatable {
        case own(ActionID)
        case fixed(ActionID, scope: ScopeID)
        /// 系统快捷键，`section` 是系统设置里的分类名。
        case system(section: String)
        case service
        /// 全局的 App 快捷键。
        case appShortcut
        /// 系统保留，没有名称。只在反查结果里出现，不在 `KeySnapshot.entries` 里。
        case reserved
        /// 当前应用，`menu` 是所在菜单。
        case app(menu: String)
    }
    public enum Trouble: Sendable, Equatable {
        // 冲突：计数，置顶

        /// 对方查得出：自己的另一个动作，或有名称的系统快捷键。
        case usedBy(KeyEntry.ID)
        /// 撞上没列出的固定按键时，`KeySnapshot.entries` 里没有这一条。
        case fixedKey(KeyEntry.ID)
        /// 没注册上，键在没有名称的保留键里。
        case reservedBySystem
        /// 被占用，查不出是谁。
        case occupied
        case refusedBySystem
        /// 不合规，对不上原因。
        case unusable

        // 不计数

        /// 生效，但与没有名称的保留键同键。
        case maybeSystem
        case coveredBy(KeyEntry.ID)
        case featureOff(ComponentID)
        /// 空表示没有功能能提供。
        case needs([ComponentID])
        /// 没在生效，又没有可写的原因。
        case idle
    }
    /// 跨快照不变，面板靠它让选中行不跳。
    public var id: String
    public var title: String, aliases: [String], symbol: String
    /// 所在菜单、所在界面或分类。Popdo 的全局键为空。
    public var detail: String
    /// 从顶层菜单到所在子菜单的标题。来自当前应用菜单的才有，其余为空。
    public var path: [String]
    /// 只有固定按键会有几个。
    public var keys: [Keystroke]
    public var source: Source
    public var trouble: Trouble?
    /// 菜单项读的那一刻能不能用，其余总为真。只管显示，不参与判断。
    public var isEnabled: Bool
    /// 其他语言的名称，不显示。系统快捷键还靠它认出应用菜单里的同一项。
    public var searchNames: SearchNames
    public init(id: String, title: String, aliases: [String] = [], symbol: String = "", detail: String = "", keys: [Keystroke], source: Source, trouble: Trouble? = nil, searchNames: SearchNames = SearchNames(),
                path: [String] = [], isEnabled: Bool = true) {
        self.id = id; self.title = title; self.aliases = aliases; self.symbol = symbol; self.detail = detail
        self.keys = keys; self.source = source; self.trouble = trouble; self.searchNames = searchNames; self.path = path; self.isEnabled = isEnabled
    }
    /// Popdo 的这个键现在按了没用。
    public var isConflict: Bool {
        switch trouble {
        case .usedBy, .fixedKey, .reservedBySystem, .occupied, .refusedBySystem, .unusable: true
        case nil, .maybeSystem, .coveredBy, .featureOff, .needs, .idle: false
        }
    }
}

/// 反查结果的一行。`isCovered`：排在前面的归属里至少有一个真的会先收到这个键。
public struct KeyOwner: Sendable, Equatable {
    public var entry: KeyEntry, isCovered: Bool
    public init(entry: KeyEntry, isCovered: Bool) { self.entry = entry; self.isCovered = isCovered }
}

public enum AppKeys: Sendable, Equatable {
    case loaded(name: String, partial: Bool), needsPermission, unreadable(name: String)
}

/// 某一刻的全部条目，是值，丢掉就没了。次序：Popdo 的全局键、固定按键、系统快捷键、服务、App 快捷键、当前应用。
public struct KeySnapshot: Sendable, Equatable {
    public internal(set) var entries: [KeyEntry]
    /// 系统的三样并进来了没有。
    public internal(set) var hasSystem: Bool
    /// 没读过为 nil。
    public internal(set) var app: AppKeys?
    let reserved: Set<KeyCombo>
    /// 已注册成功的 Popdo 全局键：只有它们真的收得到按键。
    private let registered: Set<KeyEntry.ID>
    /// 原因里要写的功能名称。
    private let features: [ComponentID: String]
    /// 固定按键所在的界面，含没列出的：它们不在条目里，原因里仍要点名。
    private let places: [KeyEntry.ID: String]
}

// MARK: 判断。规格第 5 节的两张表只写在这里。

extension KeySnapshot {
    /// 合成并判断。目录自己用它；替身也可以拿虚构的条目造快照，得到的是同一套判断。
    /// - Parameters:
    ///   - others: 系统的三样与当前应用的条目，不含没有名称的保留键。它们的 `trouble` 在这里重判。
    ///   - reserved: 没有名称的系统保留键，都不带地球仪键。
    public init(own: OwnKeys, others: [KeyEntry] = [], reserved: Set<KeyCombo> = [], hasSystem: Bool = false, app: AppKeys? = nil) {
        let named = others.filter(\.isSystem)
        func system(on key: Keystroke) -> KeyEntry.ID? { named.first { $0.keys.contains(key) }?.id }

        /// 第一张表。
        func trouble(of key: OwnKey) -> KeyEntry.Trouble? {
            switch key.state {
            case .active:
                if let id = system(on: Keystroke(key.combo)) { return .usedBy(id) }
                return reserved.contains(key.combo) ? .maybeSystem : nil
            case .occupied:
                // 只有已注册成功的那个才占着键；它也没生效时，占着的是别人。
                return own.global.first { $0.id != key.id && $0.combo == key.combo && $0.state == .active }.map { .usedBy($0.entryID) } ?? .occupied
            case .reserved:
                // 固定按键先查：后来新增的固定按键撞上已保存的键也落在这里，不能说成系统在用。
                if let fixed = own.fixed.owner(of: key.combo) { return .fixedKey(fixed.entryID) }
                if let id = system(on: Keystroke(key.combo)) { return .usedBy(id) }
                return !hasSystem || reserved.contains(key.combo) ? .reservedBySystem : .unusable
            case .refusedBySystem: return .refusedBySystem
            case .featureOff(let feature): return .featureOff(feature.id)
            case .needs(let features): return .needs(features.map(\.id))
            case .idle: return .idle
            }
        }
        let global = own.global.map {
            KeyEntry(id: $0.entryID, title: $0.title, aliases: $0.aliases, symbol: $0.symbol, keys: [Keystroke($0.combo)], source: .own($0.id), trouble: trouble(of: $0), searchNames: $0.searchNames)
        }
        let fixed = own.fixed.filter(\.isListed).map { key in
            let keys = key.combos.map { Keystroke($0) }
            return KeyEntry(id: key.entryID, title: key.title, detail: key.place, keys: keys, source: .fixed(key.id, scope: key.scope),
                            trouble: keys.lazy.compactMap(system).first.map { .coveredBy($0) })
        }
        self.init(entries: global + fixed + named, hasSystem: hasSystem, app: app, reserved: reserved,
                  registered: Set(own.global.filter { $0.state == .active }.map(\.entryID)),
                  features: Dictionary(own.global.flatMap(\.state.features).map { ($0.id, $0.title) }) { first, _ in first },
                  places: Dictionary(own.fixed.map { ($0.entryID, $0.place) }) { first, _ in first })
        entries += covered(others.filter { !$0.isSystem })
    }

    /// 第二张表里别人的键：服务、App 快捷键、当前应用的菜单键。系统先收到，所以先查它。
    private func covered(_ others: [KeyEntry]) -> [KeyEntry] {
        let first = entries.filter(\.isSystem) + entries.filter { registered.contains($0.id) }
        return others.map { entry in
            var entry = entry
            entry.trouble = first.first { owner in owner.keys.contains(where: entry.keys.contains) && !owner.isSameThing(as: entry) }.map { .coveredBy($0.id) }
            return entry
        }
    }

    /// 换成这一次读到的菜单，别的条目不动。
    func replacing(app: AppKeys, with items: [KeyEntry]) -> KeySnapshot {
        var snapshot = self
        snapshot.entries.removeAll(where: \.isApp)
        snapshot.entries += snapshot.covered(items)
        snapshot.app = app
        return snapshot
    }

    /// 一个键的全部归属，照谁先收到排；固定按键在最后，它只在自己的窗口里生效，不参与排序。
    /// 第一行只是查得到的里面最先的，别的应用的全局键不在其中。
    public func owners(of key: Keystroke) -> [KeyOwner] {
        var found = entries.filter { $0.keys.contains(key) }
        if !key.globe, reserved.contains(key.combo) { found.append(.reserved(key)) }
        let sorted = found.enumerated().sorted { (layer(of: $0.element), $0.offset) < (layer(of: $1.element), $1.offset) }.map(\.element)
        return sorted.map { entry in
            KeyOwner(entry: entry, isCovered: !entry.isFixed && sorted.contains { layer(of: $0) < layer(of: entry) && receives($0, before: entry) })
        }
    }
    /// 谁先收到。没有名称的保留键接在系统快捷键后面，只为好找；没生效的 Popdo 全局键收不到，排在生效的那个后面。
    private func layer(of entry: KeyEntry) -> Int {
        switch entry.source {
        case .system: 0
        case .reserved: 1
        case .own: registered.contains(entry.id) ? 2 : 3
        case .app, .appShortcut: 4
        case .service: 5
        case .fixed: 6
        }
    }
    /// 排在前面的是不是真的会先收到。没有名称的保留键没有验证过，没注册上的 Popdo 全局键按了到不了它。
    private func receives(_ owner: KeyEntry, before entry: KeyEntry) -> Bool {
        switch owner.source {
        case .reserved: false
        case .own: registered.contains(owner.id)
        case .system, .service, .appShortcut, .app, .fixed: !owner.isSameThing(as: entry)
        }
    }

    /// 行上的原因。面板与快捷键页用同一句，能确认占用者才写名称（KEY-02）。
    public func reason(for entry: KeyEntry) -> String? {
        func owner(_ id: KeyEntry.ID) -> KeyEntry? { entries.first { $0.id == id } }
        switch entry.trouble {
        case .usedBy(let id): return owner(id).map { tr("「\($0.title)」在用") } ?? tr("已被占用")
        case .fixedKey(let id): return tr("「\(places[id] ?? "")」的固定按键")
        case .reservedBySystem: return tr("系统快捷键在用")
        case .occupied: return tr("已被占用")
        case .refusedBySystem: return tr("系统不接受")
        case .unusable: return tr("组合键不可用")
        case .maybeSystem: return tr("系统可能在用")
        case .coveredBy(let id): return owner(id).map { $0.isSystem ? tr("被系统盖住") : tr("被「\($0.title)」盖住") }
        case .featureOff(let id): return tr("\(features[id] ?? "")未开启")
        case .needs(let ids):
            let names = ids.map { features[$0] ?? "" }.formatted(.list(type: .or).locale(Words.locale))
            return ids.isEmpty ? tr("缺少它需要的功能") : tr("需要\(names)")
        case .idle, nil: return nil
        }
    }
}

extension KeyEntry {
    /// 没有名称的保留键在系统设置里也找不到，只为反查临时造一行。
    static func reserved(_ key: Keystroke) -> KeyEntry {
        KeyEntry(id: "reserved:\(key.code)", title: tr("系统快捷键"), detail: tr("系统设置里没有这一项"), keys: [key], source: .reserved)
    }
    var isSystem: Bool { if case .system = source { true } else { false } }
    var isApp: Bool { if case .app = source { true } else { false } }
    var isFixed: Bool { if case .fixed = source { true } else { false } }
    /// 系统把「窗口」菜单里的几项也列成了系统快捷键，与菜单里同名的那一项是同一件事（决策 31）。键相同由调用处比过。
    /// 系统快捷键的名称跟系统语言，菜单跟那个应用自己的语言，所以每种语言的名称都比。
    fileprivate func isSameThing(as item: KeyEntry) -> Bool {
        guard isSystem, item.isApp else { return false }
        let name = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.trimmingCharacters(in: .whitespacesAndNewlines) == name || searchNames.title.contains(name)
    }
}
extension Keystroke {
    /// 拼编号用，与键盘布局无关。
    var code: String { "\(combo.keyCode)-\(combo.modifiers.rawValue)\(globe ? "-globe" : "")" }
}
extension OwnKey { fileprivate var entryID: KeyEntry.ID { "own:\(id)" } }
extension FixedKey { fileprivate var entryID: KeyEntry.ID { "fixed:\(id)" } }
extension OwnKey.State {
    fileprivate var features: [OwnKey.Feature] {
        switch self {
        case .featureOff(let feature): [feature]
        case .needs(let features): features
        case .active, .occupied, .reserved, .refusedBySystem, .idle: []
        }
    }
}
