import CapabilityAccess
import Contracts

/// 所有入口的唯一去处：查动作、判条件、去重、请求权限、建会话、收终态。
@MainActor public final class CommandRouter: CommandCenter {
    public let catalog: Catalog
    public let changes = ChangeSignal()
    public private(set) var sessions: [Session] = []
    /// 没有自己界面的入口（按键、菜单、搜索）发起的失败，由宿主统一提示；取消不提示。
    /// 用户刚在授权说明窗里答过的也不再提示：原因和下一步都在那一个窗里。
    public var onFailure: (ActionID, ActionError) -> Void = { _, _ in }
    /// 业务动作真正执行完并交出结果，不论由谁发起。插件中心据此撤下同一动作先前的失败记录；停止、回到界面这类不建会话的调用不算。
    public var onSuccess: (ActionID) -> Void = { _ in }

    private let capabilities: CapabilityRegistry
    /// 强持有：会话任务会比发起它的界面活得久。反方向的 `PluginRuntime.drain` 用 weak 接回来。
    private let host: any ComponentHost
    private let permissions: any PermissionAccess
    private let isTargetCurrent: (ScreenTarget) -> Bool
    private var hostChanges: Subscription?
    /// perform 已开始执行的编号。用于区分「还没开始就松手」。
    private var begun: Set<InvocationID> = []
    private var tasks: [InvocationID: Task<Result<Content, ActionError>, Never>] = [:]
    /// 正在等持续动作「真正开始」的发起方；首次报告时叫醒。
    private var onStart: [InvocationID: () -> Void] = [:]
    /// 用户刚拒绝过、还没随失败报出来的授权，以及可能报出它的会话。报出一次即用掉，别的会话因同一权限失败时照常提示。
    private var refused: [(permission: Permission, sessions: Set<InvocationID>)] = []
    /// 只留编号，不留结果：结果里可能有图像引用，留下就永远不会释放。
    private var finished: [InvocationID] = []

    /// 本应用自己的界面。其余一律按外部入口处理，以后新增入口默认就受限（CTL-08）。
    private static let ownEntries: Set<EntryID> = [.menu, .search, .hotkey, .selectionToolbar, .editorToolbar, .pinMenu]
    /// 外部入口只能带着内容进来，也不能触发这些副作用。`writesFile` 分不出有没有保存面板，一并拒绝。
    private static let forbiddenExternally: Set<ActionDescriptor.Effect> =
        [.readsClipboard, .capturesScreen, .recordsAudio, .controlsOtherApp, .startsLiveCapture, .sendsNetwork, .writesFile]
    /// 系统选词只能进入文字处理。
    private static func externalKinds(_ entry: EntryID) -> Set<Content.Kind> {
        entry == .service ? [.text] : Set(Content.Kind.allCases).subtracting([.empty])
    }

    /// - Parameter isTargetCurrent: 目标是否仍是原来那个（显示器、窗口身份），由采集服务提供。
    public init(catalog: Catalog, capabilities: CapabilityRegistry, host: any ComponentHost,
                permissions: any PermissionAccess, isTargetCurrent: @escaping (ScreenTarget) -> Bool) {
        self.catalog = catalog; self.capabilities = capabilities; self.host = host
        self.permissions = permissions; self.isTargetCurrent = isTargetCurrent
        hostChanges = host.changes.observe { [weak self] in self?.changes.send() }
    }

    // MARK: 查询

    public func availability(of id: ActionID, kind: Content.Kind? = nil, from entry: EntryID) -> ActionError? {
        guard let action = catalog.action(id), let owner = catalog.owner(of: id),
              action.scope == .global, action.entries.contains(entry) else { return .notAccepted }
        if let kind, !action.accepts.contains(kind) { return .notAccepted }
        if !Self.ownEntries.contains(entry) {
            let kinds = Self.externalKinds(entry)
            guard kind.map(kinds.contains) ?? !action.accepts.isDisjoint(with: kinds),
                  action.effects.isDisjoint(with: Self.forbiddenExternally) else { return .notAccepted }
        }
        if let reason = host.admission(of: owner) { return reason }
        for capability in action.requires.sorted() {
            if let reason = status(of: capability) { return reason }
        }
        switch action.role {
        case .start: return host.liveInstance(of: owner)?.availability(of: id)
        case .whileLive:
            guard let live = host.liveInstance(of: owner) else { return .stale }
            return live.availability(of: id)
        case .control(let control):
            return session(of: owner, supporting: control) == nil ? .stale : nil
        }
    }

    public func actions(for kind: Content.Kind, target: ScreenTarget? = nil, from entry: EntryID) -> [ActionDescriptor] {
        catalog.actions.filter { action in
            if kind == .empty, target != nil, !action.usesTarget { return false }
            return availability(of: action.id, kind: kind, from: entry) == nil
        }.sorted {
            ($0.placement.tier.rawValue, $0.placement.order, $0.id) < ($1.placement.tier.rawValue, $1.placement.order, $1.id)
        }
    }

    public var holdings: [Holding] { catalog.components.flatMap { host.liveInstance(of: $0.id)?.holdings ?? [] } }

