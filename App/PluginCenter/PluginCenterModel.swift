import AppKit
import Contracts
import Hotkeys
import PluginRuntime

/// 需要用户处理的事，一项一行。
enum PluginIssue: Hashable {
    case releaseFailed(String)
    /// 原设置读不出来。`backedUp`：已经用新值保存过，原数据另存着。
    case preferences(backedUp: Bool)
    case permission(Permission)
    case failure(ActionID, String)

    /// 出了问题，而不只是还没授权。
    var isFault: Bool { if case .permission = self { false } else { true } }
}

/// 列表里的一个组件。只由描述与运行状态算出，不持有也不创建实例（MOD-01）。
struct ComponentRow: Identifiable, Equatable {
    let id: ComponentID, title: String, summary: String
    let isOn: Bool, state: ComponentState
    /// 正在执行的动作名称。
    let task: String?
    let issues: [PluginIssue]
    /// 正在开关、清除或重置，等它结束。
    let isBusy: Bool

    /// 旧实例没放干净就不能再开（MOD-03）。
    var canSwitch: Bool { switch state { case .stopping, .releaseFailed: false; default: !isBusy } }
}
struct PluginRow: Identifiable, Equatable {
    let id: PluginID, title: String, symbol: String
    var components: [ComponentRow]
    let isOn: Bool
    /// 单组件插件只显示一个开关。
    let isSingle: Bool
    let canSwitch: Bool
}

/// 宿主自己的一项设置，读不出来时在「功能」总页提示。
struct HostPreference: Identifiable {
    let id: ComponentID, title: String
    /// 重置后立即把当前状态存回去。
    let saveCurrent: @MainActor () -> Void
}

/// 功能的状态与操作，设置各页与侧栏共用。只在设置窗口开着时跟随变化，关掉即停（A30）。
@MainActor @Observable final class PluginCenterModel {
    private(set) var plugins: [PluginRow] = []
    private(set) var damagedHostItems: [ComponentID] = []
    /// 向用户要过的权限，给没给都算。
    private var asked: Set<Permission> = []
    /// 占着资源的组件：正在用麦克风、录屏，或后台还在干活。
    private var occupying: Set<ComponentID> = []
    private var recheck: Task<Void, Never>?
    /// 首次打开、又没有默认项的插件，等用户勾选。
    var choosing: PluginRow?

    let catalog: Catalog, hostItems: [HostPreference]
    let hotkeys: HotkeyCenter
    /// 重置了一项宿主设置之后。它不经过运行时，菜单栏图标不会自己知道。
    @ObservationIgnored var onHostReset: () -> Void = {}
    var isRecovering: Bool { runtime.recovering }
    private let runtime: PluginRuntime, center: any CommandCenter, ledger: Ledger
    private let vault: PreferenceVault, data: DataVault, permissions: any PermissionAccess
    private let ask: PluginCenterDialogs.Ask
    private var busy: Set<ComponentID> = []
    private var failures: [ComponentID: (action: ActionID, error: ActionError)] = [:]
    private var granted: Set<Permission> = []
    private var subscription: Subscription?
    private var activation: (any NSObjectProtocol)?
    var isWatching: Bool { subscription != nil }

    init(runtime: PluginRuntime, center: any CommandCenter, ledger: Ledger, vault: PreferenceVault, data: DataVault,
         permissions: any PermissionAccess, hotkeys: HotkeyCenter, hostItems: [HostPreference], ask: @escaping PluginCenterDialogs.Ask) {
        self.runtime = runtime; self.center = center; self.ledger = ledger; self.vault = vault; self.data = data
        self.permissions = permissions; self.hotkeys = hotkeys; self.hostItems = hostItems; self.ask = ask
        catalog = runtime.catalog
        readDamaged()   // 启动时要据此决定先开哪扇窗，那时还没有页面
    }

    // MARK: 跟随变化

