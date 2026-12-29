import AppKit
import CommandHold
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
        log.append("菜单 \(pid) \(name)" + (budget == .milliseconds(1500) ? "" : " \(budget.components.seconds) 秒"))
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
        try? await Task.sleep(for: .seconds(60))      // 只等取消。短了的话，机器忙时会在停用之前自己先结束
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
    /// 每次上屏时多大。
    private(set) var appearances: [CGSize] = []
    override func appear() { isShown = true; appearances.append(frame.size) }
    /// 装作在这样一块屏幕上：1440 × 900，菜单栏高 30。
    var room = CGRect(x: 0, y: 0, width: 1440, height: 870)
    override func findRoom() -> CGRect { room }
    override func close() { isShown = false; super.close() }
}

/// 装作开着拼音输入法：按键不直接上屏，先成为组词中的「jie」。不碰这台电脑上真的输入法。
final class ComposingEditor: NSTextView {
    override func keyDown(with event: NSEvent) { setMarkedText("jie", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)) }
}

/// 长按 ⌘ 的替身：按下与松开由测试说。与正式的一样，开始与结束成对，显示期间撤销会当场补一个结束。
@MainActor final class FakeCommandHold: CommandHoldSource {
    private var watchers: [(id: Int, body: @MainActor (CommandHold) -> Void, hasBegun: Bool)] = []
    /// 来过几个订阅者。
    private(set) var visits = 0
    var count: Int { watchers.count }
    func watch(_ body: @escaping @MainActor (CommandHold) -> Void) -> Subscription {
        visits += 1
        let id = visits
        watchers.append((id, body, false))
        return Subscription { [weak self] in
            guard let self, let index = watchers.firstIndex(where: { $0.id == id }) else { return }
            let gone = watchers.remove(at: index)
            if gone.hasBegun { gone.body(.ended) }
        }
    }
    func press() { for index in watchers.indices { watchers[index].hasBegun = true; watchers[index].body(.began) } }
    func release() { for index in watchers.indices where watchers[index].hasBegun { watchers[index].hasBegun = false; watchers[index].body(.ended) } }
}

/// 真实的路由、运行时与组件，目录、前台应用、面板上屏是假的。
@MainActor final class Desk {
    /// 收尾的时限放宽：各套件并行抢主线程，默认的 200 毫秒会误报。比 `StubbornGate` 的 3 秒短，没取消照样看得出来。
    let bench = Bench([PluginManifest(id: "shortcuts", title: "查快捷键", components: [MapComponent.manifest])], types: [MapComponent.self], grace: .seconds(2))
    let directory: FakeDirectory, component: MapComponent, commandHold = FakeCommandHold()
    var hosts: HostFakes { bench.fakes }
    /// 0.3 秒到了没有由测试说了算，不给就永远不到。
    var clock: Gate?
    init(_ directory: FakeDirectory, front: FrontApp? = canvas, without missing: Set<CapabilityID> = [], gate: (any PermissionGate)? = nil) throws {
        _ = NSApplication.shared
        self.directory = directory
        bench.addHostServices(without: gate == nil ? missing : missing.union([Capability.permissions.id]))
        if let gate { bench.capabilities.register(.permissions) { _ in gate } }
        bench.capabilities.register(.keyDirectory) { _ in directory }
        if !missing.contains(Capability.commandHold.id) { bench.capabilities.register(.commandHold) { [commandHold] _ in commandHold } }
        _ = try bench.runtime.activate("shortcuts.map")
        component = try #require(bench.instance(MapComponent.self))
        component.makePanel = { [weak self] model in
            let clock = self?.clock
            model.sleep = { _ in if let clock { await clock.wait() } else { try await Task.sleep(for: .seconds(3600)) } }
            return PretendPanel(model: model)
        }
        component.front = { front }
    }
    /// 打开，并等整表出来。
    @discardableResult func open(waiting: Bool = true) async throws -> MapModel {
        try await bench.run("shortcuts.map.show")
        let model = try model
        if waiting { #expect(await eventually { model.stage == .sheet && !model.isReading }) }
        return model
    }
    var panel: PretendPanel { get throws { try #require(component.panel as? PretendPanel) } }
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
/// - Parameter deeper: 顶层菜单下面的各层子菜单。
func menu(_ title: String, _ menu: String, _ deeper: String..., on combo: KeyCombo, globe: Bool = false, isEnabled: Bool = true) -> KeyEntry {
    let path = [menu] + deeper
    return KeyEntry(id: "app:\((path + [title]).joined(separator: "/"))", title: title, detail: menu, keys: [Keystroke(combo, globe: globe)], source: .app(menu: menu), path: path, isEnabled: isEnabled)
}

extension MapModel {
    var groups: [MapGroup] { (list?.front ?? []) + (list?.rest ?? []) }
    /// 照组的次序，不管在不在查找。
    var allRows: [MapRow] { groups.flatMap(\.rows) }
    func row(_ name: String) -> MapRow? { allRows.first { $0.name == name } }
    /// 组标题写成「# 系统」，下面是各行。
    var lines: [String] { groups.flatMap { ($0.title.map { ["# \($0)"] } ?? []) + $0.rows.map(\.name) } }
    /// 命中的，照组的次序。
    var found: [String] { allRows.filter { hits?.contains($0.id) == true }.map(\.name) }
    func pick(_ name: String) throws { select(try #require(row(name), "没有「\(name)」").id) }
    var selectedName: String? { selected?.name }
    /// 一行在第几栏，说明占的也算。
    func column(of name: String) -> Int? {
        let id = row(name)?.id
        return layout.columns.firstIndex { $0.items.contains { $0.kind == .row(id ?? "") } }.map { $0 + layout.reserved }
    }
}
