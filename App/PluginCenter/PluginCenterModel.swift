import ActivityLedger
import AppKit
import AppWords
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
    /// 有自己开关的组件；公共部分没有组件行，也不算进组件数。
    var components: [ComponentRow]
    var shared: [ComponentRow] = []
    var all: [ComponentRow] { shared + components }
    let isOn: Bool
    /// 单组件插件只显示一个开关。
    let isSingle: Bool
    let canSwitch: Bool
}

/// 宿主自己的一项设置，读不出来时在「功能」总页提示。
struct HostPreference: Identifiable {
    /// `damaged` 是读不出来时说的整句：名称放进英文句子里，大小写不一样。
    let id: ComponentID, title: String, damaged: String
    /// 重置后立即把当前状态存回去。
    let saveCurrent: @MainActor () -> Void
}

/// 打开设置时要停在一页里的哪儿，那一页出现或已经开着时取走。
struct SettingsLanding: Equatable {
    let page: String
    var component: ComponentID?, anchor: String?, argument: String?
    /// 「服务」页用：要添加的服务类型编号，空是 `anchor` 那个用途的全部类型；nil 是不添加。
    var adding: [String]?
}
extension ComponentManifest {
    /// 离了就用不成的权限。同一项既必需又可选时算必需。
    var requiredPermissions: Set<Permission> { Set(permissions.keys).subtracting(optionalPermissions).union(actions.flatMap(\.permissions)) }
    /// 问过、仍没给，而开着的它离不了的权限。没问过的不算：用到时会问。
    /// 侧栏、功能页与菜单栏图标都照它算；怎么查授权由各处定：设置里读存着的一份，菜单栏现查。
    func deniedPermissions(isOn: Bool, wasAsked: (Permission) -> Bool, isGranted: (Permission) -> Bool) -> [Permission] {
        guard isOn else { return [] }
        let needed = requiredPermissions
        return Permission.allCases.filter { needed.contains($0) && wasAsked($0) && !isGranted($0) }
    }
    /// 「清除数据」会清掉的几样，写在确认框里。没录完的片段不在其中：清除从不碰它。
    var erasable: [String] { storedData.isEmpty ? data.filter { $0.kind != .recovery }.map(\.title) : storedData }
}

/// 功能的状态与操作，设置各页与侧栏共用。只在设置窗口开着时跟随变化，关掉即停（A30）。
@MainActor @Observable final class PluginCenterModel {
    private(set) var plugins: [PluginRow] = []
    private(set) var damagedHostItems: [ComponentID] = []
    /// 向用户要过的权限，给没给都算。
    private var asked: Set<Permission> = []
    /// 自己报了问题的组件，如目录离线的「文件」。
    private var troubled: Set<ComponentID> = []
    /// 占着资源的组件：正在用麦克风、录屏，或后台还在干活。
    private var occupying: Set<ComponentID> = []
    /// 首次打开、又没有默认项的插件，等用户勾选。
    var choosing: PluginRow?
    /// 等目标页来取。
    var landing: SettingsLanding?

