import Contracts
import Foundation

/// 正在进行的一次删除：按条件清理的，或改紧策略之后的。按目录存一份，不归设置页：换页、关设置窗都接着做。
@MainActor final class Cleaning {
    /// 一共要删几条。真删了的可能更少：之后又复制过、收藏变了的不删，有的可能先被别处删掉。
    let total: Int
    /// 改紧策略的停不下来：策略已经生效，以后也会接着删。
    let canStop: Bool
    fileprivate(set) var done = 0
    /// nil 是改紧策略之后的。
    fileprivate let plan: CleanupPlan?
    fileprivate let folder: URL
    fileprivate var place = 0, hasYielded = false
    private let halt = Halt()

    fileprivate init(_ plan: CleanupPlan, in folder: URL) { self.plan = plan; self.folder = folder; total = plan.count; canStop = true }
    fileprivate init(total: Int, in folder: URL) { plan = nil; self.folder = folder; self.total = total; canStop = false }
    /// 做完手上这一批就停。已经删的不回来，剩下的不会以后接着删。
    func stop() { if canStop { halt.set() } }

    /// - Parameter yields: 自己占着目录时，有人排队就让；转给实例时不用让，别处都会去找实例。
    fileprivate func work(_ store: HistoryStore, now: Date, yields: Bool, onBatch: @escaping @MainActor @Sendable () -> Void = {}) async throws(StoreError) {
        let pace = Pace(halt: halt, isAwaited: { [self] in
            guard yields, Turn.isAwaited(folder) else { return false }
            hasYielded = true
            return true
        }, onBatch: { [self] seen, removed in
            if plan == nil { HistoryDesk.share(removed, in: folder) } else { place += seen; done += removed; HistoryDesk.progress.send() }
            onBatch()
        })
        if let plan { try await store.clean(plan, from: place, pace) } else { try await store.sweep(now: now, pace) }
    }
}

/// 设置区、功能页状态、关着时的维护唯一的入口。有活实例就转给它，它与采样排队并推进代次；
/// 没有就短暂开库、做完即关：不许为了看一眼设置把业务实例拉起来（MOD-01）。
@MainActor public struct HistoryDesk {
    struct Impact: Equatable { var removed = 0, favoritesExceed = false }

    private let instance: @MainActor () -> (any Component)?, folder: @MainActor () -> URL?
    private let preferences: any Preferences, now: @Sendable () -> Date
    /// 每次用时现取：询问开着的时候，组件可能开了、关了或换了一个。
    private var live: HistoryComponent? { instance() as? HistoryComponent }

    /// - Parameter folder: 组件的 `.content` 目录；还没有就是 nil，不会为此创建。
    public init(live: @autoclosure @escaping @MainActor () -> (any Component)?, preferences: any Preferences,
                folder: @autoclosure @escaping @MainActor () -> URL?, now: @escaping @Sendable () -> Date = { Date() }) {
        instance = live; self.preferences = preferences; self.folder = folder; self.now = now
    }
    public init(_ context: SettingsContext) {
        self.init(live: context.liveInstance(), preferences: context.preferences, folder: context.folder(.content),
                  now: (try? context.service(.historyEnvironment))?.now ?? { Date() })
    }
    /// 存过而且读得出来的；nil 是没有存过或读不出来，里面的策略因此不可信。`isOld` 是还按旧格式存着。
    static func read(_ preferences: any Preferences) -> (settings: HistorySettings, isOld: Bool)? {
        var isOld = false
        let found = try? preferences.load(HistorySettings.self) { version, data in isOld = true; return try .migrated(from: version, data) }
        return found.map { ($0.normalized, isOld) }
    }
    /// 读不出来先用默认值：没有同意，也就不会记录。
    static func load(_ preferences: any Preferences) -> HistorySettings { read(preferences)?.settings ?? HistorySettings() }
    /// 库开好之后以它的策略为准，不一致就写回偏好：只写策略，同意、暂停、名单不动。旧格式的偏好也在这时换成新的。
    /// - Parameter isPaused: 用户按过、但当时没存下的；nil 是没有这回事。
    static func keep(_ policy: Policy, isPaused: Bool? = nil, in preferences: any Preferences) {
        let found = read(preferences), old = found?.settings ?? HistorySettings()
        var settings = old
        settings.policy = policy
        if let isPaused { settings.isPaused = isPaused }
        guard settings != old || found?.isOld == true else { return }
        try? preferences.save(settings)     // 存不下也不要紧，下次开库再写
    }
    /// 新格式的偏好要等库升级之后才能存。升不成就抛，这次什么都不存。不写偏好：首次打开窗的预演也走这里。
    static func upgrade(_ folder: URL?, _ preferences: any Preferences) async throws(ActionError) {
        guard let folder, HistoryStore.isOld(in: folder) else { return }
        makeWay(folder)
        await Turn.take(folder)
        defer { Turn.pass(folder) }
        let store = HistoryStore(folder: folder)
        do throws(StoreError) { try await store.open(read(preferences)?.settings.policy) } catch { throw error.shown }
        await store.close()
    }
    /// 测试用，按目录：关着时开的库用它。
    static var faults: [String: StoreFaults] = [:]