    /// 宿主服务，或任一已启用组件提供的记号，满足其一即可。
    private func status(of id: CapabilityID) -> ActionError? {
        if capabilities.contains(id) { return capabilities.status(id) }
        let enabled = catalog.components.contains { $0.provides.contains(id) && host.admission(of: $0.id) == nil }
        return enabled ? nil : .missing(id)
    }
    private func session(of component: ComponentID, supporting control: SessionControl) -> Session? {
        sessions.last { $0.component == component && $0.action.controls.contains(control) }
    }

    // MARK: 执行

    @discardableResult
    public func start(_ call: Invocation) throws(ActionError) -> Task<Result<Content, ActionError>, Never> {
        try start(call, for: nil)
    }

    /// - Parameter requester: 发起方组件；nil 表示宿主入口。
    private func start(_ call: Invocation, for requester: Owner?) throws(ActionError) -> Task<Result<Content, ActionError>, Never> {
        do throws(ActionError) { return try accept(call, for: requester) } catch {
            if requester == nil { notify(call.action, error) }
            throw error
        }
    }
    private func notify(_ action: ActionID, _ error: ActionError) { if error != .cancelled { onFailure(action, error) } }

    /// 一次调用失败后由谁交代：交接来的抛回发起方，其余由宿主提示。用户在说明窗里答过的不再提示，沿交接链逐层带上去。
    private func settle(_ error: ActionError, of id: InvocationID, _ action: ActionID, for requester: Owner?) {
        var answered: Permission?
        if case .needsPermission(let permission) = error,
           let index = refused.firstIndex(where: { $0.permission == permission && $0.sessions.contains(id) }) {
            refused.remove(at: index)
            answered = permission
        }
        guard let requester else { if answered == nil { notify(action, error) }; return }
        // 交接只认得发起方组件，不知道是它的哪个会话；没有会话的（如已打开的编辑器）自己显示原因。
        let waiting = sessions.filter { $0.component == requester.component && begun.contains($0.id) }.map(\.id)
        if let answered, !waiting.isEmpty { refused.append((answered, Set(waiting))) }
    }

    private func accept(_ original: Invocation, for requester: Owner?) throws(ActionError) -> Task<Result<Content, ActionError>, Never> {
        if let running = tasks[original.id] { return running }
        if finished.contains(original.id) { throw .stale }
        try recheck(original)
        let action = catalog.action(original.action)!, component = catalog.owner(of: original.action)!

        // 这两种情况不建会话，但编号同样用掉了：迟到的重复「停止」不能结束下一个会话（CTL-05）。
        if case .control(let control) = action.role {
            remember(original.id)
            self.control(control, session: session(of: component, supporting: control)!.id)
            return Task { .success(.empty) }
        }
        if action.onRepeat != .startAnother, let running = sessions.last(where: { $0.action.id == action.id }) {
            remember(original.id)
            self.control(action.onRepeat == .reveal ? .reveal : .finish, session: running.id)
            return Task { .success(.empty) }
        }

        let (instance, owner) = try host.activate(component)
        let id = original.id
        var call = original
        // 从这里起输入由接收方自己持有，来源此刻被停用也不影响。
        call.input = try original.input.transferred(to: owner)
        if !action.followsSource { call.version = nil }
        call.report = { [weak self] status in
            guard let self, owner.isActive, let index = sessions.firstIndex(where: { $0.id == id }) else { return }
            sessions[index].status = status
            onStart.removeValue(forKey: id)?()
            changes.send()
        }
        let accepted = call
        sessions.append(Session(id: id, action: action, component: component))
        let task = Task { () -> Result<Content, ActionError> in
            let result: Result<Content, ActionError>
            do throws(ActionError) {
                try await self.authorize(accepted, action, component, owner)
                self.begun.insert(id)
                let output = try await instance.perform(accepted)
                result = .success(try self.deliver(output, of: accepted, from: owner, to: self.hasStarted(id) ? nil : requester))
            } catch { result = .failure(error) }
            // 持续动作开始后发起方就走了，结果与失败都归宿主。
            switch result {
            case .success: self.onSuccess(action.id)
            case .failure(let error): self.settle(error, of: id, action.id, for: self.hasStarted(id) ? nil : requester)
            }
            self.close(id)
            return result
        }
        tasks[id] = task
        changes.send()
        return task
    }

    private func hasStarted(_ id: InvocationID) -> Bool {
        sessions.contains { $0.id == id && !$0.action.controls.isEmpty && $0.status != nil }
    }

    /// 受理时与真正执行前各核对一次：开关、入口、能力、输入、版本、目标（CTL-04）。
    private func recheck(_ call: Invocation) throws(ActionError) {
        if let reason = availability(of: call.action, kind: call.input.kind, from: call.source) { throw reason }
        if let version = call.version, !version.isCurrent { throw .stale }
        if catalog.action(call.action)?.usesTarget == true, let target = call.target, !isTargetCurrent(target) { throw .stale }
    }

