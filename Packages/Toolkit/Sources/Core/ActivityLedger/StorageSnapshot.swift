import Contracts
import Words

/// 占用空间组的一行：一个组件的一类数据。
public struct StorageRow: Identifiable, Equatable, Sendable {
    public struct ID: Hashable, Sendable {
        public let component: ComponentID, kind: DataClass
        public init(_ component: ComponentID, _ kind: DataClass) { self.component = component; self.kind = kind }
    }
    /// 删内容、清缓存、恢复片段各走各的路，没有「全部清除」。重置设置不在这一组，也不碰这里的数据。
    public enum Button: Equatable, Sendable {
        /// 以 `.settings` 入口发起组件自己的清除或恢复，问不问、保留什么由它定。
        case action(ActionID)
        /// 组件关着，路由不收它的动作：先走与功能页开关相同的开启，开成了再以 `.settings` 入口发起。
        case enableThenAction(ComponentID, ActionID)
        /// 问过之后关掉组件，删它的内容。
        case eraseContent(ComponentID)
        /// 不问，只停下实例，开关不动。
        case clearCache(ComponentID)
    }
    public var id: ID
    public var title: String, symbol: String, bytes: Int
    /// `button` 为 nil 时也没有字：片段没有能用的恢复动作，只列出大小。
    public var label: String?, button: Button?
    /// 按下去会删内容、先问一次的，画成红字。
    public var isDestructive = false
}

public enum StorageSnapshot {
    /// 按目录次序；没有数据的不列。
    /// - Parameters:
    ///   - usage: 各组件各类数据的字节数，由数据目录量好，同一个文件只计一次。
    ///   - enabled: 开着的组件。关着时组件自己的动作发起不了：清除走宿主的，恢复要先开启。
    public static func rows(usage: [ComponentID: [DataClass: Int]], enabled: Set<ComponentID>, catalog: Catalog) -> [StorageRow] {
        catalog.components.flatMap { component in
            var seen: Set<DataClass> = []
            return declarations(of: component).compactMap { data -> StorageRow? in
                // 同一类声明两次也只有一个目录，大小不能算两遍。
                guard seen.insert(data.kind).inserted, let bytes = usage[component.id]?[data.kind], bytes > 0 else { return nil }
                let (label, button, isDestructive) = action(for: data, of: component.id, isOn: enabled.contains(component.id), in: catalog)
                return StorageRow(id: .init(component.id, data.kind), title: data.title, symbol: catalog.symbol(of: component.id), bytes: bytes, label: label, button: button, isDestructive: isDestructive)
            }
        }
    }
    /// 只写了 `storedData` 的组件，整个目录算用户的内容。
    private static func declarations(of component: ComponentManifest) -> [DataDeclaration] {
        component.data.isEmpty && !component.storedData.isEmpty ? [DataDeclaration(kind: .content, title: component.title)] : component.data
    }
    private static func action(for data: DataDeclaration, of id: ComponentID, isOn: Bool, in catalog: Catalog) -> (String?, StorageRow.Button?, isDestructive: Bool) {
        /// 编号冲突的动作已被隔离，声明里却还留着它的编号；撞上宿主保留的编号时，目录查到的是宿主的动作，所以连归属一起认。
        func usable(_ action: ActionID?) -> ActionID? {
            action.flatMap { catalog.owner(of: $0) == id && catalog.action($0)?.entries.contains(.settings) == true ? $0 : nil }
        }
        switch data.kind {
        case .recovery:
            guard let recover = usable(data.recover) else { return (nil, nil, false) }
            return (tr("恢复…"), isOn ? .action(recover) : .enableThenAction(id, recover), false)
        case .content, .cache:
            if isOn, let clear = usable(data.clear) { return (tr("清除…"), .action(clear), true) }
            return data.kind == .content ? (tr("清除…"), .eraseContent(id), true) : (tr("清除"), .clearCache(id), false)
        }
    }
}
