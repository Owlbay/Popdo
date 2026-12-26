import Contracts
import CoreGraphics
import Words

/// 窗口布局：把别的应用的窗口放到分区里。只认调用带来的目标窗口，自己不找「当前窗口」，所以菜单、搜索、快捷键作用于同一扇（A33）。
public final class LayoutComponent: Component {
    static let sync: ActionID = "windows.sync", snapToggle: ActionID = "windows.snapToggle", panel: ActionID = "windows.panel"
    private nonisolated static let snapSymbol = "macwindow.and.cursorarrow"
    public nonisolated static let manifest = ComponentManifest(
        id: "windows.layout", title: name("窗口布局"), summary: tr("把窗口放到半屏、四角或三分之一"), enabledByDefault: false,
        actions: LayoutAction.allCases.map(\.descriptor) + [
            ActionDescriptor(id: "windows.snapToggle", title: name("拖动吸附"), aliases: synonyms("窗口吸附、拖到边缘"), symbol: snapSymbol, permissions: [.accessibility],
                             placement: .init(.more, 400, section: 6), isToggle: true),
            // 不写权限：没给时照样打开，在面板里说明。
            ActionDescriptor(id: "windows.panel", title: name("布局面板"), aliases: synonyms("布局面板、窗口布局"), symbol: "square.grid.2x2", usesTarget: true, placement: .init(.more, 410, section: 6)),
            // 开启后、启动后、设置改动后由宿主发起，不出现在任何界面上。
            ActionDescriptor(id: "windows.sync", title: name("窗口布局"), symbol: "rectangle.split.2x1", entries: [.resume, .settings]),
        ],
        optional: [Capability.handoff.id, Capability.preferences.id, Capability.notices.id, Capability.permissions.id,
                   Capability.systemEvents.id, Capability.curtain.id, Capability.captureProbe.id, Capability.prompts.id, Capability.layoutEnvironment.id, Capability.keyConflicts.id,
                   Capability.shortcuts.id, Capability.reveal.id],
        permissions: [.accessibility: tr("用来移动窗口，不读取屏幕。")],
        background: tr("开着拖动吸附时，留意鼠标的按下、拖动和松开。"),
        storedData: [tr("吸附方式、每个角和边的布局、间距、排除的应用")], symbol: "rectangle.split.2x1",
        surfaces: [.windowSnap, .windowPanel], resume: "windows.sync")

    private(set) var settings: LayoutSettings
    let engine: LayoutEngine
    /// 拖动吸附松手时先记下，紧接着的那次调用取走。
    var pendingDrop: PendingDrop?
    private let owner: Owner
    private var environment: LayoutEnvironment { engine.environment }
    private let handoff: (any ActionHandoff)?, preferences: (any Preferences)?, notices: (any Notices)?, permissions: (any PermissionGate)?, prompts: (any Prompts)?
    private let shortcuts: (any Shortcuts)?, reveal: (any Revealing)?
    /// 用户正在用的应用，本应用自己不算。只在有排除名单时跟随。
    private var front: AppIdentity?, frontWatch: Subscription?, permissionWatch: Subscription?
    private var isFrontExcluded = false { didSet { if oldValue != isFrontExcluded { handoff?.changes.send() } } }
    /// 有没有另一块屏可去：插拔时与上次比，变了才通知宿主。
    private var hadNeighbor = false, eventWatch: Subscription?
    /// 正在问「原来的屏幕已断开」的窗口。
    private var asking: Set<ScreenTarget.Window> = []
    /// 开着的面板；最近的一扇收起后还留着，关掉组件时等它没回来的查询。
    private(set) var panel: PanelModel?, recent: PanelModel?
    /// 再早的几扇没回来的查询，逐扇接在后面。
    private var leftover: Task<Void, Never>?
    private var allowing: Task<Void, Never>?
    /// 提示与面板上按下的布局；松手后发起的布局。
    private var follow: Task<Void, Never>?, dropping: Task<Void, Never>?

    private(set) var snapState = SnapState.off
    private let tracker: DragTracker, events: (any SystemEvents)?, curtain: Curtain?, captures: CaptureProbe?
    /// 只在吸附开着时听。
    private var snapWatches: [Subscription] = []