    /// 请求权限会挂起，期间开关、目标、内容都可能变，所以授权后从头再查。
    private func authorize(_ call: Invocation, _ action: ActionDescriptor, _ component: ComponentID,
                           _ owner: Owner) async throws(ActionError) {
        for permission in action.permissions where !permissions.isGranted(permission) {
            if Task.isCancelled { throw .cancelled }
            let reason = catalog.component(component)?.permissions[permission] ?? ""
            // 被取消就不再等弹窗：此时 perform 还没开始，不该让停用等到「释放失败」。
            let (answers, out) = AsyncStream<Bool>.makeStream()
            let asking = Task { out.yield(await permissions.request(permission, reason: reason)) }
            var granted: Bool?
            for await answer in answers { granted = answer; break }
            guard let granted else { asking.cancel(); throw .cancelled }
            if !granted {
                refused.append((permission, [call.id]))
                throw .needsPermission(permission)
            }
        }
        if Task.isCancelled { throw .cancelled }
        try owner.checkActive()
        // 等第二项授权时，第一项可能又被撤掉。
        if let revoked = action.permissions.first(where: { !permissions.isGranted($0) }) { throw .needsPermission(revoked) }
        try recheck(call)
    }

    /// 迟到结果在这里丢弃；留下的改记到发起方名下。
    private func deliver(_ output: Content, of call: Invocation, from owner: Owner, to requester: Owner?) throws(ActionError) -> Content {
        defer { output.release() }
        try owner.checkActive()
        if let version = call.version, !version.isCurrent { throw .stale }
        return try output.transferred(to: requester ?? owner.ledger.host)
    }

    private func close(_ id: InvocationID) {
        sessions.removeAll { $0.id == id }
        tasks[id] = nil
        begun.remove(id)
        for index in refused.indices { refused[index].sessions.remove(id) }
        refused.removeAll { $0.sessions.isEmpty }
        remember(id)
        changes.send()
    }
    private func remember(_ id: InvocationID) {
        finished.append(id)
        if finished.count > 256 { finished.removeFirst() }
    }

    // MARK: 控制（不依赖发起入口仍存在）

    public func control(_ control: SessionControl, session id: InvocationID) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        let session = sessions[index]
        guard session.action.controls.contains(control) || control == .reveal else { return }
        // 菜单与按键可能各送一次「结束」，重复送达会重复导出。
        if session.isFinishing, control != .reveal { return }
        if control == .finish {
            guard begun.contains(id) else { return cancel(id) }   // 松手早于开始
            // 预览里的「结束」照常转交但不算数：组件可以不理会，之后真正的那次仍须送达。
            if session.status != nil { sessions[index].isFinishing = true; changes.send() }
        }
        host.liveInstance(of: session.component)?.control(control, session: id)
    }
    public func cancel(_ id: InvocationID) { tasks[id]?.cancel() }

    /// 停用时由运行时逐个组件调用：先取消它的全部会话，再等它们收尾。
    public func drain(_ component: ComponentID) async {
        let running = sessions.filter { $0.component == component }.compactMap { tasks[$0.id] }
        running.forEach { $0.cancel() }
        for task in running { _ = await task.value }
    }

    // MARK: 组件之间的交接

    /// 登记为 `.handoff` 能力，每个组件一份，来源因此不能冒充。
    public func handoff(for owner: Owner) -> any ActionHandoff { Handoff(router: self, owner: owner) }

    private final class Handoff: ActionHandoff {
        /// 组件只能以自己的界面为入口，不能冒充菜单、按键或外部入口。
        static let surfaces: Set<EntryID> = [.selectionToolbar, .editorToolbar, .pinMenu]
        private weak var router: CommandRouter?
        private let owner: Owner
        let changes: ChangeSignal
        init(router: CommandRouter, owner: Owner) { self.router = router; self.owner = owner; changes = router.changes }

        func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor] {
            guard let router, owner.isActive, Self.surfaces.contains(entry) else { return [] }
            return router.actions(for: kind, target: target, from: entry)
                .filter { router.catalog.owner(of: $0.id) != owner.component }
        }
        func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?,
                     target: ScreenTarget?) async throws(ActionError) -> Content {
            try owner.checkActive()
            if Task.isCancelled { throw .cancelled }
            guard let router else { throw .disabled(owner.component) }
            guard Self.surfaces.contains(entry) else { throw .notAccepted }
            let call = Invocation(action: action, source: entry, input: input, version: version, target: target)
            let task = try router.start(call, for: owner)
            // 调用方被取消时立刻不再等，但不取消对方：接收方有自己的引用和会话（PIN-01）。
            // 若在这里死等，停用来源就会被对方的长任务拖成「释放失败」。
            let (results, out) = AsyncStream<Result<Content, ActionError>>.makeStream()
            if router.catalog.action(action)?.controls.isEmpty == false {
                router.onStart[call.id] = { out.yield(.success(.empty)) }
            }
            defer { router.onStart[call.id] = nil }
            Task { let result = await task.value; if case .terminated = out.yield(result) { try? result.get().release() } }
            for await result in results { return try result.get() }
            throw .cancelled
        }
    }
}