    /// 没有实例就没有状态可说。
    var state: HistoryComponent.State? { live?.state }
    var changes: ChangeSignal? { live?.changes }
    func setPaused(_ isPaused: Bool) async throws(ActionError) { try await live?.changePaused(isPaused, from: .settings) }
    func allowAccess() async { await live?.allowAccess() }
    /// 用户可能刚在系统设置里允许了。
    func recheck() { live?.refresh() }
    /// 再开一次没开成的库。
    func retry() async throws(ActionError) { try await live?.begin() }

    /// 库还没开过时，里面的策略只是偏好里那份，不一定是真的；`summary()` 或 `policy()` 之后才是。
    func settings() -> HistorySettings { live?.settings ?? Self.load(preferences) }
    /// 真正生效的策略：有库就开库看，没有就是偏好里的。
    func policy() async throws(ActionError) -> Policy {
        try checkSettled()
        return try await reach(live: { live throws(ActionError) in try await open(live); return live.settings.policy },
                               closed: { folder throws(ActionError) in try await withStore(folder) { store throws(StoreError) in await store.policy } ?? settings().policy })
    }

    /// 只要内容的条数与字节时用，规则同 `usage()`。
    public func summary() async -> HistorySummary? { await usage()?.summary }
    /// 占了多少。nil 是现在说不准：组件正在停止，或库一时没开成。不能当成读不出来，那会叫用户去清除。
    func usage() async -> Usage? {
        // 设置区出现也是清到期项的时刻。正有一次删除在做时不插手：改紧之后的那些要等删完才返回数字。
        try? await reach(live: { live throws(ActionError) in
            if cleaning == nil { try? await live.sweep() }
            return try await live.usage()
        }, closed: { folder throws(ActionError) in
            let now = now(), pace = Pace(isAwaited: { folder.map(Turn.isAwaited) == true }), isCleaning = cleaning != nil
            do throws(ActionError) {
                return try await withStore(folder) { store throws(StoreError) in
                    // 没清完就让出来也不要紧，数字里本来就不算到期的。
                    if !isCleaning { try await store.sweep(now: now, pace) }
                    return try await store.usage(now: now)
                } ?? Usage()
            } catch {
                if error == StoreError.unreadable.shown { return Usage(isUnreadable: true) }
                throw error
            }
        })
    }

    // MARK: 按条件清理

    /// 开始、每批之后、结束时发。关着时没有实例，设置区靠它知道进度；开着时同样发。
    static let progress = ChangeSignal()
    /// 先来的在前。按条件清理的最多一份，而且总在最前；途中还可以再改紧策略。
    private static var cleanings: [String: [Cleaning]] = [:], failures: [String: ActionError] = [:]
    /// 正在进行的那一份，哪个设置页来看都是它。先来的做完了，换成还在做的下一份。nil 是都做完了。
    var cleaning: Cleaning? { folder().flatMap { Self.cleanings[$0.path]?.first } }
    /// 到期与超额的谁都可能去清（定时检查、开库后、维护），与改紧之后的那一份抢着删同一批。谁删的都算进它的进度，不然它停在半路就没了。
    static func sharing(_ folder: URL?) -> Pace { Pace(onBatch: { _, removed in if let folder { share(removed, in: folder) } }) }
    fileprivate static func share(_ removed: Int, in folder: URL) {
        let sharing = cleanings[folder.path, default: []].filter { $0.plan == nil }
        // 途中又到期的、新复制顶掉的也在里面，不能多出总数。
        for cleaning in sharing { cleaning.done = min(cleaning.total, cleaning.done + removed) }
        if !sharing.isEmpty { progress.send() }
    }
    /// 上一次按条件清理没做完的原因；磁盘已满是 `.failed(.diskFull, _)`。再清一次或清除成功之后没有。
    var cleaningFailure: ActionError? { folder().flatMap { Self.failures[$0.path] } }
    static func forgetFailure(_ folder: URL) { if failures.removeValue(forKey: folder.path) != nil { progress.send() } }