    /// 设置区、开启前确认、维护与后台恢复，由设置的登记接上；没接时只动开关。
    struct Wiring {
        var sections: [SettingsSection] = []
        var beforeEnable: [ComponentID: @MainActor (SettingsContext) async -> Bool] = [:]
        /// 每次新造一个，用完由取的一方 `close()`。
        var context: @MainActor (ComponentID) -> SettingsContext? = { _ in nil }
        var hold: @MainActor (Set<ComponentID>) -> Subscription = { _ in Subscription() }
        var settle: @MainActor (Set<ComponentID>) async -> Bool = { _ in true }
        var resume: @MainActor (Set<ComponentID>) -> Void = { _ in }
    }
    @ObservationIgnored var wiring = Wiring()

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
    private var occupancy: Subscription?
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
        occupancy = ledger.changes.observe { [weak self] in self?.readOccupying() }   // 放掉占用、后台工作结束都不经过会话
        // 用户去系统设置改完授权再回来。
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.readPermissions(); self?.refresh() }
        }
        readPermissions(); refresh()
    }
    func stop() {
        subscription?.cancel(); subscription = nil
        activation.map(NotificationCenter.default.removeObserver); activation = nil
        occupancy?.cancel(); occupancy = nil
    }
    /// 查询授权要问系统，录制期间每次进度都会触发刷新，所以单独读。
    private func readPermissions() {
        granted = Set(catalog.components.flatMap(\.permissions.keys)).filter(permissions.isGranted)
    }
    /// 刚请求完权限：本应用没有离开过前台，等不到上面那次通知。
    func permissionsChanged() { readPermissions(); refresh() }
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
        let rows = plugin.components.filter { !$0.isShared }.map(row(for:)), shared = plugin.components.filter(\.isShared).map(row(for:)), isSingle = rows.count == 1
        // 公共部分没放干净时，关着的功能开不了。
        let canSwitch = (rows + shared).allSatisfy { isSingle ? $0.canSwitch : !$0.isBusy && $0.state != .stopping }
        return PluginRow(id: plugin.id, title: plugin.title, symbol: plugin.symbol, components: rows, shared: shared,
                         isOn: rows.contains(where: \.isOn), isSingle: isSingle, canSwitch: canSwitch)
    }
    private func row(for component: ComponentManifest) -> ComponentRow {
        let id = component.id, isOn = runtime.isOn(id)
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
        let needed = component.requiredPermissions
        issues += Permission.allCases.filter { needed.contains($0) && !granted.contains($0) }.map(PluginIssue.permission)
        if case .failed(_, let text)? = failures[id]?.error { issues.append(.failure(failures[id]!.action, text)) }
        return issues
    }

    // MARK: 读取

    func row(_ id: ComponentID) -> ComponentRow? { plugins.lazy.flatMap(\.all).first { $0.id == id } }
    func title(of id: ComponentID) -> String { catalog.component(id)?.title ?? (id == .host ? catalog.host.title : id.rawValue) }
    /// 由别的组件提供的能力，以及现在有没有。宿主自带的服务总在，不列出。
    func partners(of component: ComponentManifest) -> [(id: CapabilityID, title: String, isRequired: Bool, isOn: Bool)] {
        let required = component.actions.reduce(into: Set<CapabilityID>()) { $0.formUnion($1.requires) }
        return component.declaredCapabilities.sorted().compactMap { id in
            let providers = catalog.components.filter { $0.provides.contains(id) && $0.id != component.id }
            guard !providers.isEmpty else { return nil }
            return (id, Words.either(providers.map(\.title)), required.contains(id), providers.contains { runtime.admission(of: $0.id) == nil })
        }
    }
    func lastFailure(of id: ComponentID) -> (action: String, error: ActionError)? {
        failures[id].map { (catalog.action($0.action)?.title ?? $0.action.rawValue, $0.error) }
    }
    func usage(of id: ComponentID) async -> [DataClass: Int] { await data.usage(of: id) }
    /// 有开着的组件离不了这项权限。只当作可选用到的，给没给都不算需要处理。
    func requires(_ permission: Permission) -> Bool {
        catalog.components.contains { runtime.isOn($0.id) && $0.requiredPermissions.contains(permission) }
    }

    // MARK: 功能页

    private func readActivity() {
        let everAsked = Set(catalog.components.flatMap(\.permissions.keys)).filter(permissions.wasAsked)
        if everAsked != asked { asked = everAsked }
        let reported = Set(center.activities.filter { if case .attention = $0.activity.state { true } else { false } }.map(\.component))
        if reported != troubled { troubled = reported }
        readOccupying()
    }
    private func readOccupying() {
        let busy = ActivitySnapshot.occupants(in: ledger.entries())
        if busy != occupying { occupying = busy }
    }
    /// 有进行中的任务或占着资源，只是载入了不算。
    func isActive(_ row: ComponentRow) -> Bool { row.task != nil || occupying.contains(row.id) }
    func deniedPermissions(of row: ComponentRow) -> [Permission] {
        catalog.component(row.id)?.deniedPermissions(isOn: row.isOn, wasAsked: asked.contains, isGranted: granted.contains) ?? []
    }
    /// 功能页上的设置区，按登记的次序。
    func sections(of id: PluginID) -> [SettingsSection] { wiring.sections.filter { catalog.plugin(of: $0.component) == id } }
    /// 替功能页摆这个动作键帽的那一块。
    func section(placing action: ActionID) -> SettingsSection? {
        catalog.owner(of: action).flatMap(catalog.plugin(of:)).map(sections(of:))?.first { $0.actions.contains(action) }
    }
    /// 要停在 `page` 里的哪儿；取走就清掉。
    func takeLanding(on page: String) -> SettingsLanding? {
        guard let landing, landing.page == page else { return nil }
        self.landing = nil
        return landing
    }
    func needsAttention(_ row: ComponentRow) -> Bool {
        row.issues.contains(where: \.isFault) || !deniedPermissions(of: row).isEmpty || troubled.contains(row.id)
    }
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
        if on {
            let ids = runtime.switches.selection(opening: plugin)
            if !ids.isEmpty { await open(ids, name: plugin.title) } else if busy.isDisjoint(with: plugin.components.map(\.id)) { choosing = row(for: plugin) }
        } else {
            await run(Set(plugin.components.map(\.id)), tr("没有关闭「\(plugin.title)」"), closing: plugin.title) { [runtime] () throws(ActionError) in try await runtime.disable(plugin: id) }
        }
    }
    /// 公共部分没有自己的开关，开它就是开所在的功能。
    func setComponent(_ id: ComponentID, on: Bool) async {
        if catalog.component(id)?.isShared == true { if on, let plugin = catalog.plugin(of: id) { await setPlugin(plugin, on: true) } } else if on {
            await open([id])
        } else {
            await run([id], tr("没有关闭「\(title(of: id))」"), closing: title(of: id)) { [runtime] () throws(ActionError) in try await runtime.disable([id]) }
        }
    }
    /// 页面上的开关与空格都用它：轮到执行时才看现在是开是关，连按的两下排着队也各算各的。这时已不能开关的不做，与停用的开关一致。
    func togglePlugin(_ id: PluginID) async {
        guard let row = plugins.first(where: { $0.id == id }), row.canSwitch else { return }
        await setPlugin(id, on: !row.isOn)
    }
    func toggleComponent(_ id: ComponentID) async {
        guard let row = row(id), row.canSwitch else { return }
        await setComponent(id, on: !row.isOn)
    }
    /// 开启只有这一个入口：组件与整功能的开关、总页、勾选窗、首次打开窗、搜索里的「去开启」都走它（E7）。
    /// 先等关着时的维护退出，再逐个问开启前确认；没答应的那个不开，其余照开。
    /// - Parameter name: 没开成时提示里写谁；不给就用组件名，有几个时不写。
    /// - Parameter agreed: 用 `agrees(to:)` 问过的，照那时的答复落实，不再问第二遍。
    /// - Returns: 是否全都开着了。
    @discardableResult func open(_ ids: Set<ComponentID>, name: String? = nil, agreed known: [ComponentID: Consent] = [:]) async -> Bool {
        choosing = nil
        let closed = ids.filter { !runtime.isOn($0) }
        guard !closed.isEmpty else { return true }
        let name = name ?? (closed.count == 1 ? title(of: closed.first!) : nil)
        // 公共部分跟着一起变成开着，它的维护也要先退出。
        let shared = closed.compactMap(catalog.plugin(of:)).compactMap(catalog.plugin).flatMap(\.components).filter(\.isShared).map(\.id)
        await run(closed, name.map { tr("没有开启「\($0)」") } ?? tr("没有开启")) { [self] () throws(ActionError) in
            try await whileSettled(closed.union(shared), else: tr("正在清理到期内容，稍后再开启")) { () throws(ActionError) in
                var agreed = closed
                for id in closed.sorted() { if await !confirms(id, known[id]) { agreed.remove(id) } }
                if !agreed.isEmpty { try runtime.enable(agreed) }
            }
        }
        return ids.allSatisfy(runtime.isOn)
    }
    /// 只问，不开也不落实。首次打开窗在勾选的当下就问，取消就不勾；没答应返回 nil。
    func agrees(to id: ComponentID) async -> Consent? {
        guard let ask = wiring.beforeEnable[id] else { return Consent() }
        var consent: Consent?
        await run([id], tr("没有开启「\(title(of: id))」")) { [self] () throws(ActionError) in
            try await whileSettled([id], else: tr("正在清理到期内容，稍后再开启")) { () throws(ActionError) in if let context = wiring.context(id) { consent = await Consent.rehearse(context, ask) } }
        }
        return consent
    }
    /// 没登记确认的直接开。登记了却造不出上下文，就问不了用户，不能替他答应。
    private func confirms(_ id: ComponentID, _ consent: Consent?) async -> Bool {
        guard let ask = wiring.beforeEnable[id] else { return true }
        guard let context = wiring.context(id) else { return false }
        defer { context.close() }
        if let consent { return await consent.settle(context, ask) }
        return await ask(context)
    }
    /// 关着时的维护也在动这些数据：不让它再开始，并等正在做的退出。
    private func whileSettled(_ ids: Set<ComponentID>, else reason: String, _ work: () async throws(ActionError) -> Void) async throws(ActionError) {
        let hold = wiring.hold(ids)
        defer { hold.cancel() }
        guard await wiring.settle(ids) else { throw .failed(.internalError, reason) }
        try await work()
    }
    /// 停下实例、不动开关。做没做成都要接着干活：开关还开着。
    private func whileStopped(_ id: ComponentID, _ work: () async throws(ActionError) -> Void) async throws(ActionError) {
        try await runtime.stop([id])
        defer { center.changes.send(); wiring.resume([id]) }   // 开着的设置区手里还是旧的，让它们重读
        try await work()
    }
    /// 首次打开窗里开着、所属功能还关着的。
    func closed(in changes: [ActionID: HotkeyBinding?]) -> Set<ComponentID> {
        Set(changes.compactMap { id, binding in binding.flatMap { _ in catalog.owner(of: id) } }.filter { $0 != .host && !runtime.isOn($0) && catalog.component($0)?.isShared == false })
    }

    func retryRelease(_ id: ComponentID) async {
        await run([id], "") { [self] () throws(ActionError) in
            try await runtime.release(id)
            if runtime.isOn(id) { wiring.resume([id]) }
        }
    }
    /// 从设置里发起组件自己的动作。`.settings` 入口的失败路由只记不弹窗，由这里说明；别的入口路由已经说过。
    /// - Parameter failed: 提示的标题；不给就用动作自己的。
    func start(_ action: ActionID, from entry: EntryID = .settings, failed: String? = nil) async {
        do throws(ActionError) { _ = try await center.start(Invocation(action: action, source: entry)).value.get() } catch {
            switch error {
            case .cancelled, .failed(.told, _): break   // 用户自己取消，或它已经在自己的界面里说过
            case _ where entry != .settings: break
            default: _ = await ask(PluginCenterDialogs.failure(failed ?? FailureNotice.title(for: action, in: catalog), FailureNotice.text(for: error, in: catalog, action: action)))
            }
        }
    }
    /// 清数据：先列范围，确认后关闭，停干净了才删（PLG-04）。公共部分关不掉，停下实例删完再继续。
    func eraseData(_ id: ComponentID) async {
        guard let component = catalog.component(id), !busy.contains(id) else { return }
        let failed = tr("没有清除「\(component.title)」的数据")
        // 开着、又自己写了清除动作的：怎么问、留下什么由它定（E5）。动作用不了时走下面宿主的，与占用空间组同一个判断。
        if runtime.admission(of: id) == nil, let clear = (component.data.first { $0.kind == .content } ?? component.data.first { $0.kind == .cache })?.clear,
           catalog.owner(of: clear) == id, catalog.action(clear)?.entries.contains(.settings) == true { return await start(clear, failed: failed) }
        let bytes = await data.usage(of: id).filter { $0.key != .recovery }.values.reduce(0, +), isShared = component.isShared
        guard await ask(PluginCenterDialogs.erase(component, bytes: bytes, isOn: !isShared && runtime.isOn(id))) == .alertFirstButtonReturn else { return }
        await run([id], failed, closing: component.title, reportsRelease: true) { [self] () throws(ActionError) in
            try await whileSettled([id], else: tr("正在清理到期内容，稍后再清除")) { () throws(ActionError) in
                if isShared { return try await whileStopped(id) { () throws(ActionError) in try await data.erase(id) } }
                try await runtime.disable([id])
                defer { center.changes.send() }
                try await data.erase(id)
            }
        }
    }
    /// 缓存能再生成，不用确认，开关也不动。有会话在跑就不做：它正在写的内容也在缓存里，停下实例会中断它。
    func clearCache(_ id: ComponentID) async {
        await run([id], tr("没有清除「\(title(of: id))」的缓存"), closing: title(of: id), reportsRelease: true) { [self] () throws(ActionError) in
            try await whileSettled([id], else: tr("正在清理到期内容，稍后再清除")) { () throws(ActionError) in
                // 等维护退出期间也可能刚开始录，所以到要停的这一刻才查。按钮此时已经停用，不另弹提示。
                if center.sessions.contains(where: { $0.component == id }) { throw .cancelled }
                try await whileStopped(id) { () throws(ActionError) in try await data.erase(id, kind: .cache) }
            }
        }
    }
    /// 只重置设置，内容与开关不变。
    func resetPreferences(_ id: ComponentID) async {
        guard !busy.contains(id) else { return }
        let name = title(of: id)
        guard await ask(PluginCenterDialogs.reset(id, name)) == .alertFirstButtonReturn else { return }
        await run([id], tr("没有重置「\(name)」的设置"), closing: name, reportsRelease: true) { [self] () throws(ActionError) in
            // 正在运行的实例手里还有旧值，不先停下，它下次保存就会写回来。
            try await whileStopped(id) { () throws(ActionError) in vault.reset(id) }
        }
    }
    func resetHostPreference(_ item: HostPreference) async {
        guard await ask(PluginCenterDialogs.reset(tr("重置\(item.title.spacedBefore)？"), keeps: tr("原来那份读不出来的数据会删掉，现在显示的状态保留。"))) == .alertFirstButtonReturn else { return }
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
    ///   - reportsRelease: 开关旁边就写着原因与「重试」，不再弹窗；清数据、清缓存、重置因此没做成则要说明。
    private func run(_ ids: Set<ComponentID>, _ failed: String, closing name: String = "", reportsRelease: Bool = false,
                     _ work: () async throws(ActionError) -> Void) async {
        guard busy.isDisjoint(with: ids) else { return }
        busy.formUnion(ids); refresh()
        var failure: ActionError?
        await PluginCenterDialogs.$occasion.withValue(.closing(name)) {
            do throws(ActionError) { try await work() } catch { failure = error }
        }
        busy.subtract(ids)
        for id in ids where !runtime.isOn(id) { failures[id] = nil }
        refresh()
        switch failure {
        case nil, .cancelled: return
        case .failed(.release, let text):
            guard reportsRelease else { return }
            _ = await ask(PluginCenterDialogs.failure(failed, ids.contains(where: runtime.isOn) ? tr("\(text)。数据和设置没有改动。先点「重试」，再试一次。")
                : tr("\(text)。功能已关闭，数据和设置没有改动。先点「重试」，再试一次。")))
        case .busy(let id?, _):
            _ = await ask(PluginCenterDialogs.failure(failed, tr("「\(title(of: id))」还没有停干净，先点「重试」。")))
        case .busy(nil, _): _ = await ask(PluginCenterDialogs.failure(failed, tr("正在退出。")))
        case let error?: _ = await ask(PluginCenterDialogs.failure(failed, FailureNotice.text(for: error, in: catalog)))
        }
    }
}
