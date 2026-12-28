import AppKit
import Contracts
import KeyDirectory
@testable import Look
@testable import ShortcutsMap
import Testing
import ToolkitTestSupport

/// 快捷键目录替身：条目全是虚构的，判断是正式那一套。记下被要了什么，可以停在半路。
@MainActor final class FakeDirectory: KeyDirectoryService {
    var own: OwnKeys, system: [KeyEntry], reserved: Set<KeyCombo>, menu: [KeyEntry]
    /// 读菜单的结果；nil 即读到 `menu`。
    var outcome: AppKeys?
    var systemGate: Gate?, menuGate: Gate?
    private(set) var log: [String] = [], opened: [KeyEntry] = []
    init(_ global: [OwnKey] = [], fixed: [FixedKey] = [], system: [KeyEntry] = [], reserved: Set<KeyCombo> = [], menu: [KeyEntry] = []) {
        own = OwnKeys(global: global, fixed: fixed); self.system = system; self.reserved = reserved; self.menu = menu
    }
    func ownSnapshot() -> KeySnapshot { log.append("自己的"); return KeySnapshot(own: own) }
    func addingSystem(to snapshot: KeySnapshot) async -> KeySnapshot {
        log.append("系统的")
        await systemGate?.wait()
        return KeySnapshot(own: own, others: system, reserved: reserved, hasSystem: true, app: snapshot.app)
    }
    func adding(app pid: pid_t, named name: String, to snapshot: KeySnapshot, within budget: Duration) async -> KeySnapshot {
        log.append("菜单 \(pid) \(name)")
        await menuGate?.wait()
        let app = outcome ?? .loaded(name: name, partial: false)
        if case .loaded = app { return KeySnapshot(own: own, others: system + menu, reserved: reserved, hasSystem: true, app: app) }
        return KeySnapshot(own: own, others: system, reserved: reserved, hasSystem: true, app: app)
    }
    func refreshingOwn(in snapshot: KeySnapshot) -> KeySnapshot { snapshot }
    func openSystemSettings(for entry: KeyEntry) { opened.append(entry) }
    var reads: Int { log.count { $0.hasPrefix("菜单") } }
}

/// 只认 Task 取消、不认租约的权限替身：没人取消就过一会儿自己结束，用例失败而不是卡住。
@MainActor final class StubbornGate: PermissionGate {
    let changes = ChangeSignal()
    private(set) var asked = 0, wasCancelled = false
    func isGranted(_ permission: Permission) -> Bool { false }
    func wasAsked(_ permission: Permission) -> Bool { false }
    func request(_ permission: Permission) async throws(ActionError) -> Bool {
        asked += 1
        try? await Task.sleep(for: .seconds(3))
        wasCancelled = Task.isCancelled
        throw .cancelled
    }
}

/// 自以为显示了的面板，从不上屏。
final class PretendPanel: MapPanel {
    private var isShown = false
    override var isVisible: Bool { isShown }
    /// 从不上屏就拿不到键盘，这里装作拿到了。
    var hasKeyboard = true
    override var isKeyWindow: Bool { isShown && hasKeyboard }
    /// 查找框换用的编辑器，装作开着输入法。
    var editor: NSTextView?
    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? { if let editor, object as? NSTextField === field { editor } else { super.fieldEditor(createFlag, for: object) } }
    override func appear() { isShown = true }
    override func close() { isShown = false; super.close() }
}

/// 装作开着拼音输入法：按键不直接上屏，先成为组词中的「jie」。不碰这台电脑上真的输入法。
final class ComposingEditor: NSTextView {
    override func keyDown(with event: NSEvent) { setMarkedText("jie", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)) }
}

