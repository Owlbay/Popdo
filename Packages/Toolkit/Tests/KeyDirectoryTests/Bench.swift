import Contracts
import Darwin
@testable import KeyDirectory
import MenuKeys
import Synchronization
import SystemKeys

/// 全部是虚构的数据，不读这台电脑的快捷键、菜单与键盘偏好，不打开系统设置。
@MainActor final class Desk: MenuKeySource {
    var own = OwnKeys()
    var log: [String] = []
    /// 「重新核对」时顺带发生的事。
    var onRecheck: () -> Void = {}
    nonisolated let list = Mutex(SystemKeyList()), menus = Mutex(MenuReading.loaded([], partial: false)), reads = Mutex<[(pid: pid_t, budget: Duration)]>([])

    private(set) lazy var directory = KeyDirectoryCenter(
        own: { [unowned self] in own }, recheck: { [unowned self] in log.append("核对"); onRecheck() },
        system: { [self] in
            await note("读系统")
            return list.withLock { $0 }
        },
        menus: self, open: { [unowned self] in log.append($0.rawValue) })
    private func note(_ text: String) { log.append(text) }
    nonisolated func read(app pid: pid_t, within budget: Duration) async -> MenuReading {
        reads.withLock { $0.append((pid, budget)) }
        return menus.withLock { $0 }
    }

    init(_ global: [OwnKey] = [], fixed: [FixedKey] = [], shortcuts: [SystemKeyList.Shortcut] = [], reserved: Set<KeyCombo> = [],
         services: [SystemKeyList.MenuKey] = [], appShortcuts: [SystemKeyList.MenuKey] = [], menu: [MenuKey] = []) {
        own = OwnKeys(global: global, fixed: fixed)
        list.withLock { $0 = SystemKeyList(shortcuts: shortcuts, reserved: reserved, services: services, appShortcuts: appShortcuts) }
        menus.withLock { $0 = .loaded(menu, partial: false) }
    }
    /// 三步都走完。
    func all() async -> KeySnapshot { await directory.adding(app: 1, named: "画板", to: directory.addingSystem(to: directory.ownSnapshot())) }
}

// 键码：1 是 S，3 是 F，38 是 J，40 是 K，46 是 M，125 是 ↓。
let down = KeyCombo(125, .control), save = KeyCombo(1, [.control, .command]), minimize = KeyCombo(46, .command), more = KeyCombo(40, .command)

func own(_ title: String, _ combo: KeyCombo, _ state: OwnKey.State = .active) -> OwnKey { OwnKey(id: ActionID("demo.\(title)"), title: title, combo: combo, state: state) }
func fixed(_ title: String, _ place: String, _ combos: KeyCombo...) -> FixedKey { FixedKey(id: ActionID("fixed.\(place).\(title)"), title: title, scope: ScopeID(place), place: place, combos: combos) }
func hidden(_ title: String, _ place: String, _ combo: KeyCombo) -> FixedKey { FixedKey(id: ActionID("fixed.\(place).\(title)"), title: title, scope: ScopeID(place), place: place, combos: [combo], isListed: false) }
func system(_ title: String, _ combo: KeyCombo, globe: Bool = false, id: Int = 33) -> SystemKeyList.Shortcut { .init(id: id, title: title, section: "调度中心", combo: combo, usesGlobe: globe) }
func item(_ title: String, _ combo: KeyCombo, globe: Bool = false) -> SystemKeyList.MenuKey { .init(id: title, title: title, combo: combo, usesGlobe: globe) }
func menu(_ title: String, _ combo: KeyCombo, globe: Bool = false) -> MenuKey { MenuKey(title: title, menu: "排列", combo: combo, usesGlobe: globe) }

extension KeySnapshot {
    /// 按名称取一行，重名的取第一个。
    func entry(_ title: String) -> KeyEntry? { entries.first { $0.title == title } }
    func reason(_ title: String) -> String? { entry(title).flatMap(reason) }
    func trouble(_ title: String) -> KeyEntry.Trouble? { entry(title)?.trouble }
    var conflicts: [String] { entries.filter(\.isConflict).map(\.title) }
    /// 反查结果，变灰的后面加「-」。
    func lookup(_ key: Keystroke) -> [String] { owners(of: key).map { $0.entry.title + ($0.isCovered ? "-" : "") } }
}