    public init(context: ComponentContext) throws(ActionError) {
        owner = context.owner
        handoff = try? context.service(.handoff); preferences = try? context.service(.preferences)
        notices = try? context.service(.notices); permissions = try? context.service(.permissions); prompts = try? context.service(.prompts)
        shortcuts = try? context.service(.shortcuts); reveal = try? context.service(.reveal)
        engine = LayoutEngine(owner: owner, environment: try context.service(.layoutEnvironment))
        settings = .load(from: preferences)
        events = try? context.service(.systemEvents); curtain = try? context.service(.curtain); captures = try? context.service(.captureProbe)
        tracker = DragTracker(owner: owner)
        tracker.environment = { [engine] in engine.environment }
        tracker.accepts = { [weak self] in self?.availability(of: $0.id) == nil }
        tracker.onDrop = { [weak self] in self?.drop($0, $1) }
        tracker.onUntrusted = { [weak self] in self?.alignSnap() }
    }

    // MARK: 动作

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        let wasSnapping = snapState.isOn   // 用户看到的勾；对齐之后可能已经变了
        align()
        if call.action == Self.sync { return .empty }
        if call.action == Self.snapToggle { try toggleSnap(from: wasSnapping); return .empty }
        if call.action == Self.panel { togglePanel(for: call.target); return .empty }
        guard let action = LayoutAction(call.action), action.displayStep == nil || hasNeighbor else { throw .notAccepted }
        let drop = takeDrop(for: call)
        // 自己的窗口不排：动它要绕回本进程，也没有意义（WIN-04）。
        guard case .window(let window) = call.target, window.processID != environment.ownProcess else { throw tell(.noWindow) }
        let app = environment.apps.identity(of: window.processID)
        if settings.excludes(app) { throw .notAccepted }
        defer { panel?.refresh() }   // 面板开着时按了别的键：还原可不可用跟着变
        var report = try await engine.apply(action, to: window, drop: drop) { self.settings }
        if report.ending == .displayGone, let prompts { report = try await restoreHere(window, of: app, asking: prompts) }
        guard let notice = LayoutNotice(report.ending, app: app, canRestore: engine.book[window] != nil) else {
            notices?.dismiss(key: LayoutNotice.key)   // 上一次的「不能移动」不该留在做成了的这一次旁边
            return .empty
        }
        let error = tell(notice, near: report.frame) { [weak self] in self?.follow(notice.remedy, app: app, window: window) }
        if notice.isFailure { throw error }
        return .empty
    }
    /// 原来的屏幕断开了：先问，答应了才放到窗口现在这块屏上（WIN-13）。
    private func restoreHere(_ window: ScreenTarget.Window, of app: AppIdentity?, asking prompts: any Prompts) async throws(ActionError) -> LayoutReport {
        guard let record = engine.book[window], asking.insert(window).inserted else { throw .cancelled }   // 已经问着了，不再叠一个
        defer { asking.remove(window) }
        notices?.dismiss(key: LayoutNotice.key)
        let answer = await prompts.ask(Question(title: LayoutNotice.displayGoneTitle, icon: .init("display"), buttons: [.init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "restore", title: tr("还原到这块屏幕"), role: .primary)]))
        guard answer.button == "restore", !Task.isCancelled else { throw .cancelled }
        if settings.excludes(app) { throw .notAccepted }
        return try await engine.apply(.restore, to: window, accepting: record) { self.settings }
    }
    private func takeDrop(for call: Invocation) -> PendingDrop? {
        guard call.source == .windowSnap else { return nil }
        defer { pendingDrop = nil }
        return pendingDrop.flatMap { call.target == .window($0.window) ? $0 : nil }
    }
    /// 显示提示，返回相应的失败：已经说清楚了，宿主只记录、不再弹窗。
    private func tell(_ notice: LayoutNotice, near frame: CGRect? = nil, onButton: (@MainActor () -> Void)? = nil) -> ActionError {
        notices?.show(notice.notice(near: frame), onButton: notice.remedy == nil ? nil : onButton)
        return .failed(.told, notice.title)
    }
    private func follow(_ remedy: LayoutNotice.Remedy?, app: AppIdentity?, window: ScreenTarget.Window) {
        notices?.dismiss(key: LayoutNotice.key)
        guard owner.isActive else { return }
        switch remedy {
        case .exclude:
            guard let app else { return }
            settings = LayoutSettings.update(in: preferences) { $0.exclude(app) }
            watchFront()
            handoff?.changes.send()   // 设置页开着时跟着多出这一行
        case .restore, .retry: start(.restore, on: window)
        case nil: break
        }
    }
    private func start(_ action: LayoutAction, on window: ScreenTarget.Window) {
        follow?.cancel()
        follow = Task { [weak self, handoff] in
            do throws(ActionError) {
                try await handoff?.perform(action.id, at: .windowPanel, input: .empty, version: nil, target: .window(window))
            } catch { if error == .stale { _ = self?.tell(.noWindow) } }   // 其余的要么已在提示里说过，要么用户刚在授权窗里答过
        }
    }

    // MARK: 布局面板

    /// 打开就返回，不等它收起：在里面选的布局是另外一次调用。
    private func togglePanel(for target: ScreenTarget?) {
        if let panel { return panel.close() }
        let window: ScreenTarget.Window? = if case .window(let window) = target { window } else { nil }
        let panel = PanelModel(window: window, owner: owner, engine: engine, shortcuts: shortcuts, settings: { [weak self] in self?.settings ?? LayoutSettings() },
                               send: { [weak self] in self?.follow($0) }, onClose: { [weak self] in self?.panel = nil })
        if let recent { leftover = Task { [leftover] in await leftover?.value; await recent.finish() } }
        self.panel = panel; recent = panel
        panel.open()
    }
    private func follow(_ command: PanelModel.Command) {
        guard owner.isActive, let panel else { return }
        switch command {
        case .run(let action):
            guard let window = panel.window else { return }
            panel.close()   // 先收起再动窗口，落点框不盖在上面
            start(action, on: window)
        case .include:
            guard let id = panel.app?.bundleID else { return }
            settings = LayoutSettings.update(in: preferences) { $0.excluded.removeAll { $0.bundleID == id } }
            watchFront()
            handoff?.changes.send()
            panel.refresh()
        case .settings: panel.close(); reveal?.reveal(.feature("windows"))
        case .allow:
            guard let permissions, allowing == nil else { return }
            // 问过没给的，系统不会再弹窗，只能去系统设置里改。头一次问也不等用户答完：他去系统设置时面板随前台收起，授权后重新打开（WIN-02）。
            guard permissions.neverAskedToMove else { panel.close(); reveal?.reveal(.permission(.accessibility)); return }
            panel.setAsking(true)
            allowing = Task { [weak self, weak panel] in
                _ = try? await permissions.request(.accessibility)
                guard let self, owner.isActive else { return }
                allowing = nil
                panel?.setAsking(false)
            }
        }
    }

    // MARK: 拖动吸附

    private func toggleSnap(from wasOn: Bool) throws(ActionError) {
        settings = LayoutSettings.update(in: preferences) { $0.set(wasOn ? .off : $0.lastSnap) }
        alignSnap()
        if (settings.snap == .off) != wasOn { throw .failed(.internalError, tr("设置没有保存成功")) }
    }
    /// 松手：与菜单、快捷键走同一条路，由路由再核对权限与目标（CTL-04）。
    private func drop(_ action: LayoutAction, _ drop: PendingDrop) {
        guard owner.isActive else { return }
        pendingDrop = drop
        dropping = Task { [weak self, handoff] in
            do throws(ActionError) {
                try await handoff?.perform(action.id, at: .windowSnap, input: .empty, version: nil, target: .window(drop.window))
            } catch { if error == .stale { _ = self?.tell(.noWindow) } }
            if self?.pendingDrop == drop { self?.pendingDrop = nil }   // 路由没有受理时不留给下一次
        }
    }
    private var isCapturing: Bool { curtain?.isDrawn == true || captures?.isCapturing() == true }
    /// 按设置、授权与截屏状态装上或撤掉监听。
    private func alignSnap() {
        // 没有交接就发不出布局，不必留意鼠标。
        let next = handoff == nil ? .off : SnapState(settings.snap, isTrusted: environment.windows.isTrusted, isCapturing: isCapturing)
        if next == .listening { tracker.start(settings) } else { tracker.stop() }
        if !next.isOn { snapWatches = [] } else if snapWatches.isEmpty {
            snapWatches = [
                curtain?.changes.observe { [weak self] in self?.followCaptures() },
                handoff?.changes.observe { [weak self] in self?.followCaptures() },
            ].compactMap { $0 }
        }
        guard next != snapState else { return }
        snapState = next
        handoff?.changes.send()
    }
    private func followCaptures() { if snapState.isOn, isCapturing != (snapState == .paused) { alignSnap() } }

    /// 菜单里的勾；停着时宿主在行尾写明原因。
    public var activities: [Activity] {
        guard snapState.isOn else { return [] }
        return [Activity(id: "snap", title: tr("拖动吸附"), symbol: Self.snapSymbol, state: snapState == .paused ? .deferred(.recording) : .listening, control: Self.snapToggle)]
    }

    // MARK: 可用性

    public func availability(of action: ActionID) -> ActionError? {
        // 返回不接受，宿主就放开全局键、收起菜单行。
        if let layout = LayoutAction(action) { if isFrontExcluded || layout.displayStep != nil && !hasNeighbor { return .notAccepted } } else if ![Self.snapToggle, Self.panel].contains(action) { return nil }
        if let permissions, permissions.wasAsked(.accessibility), !permissions.isGranted(.accessibility) { return .notAccepted }   // 拒绝之后键不占着（WIN-02）
        return nil
    }
    /// 排除的应用在前台时，这两个动作也把键还给它（WIN-04）；菜单与搜索照旧，「取消排除」就在面板里。
    public func availability(of action: ActionID, from entry: EntryID) -> ActionError? {
        entry == .hotkey && isFrontExcluded && [Self.snapToggle, Self.panel].contains(action) ? .notAccepted : availability(of: action)
    }
    /// 重读设置并跟上它。没有常驻的东西时什么也不听。
    private func align() {
        settings = .load(from: preferences)
        if permissionWatch == nil { permissionWatch = permissions?.changes.observe { [weak self] in self?.alignSnap(); self?.panel?.reload(); self?.handoff?.changes.send() } }
        if eventWatch == nil { eventWatch = events?.observe { [weak self] in self?.follow($0) } }
        followDisplays()
        watchFront()
        alignSnap()
    }
    private func follow(_ event: SystemEvent) {
        switch event {
        case .locked, .willSleep: tracker.cancel(); panel?.close()
        case .displaysChanged: tracker.cancel(); followDisplays(); panel?.reload()
        case .unlocked, .didWake: break
        }
    }
    private var hasNeighbor: Bool { environment.displays.layout().displays.count > 1 }
    /// 接上第二块屏才有「上一屏」「下一屏」，拔掉就把键放开（WIN-12）。
    private func followDisplays() {
        let has = hasNeighbor
        guard has != hadNeighbor else { return }
        hadNeighbor = has
        handoff?.changes.send()
    }
    private func watchFront() {
        if settings.excluded.isEmpty { frontWatch = nil; front = nil } else if frontWatch == nil {
            front = environment.apps.front
            frontWatch = environment.apps.onFrontChange { [weak self] in
                guard let self else { return }
                front = $0
                isFrontExcluded = settings.excludes($0)
            }
        }
        isFrontExcluded = settings.excludes(front)
    }

    public func shutdown() async throws(ActionError) {
        frontWatch = nil; permissionWatch = nil; eventWatch = nil; front = nil; pendingDrop = nil
        snapWatches = []; snapState = .off
        await recent?.finish()
        recent = nil
        await leftover?.value
        leftover = nil
        allowing?.cancel()
        await allowing?.value
        allowing = nil
        await tracker.finish()
        dropping?.cancel()
        await dropping?.value
        dropping = nil
        follow?.cancel()
        await follow?.value
        follow = nil
        await engine.finish()
    }
}