    /// 符合条件的有哪些，删除只认这一份。关着时库留着不关，换条件不用重开；清理面板收起时要调 `endPreview()`。
    func preview(_ cleanup: Cleanup) async throws(ActionError) -> CleanupPlan {
        try checkSettled()
        let now = now()
        func ask(_ live: HistoryComponent) async throws(ActionError) -> CleanupPlan {
            try await open(live)
            return try await live.use("预览清理") { store throws(StoreError) in try await store.preview(cleanup, now: now) }
        }
        if let live, live.isReady { return try await ask(live) }
        guard let folder = folder() else { return CleanupPlan() }
        if Self.held[folder.path]?.isLeaving != false {
            let round = Self.rounds[folder.path]
            Self.makeWay(folder)
            await Turn.take(folder)
            if let live, live.isReady {
                Turn.pass(folder)
                return try await ask(live)
            }
            guard HistoryStore.exists(in: folder) else { Turn.pass(folder); return CleanupPlan() }
            let store: HistoryStore
            do throws(StoreError) { store = try await openStore(folder) } catch { Turn.pass(folder); throw error.shown }
            // 开库的时候来了别人，或面板已经收起：这一次做完就让。
            Self.held[folder.path] = Held(store, isLeaving: Turn.isAwaited(folder) || Self.rounds[folder.path] != round)
        }
        guard let held = Self.held[folder.path] else { return CleanupPlan() }
        held.uses += 1
        defer {
            held.uses -= 1
            if held.isLeaving { Self.letGo(folder) }
        }
        do throws(StoreError) { return try await held.store.preview(cleanup, now: now) } catch { held.isLeaving = true; throw error.shown }
    }
    /// 清理面板收起了，关着时留着的库可以关了。
    func endPreview() {
        guard let folder = folder() else { return }
        Self.rounds[folder.path, default: 0] += 1
        Self.letGo(folder)
    }
    /// 关着时给清理面板留着的库，留着就占着目录。
    private final class Held {
        let store: HistoryStore
        var uses = 0, isLeaving: Bool
        init(_ store: HistoryStore, isLeaving: Bool) { self.store = store; self.isLeaving = isLeaving }
    }
    /// `rounds` 是面板收起过几次。
    private static var held: [String: Held] = [:], rounds: [String: Int] = [:]
    /// 没人在用就关库让出目录，有人在用就等他用完。
    private static func letGo(_ folder: URL) {
        guard let old = held[folder.path] else { return }
        old.isLeaving = true
        guard old.uses == 0 else { return }
        held[folder.path] = nil
        Task { await old.store.close(); Turn.pass(folder) }
    }

    /// 开始删名单里的，马上返回，之后看 `cleaning`。同一目录同时只有一份，还在删就抛 `.busy`。
    func clean(_ plan: CleanupPlan) throws(ActionError) {
        try checkSettled()
        guard plan.count > 0, let folder = folder() else { return }
        guard cleaning == nil else { throw .busy(HistoryComponent.manifest.id, nil) }
        Self.failures[folder.path] = nil
        // 之前看到、还没写完的那次复制作废，不然删掉的同一条内容会被它写回来。只在开始时推进，清理期间新复制的照常记。
        live?.voidLateWrites()
        start(Cleaning(plan, in: folder))
    }
    /// 正按条件清理时又改紧了策略，两份一起做。
    private func start(_ cleaning: Cleaning) {
        let key = cleaning.folder.path
        Self.cleanings[key, default: []].append(cleaning)
        Self.progress.send()
        Task {
            let failure = await run(cleaning)
            Self.cleanings[key]?.removeAll { $0 === cleaning }
            // 改紧策略的没删成不报：策略已经生效，以后会接着删。
            if cleaning.canStop, let failure { Self.failures[key] = failure }
            Self.progress.send()
        }
    }
    /// 有人等着库就让出来，再去排队：排到时组件开着就转给它，否则自己接着删。
    private func run(_ cleaning: Cleaning) async -> ActionError? {
        let now = now()
        do throws(ActionError) {
            repeat {
                cleaning.hasYielded = false
                try await reach(live: { live throws(ActionError) in
                    try await open(live)
                    try await live.clean(clears: cleaning.canStop) { store, refresh throws(StoreError) in try await cleaning.work(store, now: now, yields: false, onBatch: refresh) }
                }, closed: { folder throws(ActionError) in
                    _ = try await withStore(folder) { store throws(StoreError) in try await cleaning.work(store, now: now, yields: true) }
                })
            } while cleaning.hasYielded
        } catch {
            // 停用了就停在那里，不是没做成。
            if case .disabled = error { return nil }
            return error
        }
        return nil
    }

