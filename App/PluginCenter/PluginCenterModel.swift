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
    case setup(String)
    case failure(ActionID, String)

    /// 出了问题，而不只是还没授权、没配置。
    var isFault: Bool { switch self { case .permission, .setup: false; default: true } }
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
    let isSuspended: Bool

    var isRunning: Bool { switch state { case .live, .stopping, .releaseFailed: true; case .off, .idle: false } }
    /// 旧实例没放干净就不能再开（MOD-03）。
    var canSwitch: Bool { switch state { case .stopping, .releaseFailed: false; default: !isBusy } }
    var statusText: String {
        switch state {
        case .releaseFailed: return "释放失败"
        case .stopping: return "正在停止"
        case .off: return "已停用"
        case .live: return task.map { "正在执行「\($0)」" } ?? "运行中"
        case .idle:
            if isSuspended { return "恢复模式中暂停" }
            if issues.contains(where: { if case .permission = $0 { true } else { false } }) { return "需授权" }
            if issues.contains(where: { if case .setup = $0 { true } else { false } }) { return "待配置" }
            return "待命"
        }
    }
}
struct PluginRow: Identifiable, Equatable {
    let id: PluginID, title: String, symbol: String
    var components: [ComponentRow]
    let isOn: Bool
    /// 单组件插件只显示一个开关。看清单里有几个，不看筛选后剩几个。
    let isSingle: Bool
    let canSwitch: Bool
    /// 关着时，再次打开会启用谁；空即要先勾选。
    let reopening: [String]
}

/// 正在占用的一份资源。
struct PluginHolding: Identifiable, Equatable {
    let id: UUID, label: String, bytes: Int, sharedWith: [String], stage: Ledger.Stage
}

/// 宿主自己的一项偏好，读不出来时也在插件中心提示。
struct HostPreference: Identifiable {
    let id: ComponentID, title: String
    /// 重置后立即把当前状态存回去。
    let saveCurrent: @MainActor () -> Void
}

