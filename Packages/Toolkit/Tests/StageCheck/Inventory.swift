import Contracts
import Foundation

/// `Verification/StageReports/combos.json`：规格里的 17 个组件、要人操作的固定组合、它们的输入与动作步数。
/// 哪些已经交付不写在这里，由 `Delivery` 从登记代码里读，交付一项功能时不必来改这个文件。
public struct Inventory: Codable, Sendable {
    public struct Component: Codable, Sendable {
        public var id: String, plugin: String, title: String, stage: String, isOnByDefault: Bool
        /// 第一个是拥有清单的目标，其余是只为它服务的目标。
        public var modules: [String]
    }
    /// 要单独构建、或要人照步骤操作的组合。
    public struct Fixed: Codable, Sendable {
        public var id: String, title: String
        /// 打开哪些组件；"recommended" 代表推荐配置里已交付的全部。
        public var enable: [String]
        /// 组件之外还要交付的目标，如独立索引。
        public var needs: [String]?
        /// 单独构建时留下的插件目标，不写就不用单独构建。
        public var keep: [String]?
        /// 单独构建时另外去掉的服务目标。
        public var without: [String]?
        /// 不用人操作也能测空闲，`run` 会跑；步骤照样要人做。
        public var isAutomatic: Bool?
        public var inputs: [String]
        public var steps: [String]
    }
    /// 合成的输入，同样的参数每次生成同样的内容。
    public struct Input: Codable, Sendable {
        public enum Kind: String, Codable, Sendable { case text, speech, files, video }
        public var id: String, kind: Kind
        public var text: String?
        public var voice: String?
        /// 语音的目标时长、视频的时长，秒。
        public var seconds: Double?
        public var count: Int?
        public var width: Int?, height: Int?, fps: Int?
    }
    /// 高频动作的步数（2.5 节）。一次组合键、一次连续拖动、一次点击各算一步。
    public struct Flow: Codable, Sendable {
        public var id: String, title: String, steps: [String], limit: Int, component: String
        /// 照这几步走完的应用测试；对应功能没交付时为 nil。
        public var test: String?
    }
    public var components: [Component]
    /// 没有开关、随插件在的公共部分，不单独成组合。
    public var shared: [String]
    public var fixed: [Fixed], inputs: [Input], flows: [Flow]

    /// 拥有清单的那个目标交付了，组件才算交付。
    public func isDelivered(_ component: String, _ modules: Set<String>) -> Bool { components.first { $0.id == component }.map { modules.contains($0.modules[0]) } ?? false }

    public init(contentsOf url: URL) throws { self = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url)) }
}

/// 一种开关组合。
public struct Combo: Sendable, Equatable {
    public var id: String, title: String
    public var enabled: [String]
    /// 工具自己跑不了的原因：没交付，或要人操作。
    public var blocked: String?
}
public enum Matrix {
    public static let recommended = "recommended", off = "off", emptyHost = "empty"
    /// 推荐、全关、空宿主、逐项只开一个组件、逐个只开一个插件，再加固定组合。只有一个组件的插件不另列：开它和开那个组件是同一回事。
    /// - Parameter delivered: 已交付的目标，来自 `Delivery`。
    public static func combos(_ inventory: Inventory, delivered: Set<String>) -> [Combo] {
        let recommendedIDs = inventory.components.filter { $0.isOnByDefault && inventory.isDelivered($0.id, delivered) }.map(\.id)
        var combos = [Combo(id: recommended, title: "推荐配置", enabled: recommendedIDs, blocked: recommendedIDs.isEmpty ? "推荐配置里的功能都没有交付" : nil),
                      Combo(id: off, title: "全部关闭", enabled: []),
                      Combo(id: emptyHost, title: "空宿主", enabled: [])]   // 另一份构建，插件代码都不在里面；与「全部关闭」之差就是插件带来的常驻成本
        for component in inventory.components {
            combos.append(Combo(id: "only." + component.id, title: "只开 \(component.title)", enabled: [component.id],
                                blocked: inventory.isDelivered(component.id, delivered) ? nil : "未交付（\(component.stage)）"))
        }
        for (plugin, members) in Dictionary(grouping: inventory.components, by: \.plugin).sorted(by: { $0.key < $1.key }) where members.count > 1 {
            let ready = members.map(\.id).filter { inventory.isDelivered($0, delivered) }
            combos.append(Combo(id: "plugin." + plugin, title: "只开整个 \(members[0].title.split(separator: " ")[0])（已交付 \(ready.count)/\(members.count)）", enabled: ready,
                                blocked: ready.isEmpty ? "未交付" : nil))
        }
        for fixed in inventory.fixed {
            let ids = fixed.enable.flatMap { $0 == recommended ? recommendedIDs : [$0] }
            let missing = ids.filter { !inventory.isDelivered($0, delivered) } + ((fixed.needs ?? []) + (fixed.keep ?? [])).filter { !delivered.contains($0) }
            combos.append(Combo(id: fixed.id, title: fixed.title, enabled: ids,
                                blocked: missing.isEmpty ? (fixed.isAutomatic == true ? nil : "要人照步骤操作") : "未交付：\(missing.joined(separator: "、"))"))
        }
        return combos
    }