    // MARK: 更改与清除

    /// 换成 `new` 会删几条。已经到期的先清掉，不算在里面。算不出来就报出去，不能当作不会删。
    func impact(of new: HistorySettings) async throws(ActionError) -> Impact {
        try checkSettled()
        let new = new.normalized.limits, now = now()
        let work: @Sendable (HistoryStore) async throws(StoreError) -> Impact = { store throws(StoreError) in
            try await store.sweep(now: now)
            let result = try await store.impact(of: new, now: now)
            return Impact(removed: result.removed, favoritesExceed: result.favoritesExceed)
        }
        return try await reach(live: { live throws(ActionError) in try await open(live); return try await live.use("计算会删多少", work) },
                               closed: { folder throws(ActionError) in try await withStore(folder, work) ?? Impact() })
    }
    /// 改策略先写库再写偏好：写不进库就什么都不改；写进去就算生效，没删完的以后接着删。
    func apply(_ edit: (inout HistorySettings) -> Void) async throws(ActionError) {
        try checkSettled()
        // 不动策略就没有要删的，不必等库；只有旧格式的库要先升级，不然新格式的偏好不能存。
        if edited(edit).policy == settings().policy, live?.isOpen == true || folder().map(HistoryStore.isOld) != true { return try save(edit) }
        let now = now()
        try await reach(live: { live throws(ActionError) in
            try await open(live)
            sweep(try await live.apply(edit))
        }, closed: { folder throws(ActionError) in
            // 有实例但还没开过库也走到这里。
            let removing = try await withStore(folder) { store throws(StoreError) in
                // 库开好了，现在的设置才是真的，在它上面改。
                let policy = edited(edit).policy
                if policy == settings().policy { return 0 }
                try await store.adopt(policy, now: now)
                return (try? await store.impact(of: policy.limits, now: now).removed) ?? 0
            }
            sweep(removing ?? 0)
            try save(edit)
        })
    }
    /// 改紧之后把超出的删掉，在后台分批做，进度看 `cleaning`。
    private func sweep(_ removing: Int) { if removing > 0, let folder = folder() { start(Cleaning(total: removing, in: folder)) } }
    private func edited(_ edit: (inout HistorySettings) -> Void) -> HistorySettings {
        var new = settings()
        edit(&new)
        return new.normalized
    }
    private func save(_ edit: (inout HistorySettings) -> Void) throws(ActionError) {
        if let live { return try live.adopt(edit) }
        try preferences.save(edited(edit))
    }
    /// 功能页在组件关着时给出的「清除…」也走这里。
    public func clear(_ scope: ClearScope) async throws(ActionError) {
        try checkSettled()
        try await reach(live: { live throws(ActionError) in
            // 全部删除不用先开好，库坏了也做得成。
            if scope == .unfavorited { try await open(live) }
            try await live.clear(scope)
        }, closed: { folder throws(ActionError) in
            switch scope {
            case .unfavorited: _ = try await withStore(folder) { store throws(StoreError) in try await store.clearUnfavorited() }
            case .everything:
                guard let folder else { return }
                // 先开一次，把库里的策略记到偏好里：以后的新库要沿用它。打不开也照样删。
                try? await withStore(folder) { _ in }
                do throws(StoreError) { try await HistoryStore(folder: folder).wipe() } catch { throw error.shown }
            }
        })
        if let folder = folder() { Self.forgetFailure(folder) }
    }
    /// 关着但留有数据时由宿主调用：清掉到期项，接着删没删完的，核对图片文件，整理库文件，关库。
    /// 每删一批看一次取消，整理则随时停得下来，好给开启让路。
    public static func maintain(preferences: any Preferences, folder: URL?, now: Date) async {
        let desk = HistoryDesk(live: nil, preferences: preferences, folder: folder), mine = folder.map { arrivals[$0.path, default: 0] + 1 }
        try? await desk.reach(live: { _ in }, closed: { folder throws(ActionError) in
            _ = try await desk.withStore(folder) { store throws(StoreError) in
                try await store.sweep(now: now, sharing(folder))
                try await store.removeOrphans()
                // 比自己晚来的都排在后面等着。
                guard let folder, arrivals[folder.path] == mine else { return }
                let halt = Halt()
                rewriting[folder.path] = halt
                defer { rewriting[folder.path] = nil }
                try await store.rewrite(halt)
            }
        })
    }
    /// 每个目录一共来过几个要用库的；维护正在整理的那一次。
    private static var arrivals: [String: Int] = [:], rewriting: [String: Halt] = [:]
    /// 去排队之前叫一声。整理可有可无，清理面板留着的库多半闲着，都不能让后来的人等。
    static func makeWay(_ folder: URL) { arrivals[folder.path, default: 0] += 1; rewriting[folder.path]?.set(); letGo(folder) }

