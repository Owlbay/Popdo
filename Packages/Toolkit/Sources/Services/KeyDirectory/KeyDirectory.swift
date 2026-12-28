import Contracts
import Darwin
import MenuKeys
import SystemKeys
import Words

/// 能力 `.keyDirectory`。把 Popdo 自己的、系统的、当前应用的键合成一份条目，判出冲突与盖住，按键反查。
/// 分三步要，前一步的快照交给后一步，不要两步同时进行。目录自己什么都不存。
@MainActor public protocol KeyDirectoryService: AnyObject {
    /// 第一步。只有自己的键、固定按键和快捷键中心现有的状态。同步，全在内存里：不读系统，不重新核对。
    func ownSnapshot() -> KeySnapshot
    /// 第二步。后台读系统快捷键、服务、App 快捷键，再让快捷键中心重新核对一次，然后并入、判出冲突。
    func addingSystem(to snapshot: KeySnapshot) async -> KeySnapshot
    /// 第三步，「当前应用」展开着才有。再读一个应用的菜单，换掉上次读到的。可取消；超时只有已读到的部分。
    /// 应用是本应用自己时不读，原样返回。
    /// - Parameter budget: 读菜单的上限。
    func adding(app pid: pid_t, named name: String, to snapshot: KeySnapshot, within budget: Duration) async -> KeySnapshot
    /// 自己的绑定变了：重取自己的键，用快照里已有的系统数据重判。不读系统，不重新核对。
    func refreshingOwn(in snapshot: KeySnapshot) -> KeySnapshot
    /// 服务开「服务」，其余开「快捷键」。到不了具体那一项，系统不支持。
    func openSystemSettings(for entry: KeyEntry)
}

extension KeyDirectoryService {
    /// 上限用平常的 1.5 秒。
    public func adding(app pid: pid_t, named name: String, to snapshot: KeySnapshot) async -> KeySnapshot {
        await adding(app: pid, named: name, to: snapshot, within: .milliseconds(1500))
    }
}

extension Capability where Service == any KeyDirectoryService {
    public static var keyDirectory: Self { Self("service.keyDirectory") }
}

/// 正式实现，全应用一份，由宿主登记。
@MainActor public final class KeyDirectoryCenter: KeyDirectoryService {
    private let own: @MainActor () -> OwnKeys, recheck: @MainActor () -> Void
    private let system: @Sendable () async -> SystemKeyList, menus: any MenuKeySource
    private let open: @MainActor (SystemKeySettings) -> Void

    /// - Parameters:
    ///   - own: 每次现取，不保存。
    ///   - recheck: 让快捷键中心把没注册上的键再试一次，已注册成功的不动。
    public convenience init(own: @escaping @MainActor () -> OwnKeys, recheck: @escaping @MainActor () -> Void) {
        self.init(own: own, recheck: recheck, system: { await SystemKeyReader().read() })
    }
    init(own: @escaping @MainActor () -> OwnKeys, recheck: @escaping @MainActor () -> Void, system: @escaping @Sendable () async -> SystemKeyList,
         menus: any MenuKeySource = SystemMenuKeys(), open: @escaping @MainActor (SystemKeySettings) -> Void = { $0.open() }) {
        self.own = own; self.recheck = recheck; self.system = system; self.menus = menus; self.open = open
    }

    public func ownSnapshot() -> KeySnapshot { KeySnapshot(own: own()) }

    public func addingSystem(to snapshot: KeySnapshot) async -> KeySnapshot {
        // 次序不能反：核对时要在主线程读一次保留键，在后台先读过一遍，它就从几十毫秒降到约 2 毫秒。
        let list = await system()
        recheck()
        return KeySnapshot(own: own(), others: KeyEntry.entries(from: list) + snapshot.entries.filter(\.isApp), reserved: list.reserved, hasSystem: true, app: snapshot.app)
    }

    public func adding(app pid: pid_t, named name: String, to snapshot: KeySnapshot, within budget: Duration) async -> KeySnapshot {
        guard pid != getpid() else { return snapshot }
        switch await menus.read(app: pid, within: budget) {
        case .loaded(let keys, let partial): return snapshot.replacing(app: .loaded(name: name, partial: partial), with: KeyEntry.entries(from: keys))
        case .needsPermission: return snapshot.replacing(app: .needsPermission, with: [])
        case .unreadable: return snapshot.replacing(app: .unreadable(name: name), with: [])
        }
    }

    public func refreshingOwn(in snapshot: KeySnapshot) -> KeySnapshot {
        KeySnapshot(own: own(), others: snapshot.entries.filter { !$0.isOwn }, reserved: snapshot.reserved, hasSystem: snapshot.hasSystem, app: snapshot.app)
    }

    public func openSystemSettings(for entry: KeyEntry) { open(entry.source == .service ? .services : .shortcuts) }
}

extension KeyEntry {
    fileprivate var isOwn: Bool {
        switch source {
        case .own, .fixed: true
        case .system, .service, .appShortcut, .reserved, .app: false
        }
    }
    static func entries(from list: SystemKeyList) -> [KeyEntry] {
        func entry(_ key: SystemKeyList.MenuKey, _ prefix: String, _ detail: String, _ source: Source) -> KeyEntry {
            KeyEntry(id: "\(prefix):\(key.id)", title: key.title, detail: detail, keys: [Keystroke(key.combo, globe: key.usesGlobe)], source: source)
        }
        return list.shortcuts.map {
            KeyEntry(id: "system:\($0.id)", title: $0.title, detail: $0.section, keys: [Keystroke($0.combo, globe: $0.usesGlobe)], source: .system(section: $0.section), searchNames: $0.searchNames)
        } + list.services.map { entry($0, "service", systemName("服务"), .service) } + list.appShortcuts.map { entry($0, "appShortcut", systemName("App 快捷键"), .appShortcut) }
    }
    /// 菜单项没有编号，用沿途各层菜单名、标题与键拼，重复的补序号：同一份菜单再读一遍，编号不变。
    static func entries(from keys: [MenuKey]) -> [KeyEntry] {
        var seen: [String: Int] = [:]
        return keys.map { key in
            let stroke = Keystroke(key.combo, globe: key.usesGlobe), id = "app:" + (key.path + [key.title, stroke.code]).joined(separator: "\u{1F}")
            let count = seen[id, default: 0]
            seen[id] = count + 1
            return KeyEntry(id: count == 0 ? id : "\(id)\u{1F}\(count + 1)", title: key.title, detail: key.menu, keys: [stroke], source: .app(menu: key.menu),
                            path: key.path, isEnabled: key.isEnabled)
        }
    }
}
