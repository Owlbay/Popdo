import CapabilityAccess
import Contracts
import Foundation

/// 所有入口的唯一去处：查动作、判条件、去重、请求权限、建会话、收终态。
@MainActor public final class CommandRouter: CommandCenter {
    public let catalog: Catalog
    public let changes = ChangeSignal()
    public private(set) var sessions: [Session] = []
    /// 没有自己界面的入口（按键、菜单、搜索）发起的失败，由宿主统一提示；取消不提示。
    /// 用户刚在授权说明窗里答过的也不再提示：原因和下一步都在那一个窗里。
    public var onFailure: (ActionID, ActionError) -> Void = { _, _ in }
    /// 从 `.settings`、`.resume` 进来的失败，只记录、不弹窗：设置区自己显示原因，后台恢复不该打断用户。取消不报。
    public var onUnattendedFailure: (ActionID, ActionError) -> Void = { _, _ in }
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
    /// 报来停住的时钟、没说暂停的会话，与报来的时刻：采集从那时起停了，此后走起来的时钟要比它晚才是重新录。
    private var halted: [InvocationID: ContinuousClock.Instant] = [:]
    /// 用户刚拒绝过、还没随失败报出来的授权，以及可能报出它的会话。报出一次即用掉，别的会话因同一权限失败时照常提示。
    private var refused: [(permission: Permission, sessions: Set<InvocationID>)] = []
    /// 只留编号，不留结果：结果里可能有图像引用，留下就永远不会释放。
    private var finished: [InvocationID] = []

    /// 本应用自己的界面：宿主的入口、交接的入口，加上各组件在清单里声明的。其余一律按外部入口处理，以后新增入口默认就受限（CTL-08）。
    private let ownEntries: Set<EntryID>
    private static let hostEntries: Set<EntryID> = [.menu, .search, .hotkey, .settings, .resume]
    /// 任何组件都能以它们的名义交接。
    private static let handoffEntries: Set<EntryID> = [.selectionToolbar, .editorToolbar, .pinMenu, .pinInline, .resultPanel, .pipeline, .captured]
    private static let unattended: Set<EntryID> = [.settings, .resume]
    /// 后台恢复时没有人在场，不能采集、外发或控制别的应用。监听剪贴板要靠它恢复，所以读剪贴板不在内。
    private static let forbiddenOnResume: Set<ActionDescriptor.Effect> =
        [.capturesScreen, .recordsAudio, .startsLiveCapture, .sendsNetwork, .controlsOtherApp]
    /// 外部入口只能带着内容进来，也不能触发这些副作用。`writesFile` 分不出有没有保存面板，一并拒绝。
    private static let forbiddenExternally: Set<ActionDescriptor.Effect> =
        [.readsClipboard, .capturesScreen, .recordsAudio, .controlsOtherApp, .startsLiveCapture, .sendsNetwork, .writesFile]
    /// 系统服务菜单交来的只有两样：选中的文字，和访达里选中的那一个文件（图片可以先读出来再交）。
    private static func externalKinds(_ entry: EntryID) -> Set<Content.Kind> {
        entry == .service ? [.text, .image, .file, .video] : Set(Content.Kind.allCases).subtracting([.empty])
    }

    /// - Parameter isTargetCurrent: 目标是否仍是原来那个（显示器、窗口身份），由采集服务提供。
    public init(catalog: Catalog, capabilities: CapabilityRegistry, host: any ComponentHost,
                permissions: any PermissionAccess, isTargetCurrent: @escaping (ScreenTarget) -> Bool) {
        self.catalog = catalog; self.capabilities = capabilities; self.host = host
        self.permissions = permissions; self.isTargetCurrent = isTargetCurrent
        ownEntries = Self.hostEntries.union(Self.handoffEntries).union(catalog.surfaces)
        hostChanges = host.changes.observe { [weak self] in self?.changes.send() }
    }

    // MARK: 查询