/// 真实的路由、运行时与组件，目录、前台应用、面板上屏是假的。
@MainActor final class Desk {
    /// 收尾的时限放宽：各套件并行抢主线程，默认的 200 毫秒会误报。比 `StubbornGate` 的 3 秒短，没取消照样看得出来。
    let bench = Bench([PluginManifest(id: "shortcuts", title: "查快捷键", components: [MapComponent.manifest])], types: [MapComponent.self], grace: .seconds(2))
    let directory: FakeDirectory, component: MapComponent
    var hosts: HostFakes { bench.fakes }
    /// - Parameter expanded: 没存过时展开哪些组。多数用例不关心菜单，先收着「当前应用」；传 nil 用正式的默认。
    init(_ directory: FakeDirectory, front: FrontApp? = canvas, expanded: Set<MapGroup>? = [.own], without missing: Set<CapabilityID> = [], gate: (any PermissionGate)? = nil) throws {
        _ = NSApplication.shared
        self.directory = directory
        bench.addHostServices(without: gate == nil ? missing : missing.union([Capability.permissions.id]))
        if let gate { bench.capabilities.register(.permissions) { _ in gate } }
        bench.capabilities.register(.keyDirectory) { _ in directory }
        _ = try bench.runtime.activate("shortcuts.map")
        component = try #require(bench.instance(MapComponent.self))
        component.makePanel = { PretendPanel(model: $0) }
        component.front = { front }
        if let expanded { component.firstExpanded = expanded }
    }
    /// 打开，并等系统那一步并进来。
    @discardableResult func open(waiting: Bool = true) async throws -> MapModel {
        try await bench.run("shortcuts.map.show")
        let model = try model
        if waiting { #expect(await eventually { model.snapshot?.hasSystem == true && !model.isReading }) }
        return model
    }
    var panel: MapPanel { get throws { try #require(component.panel) } }
    var model: MapModel { get throws { try panel.model } }
}

let canvas = FrontApp(pid: 4242, name: "画板", icon: nil)

// 键码：0 是 A，1 是 S，3 是 F，8 是 C，9 是 V，19 是 2，38 是 J，40 是 K，45 是 N，125 是 ↓。
let down = KeyCombo(125, .control), save = KeyCombo(1, [.control, .command]), area = KeyCombo(0, [.control, .command]), jay = KeyCombo(38, [.control, .command])

func own(_ title: String, _ combo: KeyCombo, _ state: OwnKey.State = .active, aliases: [String] = []) -> OwnKey {
    OwnKey(id: ActionID("demo.\(title)"), title: title, aliases: aliases, symbol: "camera", combo: combo, state: state)
}
func fixed(_ title: String, _ place: String, _ combos: KeyCombo...) -> FixedKey { FixedKey(id: ActionID("fixed.\(title)"), title: title, scope: ScopeID(place), place: place, combos: combos) }
func system(_ title: String, _ combo: KeyCombo, _ section: String = "调度中心", globe: Bool = false) -> KeyEntry {
    KeyEntry(id: "system:\(title)", title: title, detail: section, keys: [Keystroke(combo, globe: globe)], source: .system(section: section))
}
func service(_ title: String, _ combo: KeyCombo) -> KeyEntry { KeyEntry(id: "service:\(title)", title: title, detail: "服务", keys: [Keystroke(combo)], source: .service) }
func menu(_ title: String, _ menu: String, _ combo: KeyCombo, globe: Bool = false) -> KeyEntry {
    KeyEntry(id: "app:\(title)", title: title, detail: menu, keys: [Keystroke(combo, globe: globe)], source: .app(menu: menu))
}

extension MapModel {
    var rows: [MapRow] { items.compactMap(\.row) }
    func row(_ title: String) -> MapRow? { rows.first { $0.title == title } }
    /// 列表从上到下写了什么。组标题写成「› 系统 41」或「⌄ Popdo 5」。
    var lines: [String] {
        items.map { item in
            switch item.body {
            case .title(let name, let count, let isOpen, let isReading): ["\(isOpen ? "⌄" : "›") \(name)", count.map(String.init), isReading ? "…" : nil].compactMap(\.self).joined(separator: " ")
            case .row(let row, _): row.title
            case .tail: MapList.blind
            }
        }
    }
    func pick(_ title: String) throws { select(try #require(row(title), "没有「\(title)」").id) }
    var selectedTitle: String? { selected?.row?.title }
    /// 选中那一格的上边在屏幕上的位置。
    var selectedTop: CGFloat? { items.firstIndex { $0.id == selection }.map { items[..<$0].reduce(MapLayout.padding) { $0 + $1.height } - offset } }
}