    /// 实例正在停止或没停干净时，库还在它手里，绕开它去删会删到开着的文件。要改要删的都先看这一眼，不行就抛 `.disabled`，什么也不动。
    func checkSettled() throws(ActionError) { if let live, !live.isActive { throw .disabled(HistoryComponent.manifest.id) } }
    /// 实例说了要用库、却还没开好：正在开就等它，没开成就再试一次。
    private func open(_ live: HistoryComponent) async throws(ActionError) { if !live.isOpen { try await live.begin() } }

    /// 实例在用库就转给它，否则占住目录自己来。两边绝不同时开着库，也不会在实例开着库时把文件删掉。
    /// `maintain` 手里没有实例，这一句对它要靠宿主：只维护关着的组件（没有实例，不在停止中，也不是没停干净），开启之前先等维护退出。
    private func reach<T>(live ask: @MainActor (HistoryComponent) async throws(ActionError) -> T,
                          closed work: @MainActor (URL?) async throws(ActionError) -> T) async throws(ActionError) -> T {
        if let live, live.isReady { return try await ask(live) }
        guard let folder = folder() else { return try await work(nil) }
        Self.makeWay(folder)
        await Turn.take(folder)
        // 排队的时候实例可能开始用库了。
        if let live, live.isReady {
            Turn.pass(folder)
            return try await ask(live)
        }
        defer { Turn.pass(folder) }
        return try await work(folder)
    }
    /// 只在 `reach` 里用。没有库就什么也不做，返回 nil。轮到 `work` 时，`settings()` 里已经是库里的策略。
    private func withStore<T: Sendable>(_ folder: URL?, _ work: @MainActor (HistoryStore) async throws(StoreError) -> T) async throws(ActionError) -> T? {
        guard let folder else { return nil }
        // 数据可能已经由宿主整个清掉，上次没清完的事跟着过去了。
        guard HistoryStore.exists(in: folder) else { Self.forgetFailure(folder); return nil }
        do throws(StoreError) {
            let store = try await openStore(folder)
            let result: Result<T, StoreError>
            do throws(StoreError) { result = .success(try await work(store)) } catch { result = .failure(error) }
            await store.close()
            return try result.get()
        } catch { throw error.shown }
    }
    private func openStore(_ folder: URL) async throws(StoreError) -> HistoryStore {
        let store = HistoryStore(folder: folder, faults: Self.faults[folder.path] ?? StoreFaults())
        let policy = try await store.open(Self.read(preferences)?.settings.policy)
        Self.keep(policy, in: preferences); live?.follow(policy)
        return store
    }
}

extension StoreError {
    /// 给用户看的说法。
    var shown: ActionError {
        switch self {
        case .unreadable: .failed(.file, "历史读不出来，可以在设置里清除后重新开始")
        case .full: .failed(.diskFull, "磁盘已满")
        case .failed: .failed(.file, "保存时出错")
        case .closed, .superseded: .stale
        case .interrupted: .cancelled
        }
    }
}