    public func availability(of id: ActionID, kind: Content.Kind? = nil, from entry: EntryID) -> ActionError? {
        guard let action = catalog.action(id), let owner = catalog.owner(of: id),
              action.scope == .global, action.entries.contains(entry) else { return .notAccepted }
        if let kind, !action.accepts.contains(kind) { return .notAccepted }
        if entry == .resume, !action.effects.isDisjoint(with: Self.forbiddenOnResume) { return .notAccepted }
        if !ownEntries.contains(entry) {
            let kinds = Self.externalKinds(entry)
            guard kind.map(kinds.contains) ?? !action.accepts.isDisjoint(with: kinds),
                  action.effects.isDisjoint(with: Self.forbiddenExternally) else { return .notAccepted }
        }
        if let reason = host.admission(of: owner) { return reason }
        for capability in action.requires.sorted() {
            if let reason = status(of: capability) { return reason }
        }
        switch action.role {
        case .start: return host.liveInstance(of: owner)?.availability(of: id, from: entry)
        case .whileLive:
            guard let live = host.liveInstance(of: owner) else { return .stale }
            return live.availability(of: id, from: entry)
        case .control(let control):
            return target(of: control, from: owner) == nil ? .stale : nil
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
    public var activities: [(component: ComponentID, activity: Activity)] {
        catalog.components.flatMap { component in (host.liveInstance(of: component.id)?.activities ?? []).map { (component.id, $0) } }
    }

    /// 宿主服务，或任一已启用组件提供的记号，满足其一即可。
    private func status(of id: CapabilityID) -> ActionError? {
        if capabilities.contains(id) { return capabilities.status(id) }
        let enabled = catalog.components.contains { $0.provides.contains(id) && host.admission(of: $0.id) == nil }
        return enabled ? nil : .missing(id)
    }
    /// 控制动作落在哪个会话上、发什么：组件管自己最近的那个，公共部分管同插件任一组件最近的那个。
    /// 公共部分的「暂停」遇到已经暂停的就是「继续」，一个动作两用。
    private func target(of control: SessionControl, from component: ComponentID) -> (session: InvocationID, control: SessionControl)? {
        let isShared = catalog.component(component)?.isShared == true, plugin = catalog.plugin(of: component)
        guard let session = sessions.last(where: {
            $0.action.controls.contains(control) && (isShared ? catalog.plugin(of: $0.component) == plugin : $0.component == component)
        }) else { return nil }
        guard isShared, control == .pause, session.status?.paused == true else { return (session.id, control) }
        return session.action.controls.contains(.resume) ? (session.id, .resume) : nil
    }

    // MARK: 搜索

    public var searchSources: [(component: ComponentID, source: SearchSourceDescriptor)] {
        catalog.components.filter { host.admission(of: $0.id) == nil }.flatMap { component in component.sources.map { (component.id, $0) } }
    }
    /// 创建实例失败时送出一批带原因的终态，面板才不会一直等。
    public func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        guard let component = provider(of: source) else { return nil }
        do throws(ActionError) {
            let (instance, owner) = try host.activate(component)
            return (instance as? any SearchProviding)?.search(source, request) { if owner.isActive { update($0) } }
        } catch {
            update(SearchBatch(items: [], isFinal: true, failure: error))
            return nil
        }
    }
    public func liftSearch(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)? {
        provider(of: source).flatMap { host.type(of: $0) as? any SearchProviding.Type }?.lift(source, text)
    }
    public func liftSearch(_ source: String, _ text: String, at place: SearchToken?) -> (tokens: [SearchToken], rest: String)? {
        provider(of: source).flatMap { host.type(of: $0) as? any SearchProviding.Type }?.lift(source, text, at: place)
    }
    public func searchToken(_ source: String, for file: URL) -> SearchToken? {
        provider(of: source).flatMap { host.type(of: $0) as? any SearchProviding.Type }?.token(source, for: file)
    }
    public func searchEnded(_ session: UUID) {
        for component in catalog.components where !component.sources.isEmpty {
            (host.liveInstance(of: component.id) as? any SearchProviding)?.searchEnded(session)
        }
    }
    private func provider(of source: String) -> ComponentID? { searchSources.first { $0.source.id == source }?.component }

    // MARK: 执行

    @discardableResult
    public func start(_ call: Invocation) throws(ActionError) -> Task<Result<Content, ActionError>, Never> {
        try start(call, for: nil)
    }

    /// - Parameter requester: 发起方组件；nil 表示宿主入口。
    private func start(_ call: Invocation, for requester: Owner?) throws(ActionError) -> Task<Result<Content, ActionError>, Never> {
        do throws(ActionError) { return try accept(call, for: requester) } catch {
            if requester == nil { notify(call, error) }
            throw error
        }
    }
    private func notify(_ call: Invocation, _ error: ActionError) {
        guard error != .cancelled else { return }
        if Self.unattended.contains(call.source) { onUnattendedFailure(call.action, error) } else { onFailure(call.action, error) }
    }

    /// 一次调用失败后由谁交代：交接来的抛回发起方，其余由宿主提示。用户在说明窗里答过的不再提示，沿交接链逐层带上去。
    private func settle(_ error: ActionError, of call: Invocation, for requester: Owner?) {
        var answered: Permission?
        if case .needsPermission(let permission) = error,
           let index = refused.firstIndex(where: { $0.permission == permission && $0.sessions.contains(call.id) }) {
            refused.remove(at: index)
            answered = permission
        }
        // 只记录、不弹窗的入口没有「重复提示」可言，照样要报。
        guard let requester else { if answered == nil || Self.unattended.contains(call.source) { notify(call, error) }; return }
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
            let target = target(of: control, from: component)!
            self.control(target.control, session: target.session)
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
            // 收尾只进不出：漏带一次标记不能让「停止」又冒出来。出口只有从头再来：组件明说是重来的，或采集停过之后又新起了一段计时。
            var isFinishing = sessions[index].isFinishing || status.isFinishing
            if let clock = status.clock, clock.runningSince == nil, !status.paused {
                halted[id] = halted[id] ?? .now
                isFinishing = true
            } else if status.isRestart, !status.isFinishing {
                halted[id] = nil
                isFinishing = false
            } else if let clock = status.clock, let halt = halted[id], !status.isFinishing {
                guard !status.paused, let since = clock.runningSince, since > halt else { return }   // 迟到的旧状态，整条不要
                halted[id] = nil
                isFinishing = false
            }
            sessions[index].status = status
            sessions[index].isFinishing = isFinishing
            onStart.removeValue(forKey: id)?()
            changes.send()
        }
        let accepted = call
        sessions.append(Session(id: id, action: action, component: component))
        let run: @MainActor @Sendable () async -> Result<Content, ActionError> = {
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
            case .failure(let error): self.settle(error, of: accepted, for: self.hasStarted(id) ? nil : requester)
            }
            self.close(id)
            return result
        }
        // 持续动作不继承发起方的上下文：宿主按它算提示按钮引出的工作做完没有，不能算到录完。开始之前由等在交接里的发起方算着。
        let task = action.controls.isEmpty ? Task(operation: run) : Task.detached(priority: Task.currentPriority, operation: run)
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
        // 后台恢复不请求权限。放在这里，缺权限时连实例也不创建。
        if call.source == .resume, let missing = catalog.action(call.action)!.permissions.first(where: { !permissions.isGranted($0) }) {
            throw .needsPermission(missing)
        }
    }

    /// 请求权限会挂起，期间开关、目标、内容都可能变，所以授权后从头再查。
    private func authorize(_ call: Invocation, _ action: ActionDescriptor, _ component: ComponentID,
                           _ owner: Owner) async throws(ActionError) {
        for permission in action.permissions where call.source != .resume && !permissions.isGranted(permission) {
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
        halted[id] = nil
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
        let live = host.liveInstance(of: session.component)
        // 菜单与按键可能各送一次「结束」，重复送达会重复导出。重新录的那一遍起步了还没报计时，只有组件知道，那时停止照送。
        if session.isFinishing, control != .reveal, control != .finish || live?.canFinish(id) != true { return }
        if control == .finish {
            guard begun.contains(id) else { return cancel(id) }   // 松手早于开始
            // 预览里的「结束」照常转交但不算数：组件可以不理会，之后真正的那次仍须送达。
            if session.status != nil { sessions[index].isFinishing = true; changes.send() }
        }
        live?.control(control, session: id)
    }
    public func canReveal(_ id: InvocationID) -> Bool {
        guard let session = sessions.first(where: { $0.id == id }), session.action.controls.contains(.reveal) else { return false }
        return session.isUnderway || host.liveInstance(of: session.component)?.canReveal(id) == true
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
        /// 组件只能以共用的交接入口、或自己清单里声明的界面为入口，不能冒充宿主、外部入口或别的组件。
        private let surfaces: Set<EntryID>
        private weak var router: CommandRouter?
        private let owner: Owner
        let changes: ChangeSignal
        init(router: CommandRouter, owner: Owner) {
            self.router = router; self.owner = owner; changes = router.changes
            surfaces = CommandRouter.handoffEntries.union(router.catalog.component(owner.component)?.surfaces ?? [])
        }

        func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor] {
            guard let router, owner.isActive, surfaces.contains(entry) else { return [] }
            return router.actions(for: kind, target: target, from: entry)
                .filter { router.catalog.owner(of: $0.id) != owner.component }
        }
        func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?,
                     target: ScreenTarget?) async throws(ActionError) -> Content {
            try owner.checkActive()
            if Task.isCancelled { throw .cancelled }
            guard let router else { throw .disabled(owner.component) }
            guard surfaces.contains(entry) else { throw .notAccepted }
            let call = Invocation(action: action, source: entry, input: input, version: version, target: target)
            let task = try router.start(call, for: owner), isLasting = router.catalog.action(action)?.controls.isEmpty == false
            // 调用方被取消时立刻不再等，但不取消对方：接收方有自己的引用和会话（PIN-01）。
            // 若在这里死等，停用来源就会被对方的长任务拖成「释放失败」。
            let (results, out) = AsyncStream<Result<Content, ActionError>>.makeStream()
            if isLasting { router.onStart[call.id] = { out.yield(.success(.empty)) } }
            defer { router.onStart[call.id] = nil }
            let relay: @MainActor @Sendable () async -> Void = { let result = await task.value; if case .terminated = out.yield(result) { try? result.get().release() } }
            if isLasting { Task.detached(operation: relay) } else { Task(operation: relay) }   // 它也等到会话结束，同样不能算在发起方头上
            for await result in results { return try result.get() }
            throw .cancelled
        }
    }
}