/// 插件中心的状态与操作。只在页面显示时跟随变化，关掉即停（A30）。
@MainActor @Observable final class PluginCenterModel {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部", enabled = "已启用", running = "运行中", attention = "需处理"
        var id: Self { self }
    }
    enum RowID: Hashable { case plugin(PluginID), component(ComponentID) }

    private(set) var plugins: [PluginRow] = []
    private(set) var damagedHostItems: [ComponentID] = []
    /// 打开着详情的那个组件的占用；没有详情开着时为空，也不去读。
    private(set) var holdings: [PluginHolding] = []
    /// 打开着详情的组件在本机存了多少；还没读到时为 nil。何时重算由这里决定，页面只读结果：
    /// 靠页面的 `task(id:)` 触发的话，同一帧里连变几次，后面的会被丢掉且不再补。
    private(set) var dataBytes: Int?
    /// 向用户要过的权限，给没给都算。
    private var asked: Set<Permission> = []
    /// 占着资源的组件：正在用麦克风、录屏，或后台还在干活。
    private var occupying: Set<ComponentID> = []
    private var recheck: Task<Void, Never>?
    var filter = Filter.all { didSet { dropHiddenSelection() } }
    var query = "" { didSet { dropHiddenSelection() } }
    /// 只会是看得见的行：空格、回车直接作用于它，不能动到用户看不见的功能。
    var selection: RowID?
    /// 详情的导航路径，最多一层。
    var path: [ComponentID] = [] { didSet { if path != oldValue { refresh() } } }
    /// 首次打开、又没有默认项的插件，等用户勾选。
    var choosing: PluginRow?

    let catalog: Catalog, hostItems: [HostPreference]
    let hotkeys: HotkeyCenter
    /// 去快捷键设置并定位到某个组件。由设置窗口接上。
    @ObservationIgnored var openShortcuts: (ComponentID) -> Void = { _ in }
    var isRecovering: Bool { runtime.recovering }
    private let runtime: PluginRuntime, center: any CommandCenter, ledger: Ledger
    private let vault: PreferenceVault, data: DataVault, permissions: any PermissionAccess
    private let ask: PluginCenterDialogs.Ask
    private var busy: Set<ComponentID> = []
    private var failures: [ComponentID: (action: ActionID, error: ActionError)] = [:]
    private var granted: Set<Permission> = []
    private var ongoing: Set<InvocationID> = []
    /// 上次重算数据大小时，打开着的组件是什么样。
    private var measured: (id: ComponentID, state: ComponentState, isBusy: Bool)?
    private var measuring: Task<Void, Never>?
    private var subscription: Subscription?
    private var activation: (any NSObjectProtocol)?
    var isWatching: Bool { subscription != nil }

    init(runtime: PluginRuntime, center: any CommandCenter, ledger: Ledger, vault: PreferenceVault, data: DataVault,
         permissions: any PermissionAccess, hotkeys: HotkeyCenter, hostItems: [HostPreference], ask: @escaping PluginCenterDialogs.Ask) {
        self.runtime = runtime; self.center = center; self.ledger = ledger; self.vault = vault; self.data = data
        self.permissions = permissions; self.hotkeys = hotkeys; self.hostItems = hostItems; self.ask = ask
        catalog = runtime.catalog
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
        holdings = []
        measured = nil; dataBytes = nil; measuring?.cancel()
        recheck?.cancel()
    }
    /// 查询授权要问系统，录制期间每次进度都会触发刷新，所以单独读。
    private func readPermissions() {
        granted = Set(catalog.components.flatMap(\.permissions.keys)).filter(permissions.isGranted)
    }
    private func refresh() {
        guard isWatching else { return }
        let fresh = catalog.plugins.map(row(for:))
        if fresh != plugins { plugins = fresh; dropHiddenSelection() }
        let damaged = hostItems.map(\.id).filter { vault.damaged.contains($0) || vault.hasBackup($0) }
        if damaged != damagedHostItems { damagedHostItems = damaged }
        readActivity()
        readHoldings()
        let running = Set(center.sessions.filter { $0.component == path.last }.map(\.id))
        let hasFinished = !ongoing.isSubset(of: running)
        ongoing = running
        remeasureIfNeeded(hasFinished: hasFinished)
    }
    /// 打开详情、开关状态或忙碌变化、动作结束之后数据可能变了；会话的进度不算，免得反复遍历目录。
    /// 不看「正在执行」这个文字：一闪而过的动作前后都一样。
    private func remeasureIfNeeded(hasFinished: Bool) {
        let now = path.last.flatMap(row).map { (id: $0.id, state: $0.state, isBusy: $0.isBusy) }
        let isSame = now?.id == measured?.id && now?.state == measured?.state && now?.isBusy == measured?.isBusy
        guard hasFinished || !isSame else { return }
        if now?.id != measured?.id { dataBytes = nil }
        measured = now
        measuring?.cancel()   // 先开始的可能后算完，取消后它的结果不再写入
        guard let id = now?.id, catalog.component(id)?.storedData.isEmpty == false else { return }
        measuring = Task { [weak self, data] in
            let bytes = await data.bytes(of: id)
            if !Task.isCancelled { self?.dataBytes = bytes }
        }
    }
    private func readHoldings() {
        let fresh = path.last.map { id in
            ledger.entries(of: id).map { entry in
                PluginHolding(id: entry.id, label: entry.label, bytes: entry.bytes,
                              sharedWith: Set(entry.holders.map(\.component)).subtracting([id]).sorted().map(title(of:)), stage: entry.stage)
            }.sorted { ($0.label, $0.id.uuidString) < ($1.label, $1.id.uuidString) }
        } ?? []
        if fresh != holdings { holdings = fresh }
    }
    private func row(for plugin: PluginManifest) -> PluginRow {
        let rows = plugin.components.map(row(for:)), isOn = rows.contains(where: \.isOn)
        let next = isOn ? [] : runtime.switches.selection(opening: plugin)
        return PluginRow(id: plugin.id, title: plugin.title, symbol: plugin.symbol, components: rows, isOn: isOn, isSingle: rows.count == 1,
                         canSwitch: rows.count == 1 ? rows[0].canSwitch : rows.allSatisfy { !$0.isBusy && $0.state != .stopping }, reopening: plugin.components.filter { next.contains($0.id) }.map(\.title))
    }
    private func row(for component: ComponentManifest) -> ComponentRow {
        let id = component.id, isOn = runtime.switches.enabled.contains(id)
        return ComponentRow(id: id, title: component.title, summary: component.summary, isOn: isOn, state: runtime.state(of: id),
                            task: center.sessions.last { $0.component == id }?.action.title,
                            issues: issues(of: component, isOn: isOn), isBusy: busy.contains(id), isSuspended: isRecovering)
    }
    private func issues(of component: ComponentManifest, isOn: Bool) -> [PluginIssue] {
        let id = component.id
        var issues: [PluginIssue] = []
        if case .releaseFailed(let text) = runtime.state(of: id) { issues.append(.releaseFailed(text)) }
        if vault.damaged.contains(id) || vault.hasBackup(id) { issues.append(.preferences(backedUp: vault.hasBackup(id))) }
        guard isOn else { return issues }
        let needed = Set(component.actions.flatMap(\.permissions))
        issues += Permission.allCases.filter { needed.contains($0) && !granted.contains($0) }.map(PluginIssue.permission)
        var texts: Set<String> = []
        for case .needsSetup(let text)? in component.actions.map(reason(for:)) where texts.insert(text).inserted { issues.append(.setup(text)) }
        if case .failed(_, let text)? = failures[id]?.error { issues.append(.failure(failures[id]!.action, text)) }
        return issues
    }

    // MARK: 读取

    func row(_ id: ComponentID) -> ComponentRow? { plugins.lazy.flatMap(\.components).first { $0.id == id } }
    func plugin(of id: ComponentID) -> PluginRow? { plugins.first { $0.components.contains { $0.id == id } } }
    func title(of id: ComponentID) -> String { catalog.component(id)?.title ?? (id == .host ? catalog.host.title : id.rawValue) }
    /// 按筛选与关键词留下的行。命中插件名时，它的组件全部留下。
    var visiblePlugins: [PluginRow] {
        plugins.compactMap { plugin in
            var plugin = plugin
            plugin.components.removeAll { !matchesFilter($0) || !matchesQuery($0.id, in: plugin.title) }
            return plugin.components.isEmpty ? nil : plugin
        }
    }
    private func dropHiddenSelection() {
        let isVisible = switch selection {
        case .plugin(let id): visiblePlugins.contains { $0.id == id }
        case .component(let id): visiblePlugins.contains { !$0.isSingle && $0.components.contains { $0.id == id } }
        case nil: true
        }
        if !isVisible { selection = nil }
    }
    var showsConflicts: Bool { query.isEmpty && (filter == .all || filter == .attention) }
    private func matchesFilter(_ row: ComponentRow) -> Bool {
        switch filter {
        case .all: true
        case .enabled: row.isOn
        case .running: row.isRunning
        case .attention: !row.issues.isEmpty
        }
    }
    /// 与命令搜索同一套匹配：名称、别名、拼音都认。
    private func matchesQuery(_ id: ComponentID, in plugin: String) -> Bool {
        guard let component = catalog.component(id) else { return false }
        let name = ActionDescriptor(id: "", title: component.title, aliases: [plugin])
        return !CommandSearch.rank([name] + component.actions.filter { !$0.entries.isEmpty }, query: query).isEmpty
    }
    /// 动作现在为什么用不了，与各入口同一处判断。组件自己没启用时不逐条重复。
    func reason(for action: ActionDescriptor) -> ActionError? {
        guard let entry = action.entries.contains(.menu) ? .menu : action.entries.min() else { return nil }
        return center.availability(of: action.id, kind: nil, from: entry)
    }
    /// 动作的快捷键，与设置页同一份绑定。不能设快捷键的动作返回 nil。
    func shortcut(of action: ActionDescriptor) -> (text: String, spoken: String)? {
        guard hotkeys.isBindable(action) else { return nil }
        guard let combo = hotkeys.bindings[action.id]?.combo else { return ("未设快捷键", "未设快捷键") }
        return if case .conflicted = hotkeys.state(of: action.id) { ("\(combo.displayText) 未生效", "快捷键 \(combo.spokenText)，未生效") }
            else { (combo.displayText, "快捷键 \(combo.spokenText)") }
    }
    /// 由别的组件提供的能力，以及现在有没有。宿主自带的服务总在，不列出。
    func partners(of component: ComponentManifest) -> [(title: String, isRequired: Bool, isOn: Bool)] {
        let required = component.actions.reduce(into: Set<CapabilityID>()) { $0.formUnion($1.requires) }
        return component.declaredCapabilities.sorted().compactMap { id in
            let providers = catalog.components.filter { $0.provides.contains(id) && $0.id != component.id }
            guard !providers.isEmpty else { return nil }
            return (providers.map(\.title).joined(separator: "或"), required.contains(id), providers.contains { runtime.admission(of: $0.id) == nil })
        }
    }
    func isGranted(_ permission: Permission) -> Bool { granted.contains(permission) }
    func lastFailure(of id: ComponentID) -> (action: String, error: ActionError)? {
        failures[id].map { (catalog.action($0.action)?.title ?? $0.action.rawValue, $0.error) }
    }
    func hasPreferences(_ component: ComponentManifest) -> Bool {
        component.declaredCapabilities.contains(Capability.preferences.id) && vault.hasSaved(component.id)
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
    /// 有进行中的任务或占着资源。与 `ComponentRow.isRunning` 不同：只是载入了不算。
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
            await run(ids, "没有打开「\(plugin.title)」") { [self] () throws(ActionError) in
                if try !runtime.enable(plugin: id) { choosing = row(for: plugin) }
            }
        } else {
            await run(ids, "没有停用「\(plugin.title)」") { [runtime] () throws(ActionError) in try await runtime.disable(plugin: id) }
        }
    }
    func setComponent(_ id: ComponentID, on: Bool) async {
        await run([id], "没有\(on ? "打开" : "停用")「\(title(of: id))」") { [runtime] () throws(ActionError) in
            if on { try runtime.enable([id]) } else { try await runtime.disable([id]) }
        }
    }
    /// 勾选窗里选好的组件。
    func open(_ ids: Set<ComponentID>) async {
        choosing = nil
        await run(ids, "没有打开") { [runtime] () throws(ActionError) in try runtime.enable(ids) }
    }
    func retryRelease(_ id: ComponentID) async {
        await run([id], "") { [runtime] () throws(ActionError) in try await runtime.release(id) }
    }
    /// 清数据：先列范围，确认后停用，停干净了才删（PLG-04）。
    func eraseData(_ id: ComponentID) async {
        guard let component = catalog.component(id), !busy.contains(id) else { return }
        let bytes = await data.bytes(of: id)
        guard await ask(PluginCenterDialogs.erase(component, bytes: bytes, isOn: runtime.switches.enabled.contains(id))) == .alertFirstButtonReturn else { return }
        await run([id], "没有清除「\(component.title)」的数据", reportsRelease: true) { [runtime, data] () throws(ActionError) in
            try await runtime.disable([id])
            try await data.erase(id)
        }
    }
    /// 只重置偏好，内容与开关不变。
    func resetPreferences(_ id: ComponentID) async {
        guard !busy.contains(id) else { return }
        let name = title(of: id), title = "「\(name)」的偏好"
        guard await ask(PluginCenterDialogs.reset(name)) == .alertFirstButtonReturn else { return }
        await run([id], "没有重置\(title)", reportsRelease: true) { [runtime, vault] () throws(ActionError) in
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
        refresh()
    }
    func openSettings(_ permission: Permission) { permissions.openSettings(permission) }

    /// 由统一的失败出口转来。没启用、入口不符不是组件的毛病，不记。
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

    /// - Parameter reportsRelease: 开关旁边就写着「释放失败」与重试，不再弹窗；清数据、重置因此没做成则要说明。
    private func run(_ ids: Set<ComponentID>, _ failed: String, reportsRelease: Bool = false,
                     _ work: () async throws(ActionError) -> Void) async {
        guard busy.isDisjoint(with: ids) else { return }
        busy.formUnion(ids); refresh()
        var failure: ActionError?
        do throws(ActionError) { try await work() } catch { failure = error }
        busy.subtract(ids)
        for id in ids where !runtime.switches.enabled.contains(id) { failures[id] = nil }
        refresh()
        switch failure {
        case nil, .cancelled: return
        case .failed(.release, let text):
            if reportsRelease { _ = await ask(PluginCenterDialogs.failure(failed, "\(text)。功能已停用，数据和偏好没有改动。请先重新释放，再试一次。")) }
        case .busy(let id?, _):
            _ = await ask(PluginCenterDialogs.failure(failed, "「\(title(of: id))」上次还没有停干净，请先重新释放。"))
        case .busy(nil, _): _ = await ask(PluginCenterDialogs.failure(failed, "正在退出 MacToolkit。"))
        case let error?: _ = await ask(PluginCenterDialogs.failure(failed, FailureNotice.text(for: error, in: catalog)))
        }
    }
}