    func start() {
        guard !isWatching else { return }
        subscription = center.changes.observe { [weak self] in self?.refresh() }
        // 用户去系统设置改完授权再回来。
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.readPermissions(); self?.refresh() }
        }
        readPermissions(); refresh()
    }
    func stop() {
        subscription?.cancel(); subscription = nil
        activation.map(NotificationCenter.default.removeObserver); activation = nil
        recheck?.cancel()
    }
    /// 查询授权要问系统，录制期间每次进度都会触发刷新，所以单独读。
    private func readPermissions() {
        granted = Set(catalog.components.flatMap(\.permissions.keys)).filter(permissions.isGranted)
    }
    private func refresh() {
        guard isWatching else { return }
        let fresh = catalog.plugins.map(row(for:))
        if fresh != plugins { plugins = fresh }
        readDamaged()
        readActivity()
    }
    private func readDamaged() {
        let damaged = hostItems.map(\.id).filter { vault.damaged.contains($0) || vault.hasBackup($0) }
        if damaged != damagedHostItems { damagedHostItems = damaged }
    }
    private func row(for plugin: PluginManifest) -> PluginRow {
        let rows = plugin.components.map(row(for:)), isOn = rows.contains(where: \.isOn)
        return PluginRow(id: plugin.id, title: plugin.title, symbol: plugin.symbol, components: rows, isOn: isOn, isSingle: rows.count == 1,
                         canSwitch: rows.count == 1 ? rows[0].canSwitch : rows.allSatisfy { !$0.isBusy && $0.state != .stopping })
    }
    private func row(for component: ComponentManifest) -> ComponentRow {
        let id = component.id, isOn = runtime.switches.enabled.contains(id)
        return ComponentRow(id: id, title: component.title, summary: component.summary, isOn: isOn, state: runtime.state(of: id),
                            task: center.sessions.last { $0.component == id }?.action.title,
                            issues: issues(of: component, isOn: isOn), isBusy: busy.contains(id))
    }
    private func issues(of component: ComponentManifest, isOn: Bool) -> [PluginIssue] {
        let id = component.id
        var issues: [PluginIssue] = []
        if case .releaseFailed(let text) = runtime.state(of: id) { issues.append(.releaseFailed(text)) }
        if vault.damaged.contains(id) || vault.hasBackup(id) { issues.append(.preferences(backedUp: vault.hasBackup(id))) }
        guard isOn else { return issues }
        let needed = Set(component.actions.flatMap(\.permissions))
        issues += Permission.allCases.filter { needed.contains($0) && !granted.contains($0) }.map(PluginIssue.permission)
        if case .failed(_, let text)? = failures[id]?.error { issues.append(.failure(failures[id]!.action, text)) }
        return issues
    }

    // MARK: 读取

    func row(_ id: ComponentID) -> ComponentRow? { plugins.lazy.flatMap(\.components).first { $0.id == id } }
    func title(of id: ComponentID) -> String { catalog.component(id)?.title ?? (id == .host ? catalog.host.title : id.rawValue) }
    /// 由别的组件提供的能力，以及现在有没有。宿主自带的服务总在，不列出。
    func partners(of component: ComponentManifest) -> [(title: String, isRequired: Bool, isOn: Bool)] {
        let required = component.actions.reduce(into: Set<CapabilityID>()) { $0.formUnion($1.requires) }
        return component.declaredCapabilities.sorted().compactMap { id in
            let providers = catalog.components.filter { $0.provides.contains(id) && $0.id != component.id }
            guard !providers.isEmpty else { return nil }
            return (providers.map(\.title).joined(separator: "或"), required.contains(id), providers.contains { runtime.admission(of: $0.id) == nil })
        }
    }
    func lastFailure(of id: ComponentID) -> (action: String, error: ActionError)? {
        failures[id].map { (catalog.action($0.action)?.title ?? $0.action.rawValue, $0.error) }
    }
    func bytes(of id: ComponentID) async -> Int { await data.bytes(of: id) }

    // MARK: 功能页

    private func readActivity() {
        let everAsked = Set(catalog.components.flatMap(\.permissions.keys)).filter(permissions.wasAsked)
        if everAsked != asked { asked = everAsked }
        readOccupying()
    }
    private func readOccupying() {
        // 图像在账本上带着大小，只占内存，不算「占着资源」：钉着一张贴图不是在运行。
        let busy = Set(ledger.entries().filter { $0.bytes == 0 }.flatMap(\.holders).map(\.component))
        if busy != occupying { occupying = busy }
        // 账本放掉占用时不通知，后台工作结束也不经过会话：还占着就过一秒再看一次，放干净了就不看。
        recheck?.cancel()
        recheck = busy.isEmpty ? nil : Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.readOccupying() }
        }
    }
    /// 有进行中的任务或占着资源，只是载入了不算。
    func isActive(_ row: ComponentRow) -> Bool { row.task != nil || occupying.contains(row.id) }
    /// 问过、仍没给，而这个组件要用的权限。没问过的不算，用到时会问。
    func deniedPermissions(of row: ComponentRow) -> [Permission] {
        row.issues.compactMap { if case .permission(let permission) = $0, asked.contains(permission) { permission } else { nil } }
    }
    func needsAttention(_ row: ComponentRow) -> Bool { row.issues.contains(where: \.isFault) || !deniedPermissions(of: row).isEmpty }
    /// 组件没写图标时用功能的。
    func symbol(of id: ComponentID) -> String {
        if let symbol = catalog.component(id)?.symbol, !symbol.isEmpty { return symbol }
        return catalog.plugin(of: id).flatMap(catalog.plugin)?.symbol ?? ""
    }
    /// 最近一次没完成的原因。缺权限不在这里说：那是现在的状态，另有提示，允许之后也不该还留着。
    func failureReason(of id: ComponentID) -> String? {
        guard let failure = failures[id] else { return nil }
        if case .needsPermission = failure.error { return nil }
        return FailureNotice.text(for: failure.error, in: catalog, action: failure.action)
    }

    // MARK: 操作

    func setPlugin(_ id: PluginID, on: Bool) async {
        guard let plugin = catalog.plugin(id) else { return }
        let ids = Set(plugin.components.map(\.id))
        if on {
            await run(ids, "没有开启「\(plugin.title)」") { [self] () throws(ActionError) in
                if try !runtime.enable(plugin: id) { choosing = row(for: plugin) }
            }
        } else {
            await run(ids, "没有关闭「\(plugin.title)」", closing: plugin.title) { [runtime] () throws(ActionError) in try await runtime.disable(plugin: id) }
        }
    }
    func setComponent(_ id: ComponentID, on: Bool) async {
        await run([id], "没有\(on ? "开启" : "关闭")「\(title(of: id))」", closing: title(of: id)) { [runtime] () throws(ActionError) in
            if on { try runtime.enable([id]) } else { try await runtime.disable([id]) }
        }
    }
    /// 勾选窗里选好的组件。
    func open(_ ids: Set<ComponentID>) async {
        choosing = nil
        await run(ids, "没有开启") { [runtime] () throws(ActionError) in try runtime.enable(ids) }
    }
    func retryRelease(_ id: ComponentID) async {
        await run([id], "") { [runtime] () throws(ActionError) in try await runtime.release(id) }
    }
    /// 清数据：先列范围，确认后关闭，停干净了才删（PLG-04）。
    func eraseData(_ id: ComponentID) async {
        guard let component = catalog.component(id), !busy.contains(id) else { return }
        let bytes = await data.bytes(of: id)
        guard await ask(PluginCenterDialogs.erase(component, bytes: bytes, isOn: runtime.switches.enabled.contains(id))) == .alertFirstButtonReturn else { return }
        await run([id], "没有清除「\(component.title)」的数据", closing: component.title, reportsRelease: true) { [runtime, data] () throws(ActionError) in
            try await runtime.disable([id])
            try await data.erase(id)
        }
    }
    /// 只重置设置，内容与开关不变。
    func resetPreferences(_ id: ComponentID) async {
        guard !busy.contains(id) else { return }
        let name = title(of: id)
        guard await ask(PluginCenterDialogs.reset(name)) == .alertFirstButtonReturn else { return }
        await run([id], "没有重置「\(name)」的设置", closing: name, reportsRelease: true) { [runtime, vault] () throws(ActionError) in
            // 正在运行的实例手里还有旧值，不先停下，它下次保存就会写回来。
            let isLive = runtime.liveInstance(of: id) != nil, wasOn = runtime.switches.enabled.contains(id)
            if isLive { try await runtime.disable([id]) }
            vault.reset(id)
            if isLive, wasOn { try runtime.enable([id]) }
        }
    }
    func resetHostPreference(_ item: HostPreference) async {
        guard await ask(PluginCenterDialogs.reset(item.title, keeps: "原来那份读不出来的数据会删掉，现在显示的状态保留。")) == .alertFirstButtonReturn else { return }
        vault.reset(item.id)
        item.saveCurrent()
        readDamaged()
        onHostReset()
    }
    func openSettings(_ permission: Permission) { permissions.openSettings(permission) }

    /// 由统一的失败出口转来。没开启、入口不符不是组件的毛病，不记。
    func record(_ action: ActionID, _ error: ActionError) {
        guard let id = catalog.owner(of: action), id != .host else { return }
        switch error {
        case .cancelled, .disabled, .notAccepted: return
        default: failures[id] = (action, error); refresh()
        }
    }
    /// 同一动作后来成功了，先前的失败就不再需要处理。
    func recordSuccess(_ action: ActionID) {
        if let id = catalog.owner(of: action), failures[id]?.action == action { clearFailure(of: id) }
    }
    func clearFailure(of id: ComponentID) { failures[id] = nil; refresh() }

    /// - Parameters:
    ///   - closing: 要关掉的功能或组件的名称，有几项没保存时写在窗上。
    ///   - reportsRelease: 开关旁边就写着原因与「重试」，不再弹窗；清数据、重置因此没做成则要说明。
    private func run(_ ids: Set<ComponentID>, _ failed: String, closing name: String = "", reportsRelease: Bool = false,
                     _ work: () async throws(ActionError) -> Void) async {
        guard busy.isDisjoint(with: ids) else { return }
        busy.formUnion(ids); refresh()
        var failure: ActionError?
        await PluginCenterDialogs.$occasion.withValue(.closing(name)) {
            do throws(ActionError) { try await work() } catch { failure = error }
        }
        busy.subtract(ids)
        for id in ids where !runtime.switches.enabled.contains(id) { failures[id] = nil }
        refresh()
        switch failure {
        case nil, .cancelled: return
        case .failed(.release, let text):
            if reportsRelease { _ = await ask(PluginCenterDialogs.failure(failed, "\(text)。功能已关闭，数据和设置没有改动。先点「重试」，再试一次。")) }
        case .busy(let id?, _):
            _ = await ask(PluginCenterDialogs.failure(failed, "「\(title(of: id))」还没有停干净，先点「重试」。"))
        case .busy(nil, _): _ = await ask(PluginCenterDialogs.failure(failed, "正在退出。"))
        case let error?: _ = await ask(PluginCenterDialogs.failure(failed, FailureNotice.text(for: error, in: catalog)))
        }
    }
}
