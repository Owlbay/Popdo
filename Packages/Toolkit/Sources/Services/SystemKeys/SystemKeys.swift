import AppKit
import Contracts

/// 系统设置「键盘快捷键」里现在生效的键，分成四类：它们谁先收到各不相同，不能混在一起。
/// 每个键是 `combo` 加 `usesGlobe`：🌐⌃F 与 ⌃F 是两个键，比较时两样都要比。
public struct SystemKeyList: Sendable, Equatable {
    /// 有名称的系统快捷键。列在这里的都已开启，关掉的、没有键的不出现。
    public struct Shortcut: Sendable, Equatable, Identifiable {
        /// 系统给它的编号，改键后不变。
        public let id: Int
        /// 跟系统语言，用户要拿它去系统设置里找。
        public let title: String
        /// 系统设置左栏的那一组，如「调度中心」。
        public let section: String
        public let combo: KeyCombo
        public let usesGlobe: Bool
        /// 名称与分类在其他语言里的叫法，由编号定。
        public var searchNames: SearchNames { SystemKeyTable.searchNames[id] ?? SearchNames() }
        public init(id: Int, title: String, section: String, combo: KeyCombo, usesGlobe: Bool) {
            self.id = id; self.title = title; self.section = section; self.combo = combo; self.usesGlobe = usesGlobe
        }
    }
    /// 服务，或用户为「所有应用」加的 App 快捷键。
    public struct MenuKey: Sendable, Equatable, Identifiable {
        /// 在各自那一类里不重复。
        public let id: String
        public let title: String
        public let combo: KeyCombo
        public let usesGlobe: Bool
        public init(id: String, title: String, combo: KeyCombo, usesGlobe: Bool) {
            self.id = id; self.title = title; self.combo = combo; self.usesGlobe = usesGlobe
        }
    }

    public var shortcuts: [Shortcut]
    /// 系统占着、但名单里没有的键，都不带地球仪键。与 `shortcuts` 里不带地球仪键的合起来，就是录入快捷键时会拦下的那一批。
    public var reserved: Set<KeyCombo>
    public var services: [MenuKey]
    public var appShortcuts: [MenuKey]
    public init(shortcuts: [Shortcut] = [], reserved: Set<KeyCombo> = [], services: [MenuKey] = [], appShortcuts: [MenuKey] = []) {
        self.shortcuts = shortcuts; self.reserved = reserved; self.services = services; self.appShortcuts = appShortcuts
    }
}

/// 只读。每次现读，不缓存、不监听，什么时候读由调用方决定。不需要任何授权。
public struct SystemKeyReader: Sendable {
    private let source: any SystemKeySource
    private let layout: @MainActor @Sendable () -> KeyLayout
    public init() { self.init(source: LiveSystemKeys(), layout: KeyLayout.current) }
    init(source: any SystemKeySource, layout: @escaping @MainActor @Sendable () -> KeyLayout) { self.source = source; self.layout = layout }

    /// 首次要几十毫秒，所以总在后台读，没有同步的入口。只有键盘布局回主线程取：系统只许在那里问。
    @concurrent public func read() async -> SystemKeyList {
        let layout = await layout(), enabled = source.enabledKeys()
        let shortcuts = SystemKeyList.shortcuts(enabled: enabled, changes: source.keyChanges())
        return SystemKeyList(shortcuts: shortcuts,
                             reserved: SystemKeyList.reserved(enabled: enabled, named: shortcuts),
                             services: SystemKeyList.services(source.services(), changes: source.serviceChanges(), layout: layout),
                             appShortcuts: SystemKeyList.appShortcuts(source.appShortcuts(), layout: layout))
    }
}

/// 系统设置里的落点。到不了具体某一项，系统不支持。
public enum SystemKeySettings: String, Sendable {
    case shortcuts = "Shortcuts", services = "Services"
    /// 地址只写在这里。没有真的打开过，能不能落到这一处留给 K14 核对。
    var url: URL { URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?\(rawValue)")! }
    @MainActor public func open() { NSWorkspace.shared.open(url) }
}