    /// 让应用以某个组合启动的参数。走 `UserDefaults` 的命令行参数域：只对这一次启动有效，不写进任何人的偏好。主热键也由这里绑定，全新配置里它是空的。
    public static func launchArguments(enabling enabled: [String], of inventory: Inventory) -> [String] {
        func preference(_ json: [String: Any]) -> String {
            let payload = try! JSONSerialization.data(withJSONObject: json, options: .sortedKeys)
            let envelope = try! JSONSerialization.data(withJSONObject: ["version": 1, "payload": payload.base64EncodedString()], options: .sortedKeys)
            return "<" + envelope.map { String(format: "%02x", $0) }.joined() + ">"
        }
        // 每个组件都算见过，否则默认开着的会自己打开。
        let switches: [String: Any] = ["enabled": enabled, "known": inventory.components.map(\.id), "remembered": [String: [String]]()]
        let hotkeys: [String: Any] = ["host.search": ["combo": ["keyCode": Int(searchKey.keyCode), "modifiers": Int(searchKey.modifiers.rawValue)], "hold": false]]
        return ["-preferences.host.switches", preference(switches), "-preferences.host.hotkeys", preference(hotkeys), "-host.welcomed", "YES"]
    }
    /// ⌃⌘J，就是建议的搜索键。
    public static let searchKey = KeyCombo(38, [.control, .command])
}

/// 已交付的目标：登记文件导入了它，并且登记的名字列在 `Plugins.swift` 里。占位的登记什么都不导入。
public enum Delivery {
    public static func modules(in root: URL) throws -> Set<String> {
        let folder = root.appending(path: "App/Composition"), list = try String(contentsOf: folder.appending(path: "Plugins.swift"), encoding: .utf8)
        return ImportRule.swiftFiles(in: folder).filter { names(declaredIn: $0.text).contains { isListed($0, in: list) } }.reduce(into: []) { $0.formUnion(ImportRule.imports(of: $1.text)) }
    }
    /// 登记文件里的 `static let shot = Registration(…)` → shot。
    static func names(declaredIn text: String) -> [String] { text.matches(of: /static let (\w+)\s*(?::\s*Registration\s*)?=\s*Registration\(/).map { String($0.1) } }
    static func isListed(_ name: String, in list: String) -> Bool {
        list.split(separator: "\n").contains { !$0.trimmingPrefix(while: \.isWhitespace).hasPrefix("//") && $0.contains(try! Regex("\\.\(name)\\b")) }
    }
}

/// 登记前的整批检查。`Catalog` 只会隔离冲突的一方让应用照常启动，发布前一条都不该有。
public enum RegistrationCheck {
    /// - Parameter capabilities: 宿主登记的能力；组件互相提供的由清单里的 `provides` 得出。
    public static func problems(in catalog: Catalog, capabilities: Set<CapabilityID>) -> [String] {
        let provided = catalog.components.reduce(into: capabilities) { $0.formUnion($1.provides) }
        return catalog.conflicts.map { "\($0.reason.rawValue) \($0.id)：\($0.sources.joined(separator: "、"))" }
            + catalog.components.flatMap { component in
                component.actions.flatMap { action in action.requires.subtracting(provided).sorted().map { "\(component.id) 的 \(action.id) 需要 \($0)，没有人提供" } }
            }
    }
}
