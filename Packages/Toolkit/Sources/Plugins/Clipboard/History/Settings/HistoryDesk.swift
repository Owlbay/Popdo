import Contracts
import Foundation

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
    /// 读不出来先用默认值：没有同意，也就不会记录。
    static func load(_ preferences: any Preferences) -> HistorySettings {
        ((try? preferences.load(HistorySettings.self) { _, _ in throw ActionError.stale }) ?? HistorySettings()).normalized
    }

    /// 没有实例就没有状态可说。
    var state: HistoryComponent.State? { live?.state }
    var changes: ChangeSignal? { live?.changes }
    func setPaused(_ isPaused: Bool) throws(ActionError) { try live?.setPaused(isPaused, from: .settings) }
    func allowAccess() async { await live?.allowAccess() }
    /// 用户可能刚在系统设置里允许了。
    func recheck() { live?.refresh() }
    /// 再开一次没开成的库。
    func retry() async throws(ActionError) { try await live?.begin() }

    func settings() -> HistorySettings { live?.settings ?? Self.load(preferences) }

    /// nil 是现在说不准：组件正在停止，或库一时没开成。不能当成读不出来，那会叫用户去清除。
    public func summary() async -> HistorySummary? {
        // 设置区出现也是清到期项的时刻。
        try? await reach(nothing: HistorySummary(), live: { live throws(ActionError) in
            try? await live.sweep()
            return try await live.summary()
        }, closed: { folder throws(StoreError) in
            let limits = settings().limits, now = now()
            do throws(StoreError) {
                return try await withStore(folder) { store throws(StoreError) in
                    try await store.sweep(limits, now: now)
                    return try await store.summary(limits, now: now)
                } ?? HistorySummary()
            } catch {
                if error == .unreadable { return HistorySummary(isUnreadable: true) }
                throw error
            }
        })
    }
    /// 换成 `new` 会删几条。已经到期的先清掉，不算在里面。算不出来就报出去，不能当作不会删。
    func impact(of new: HistorySettings) async throws(ActionError) -> Impact {
        let old = settings().limits, new = new.normalized.limits, now = now()
        let work: @Sendable (HistoryStore) async throws(StoreError) -> Impact = { store throws(StoreError) in
            try await store.sweep(old, now: now)
            let result = try await store.impact(of: new, now: now)
            return Impact(removed: result.removed, favoritesExceed: result.favoritesExceed)
        }
        return try await reach(nothing: Impact(), live: { live throws(ActionError) in try await live.use("计算会删多少", work) },
                               closed: { folder throws(StoreError) in try await withStore(folder, work) ?? Impact() })
    }
    func apply(_ edit: (inout HistorySettings) -> Void) async throws(ActionError) {
        let old = settings().limits
        if let live {
            try await live.apply(edit)
            if live.isReady { return }
        } else {
            var new = Self.load(preferences)
            edit(&new)
            try preferences.save(new.normalized)
        }
        let limits = settings().limits, now = now()
        if limits == old { return }
        // 有实例但还没开过库也走到这里：它开库时只清到期的，说好要删的得在这里删。
        try await reach(nothing: (), live: { live throws(ActionError) in try await live.sweep(trims: true) }, closed: { folder throws(StoreError) in
            _ = try await withStore(folder) { store throws(StoreError) in try await store.trim(limits, now: now) }
        })
    }
    /// 功能页在组件关着时给出的「清除…」也走这里。
    public func clear(_ scope: ClearScope) async throws(ActionError) {
        try await reach(nothing: (), live: { live throws(ActionError) in try await live.clear(scope) }, closed: { folder throws(StoreError) in
            switch scope {
            case .unfavorited: _ = try await withStore(folder) { store throws(StoreError) in try await store.clearUnfavorited() }
            case .everything: try await HistoryStore(folder: folder).wipe(reopening: false)
            }
        })
    }
    /// 关着但留有数据时由宿主调用：清掉到期项，关库。每删一批看一次取消，好给开启让路。
    public static func maintain(preferences: any Preferences, folder: URL?, now: Date) async {
        let limits = load(preferences).limits, desk = HistoryDesk(live: nil, preferences: preferences, folder: folder)
        try? await desk.reach(nothing: (), live: { _ in }, closed: { folder throws(StoreError) in
            _ = try await desk.withStore(folder) { store throws(StoreError) in try await store.sweep(limits, now: now, batch: 50) }
        })
    }

    /// 实例在用库就转给它，否则占住目录自己来。两边绝不同时开着库，也不会在实例开着库时把文件删掉。
    private func reach<T>(nothing: T, live ask: @MainActor (HistoryComponent) async throws(ActionError) -> T,
                          closed work: @MainActor (URL) async throws(StoreError) -> T) async throws(ActionError) -> T {
        if let live, live.isReady { return try await ask(live) }
        guard let folder = folder() else { return nothing }
        await Turn.take(folder)
        // 排队的时候实例可能开始用库了。
        if let live, live.isReady {
            Turn.pass(folder)
            return try await ask(live)
        }
        defer { Turn.pass(folder) }
        do throws(StoreError) { return try await work(folder) } catch { throw error.shown }
    }
    /// 只在 `reach` 里用。没有库就什么也不做，返回 nil。
    private func withStore<T: Sendable>(_ folder: URL, _ work: @Sendable (HistoryStore) async throws(StoreError) -> T) async throws(StoreError) -> T? {
        guard HistoryStore.exists(in: folder) else { return nil }
        let store = HistoryStore(folder: folder)
        try await store.open()
        let result: Result<T, StoreError>
        do throws(StoreError) { result = .success(try await work(store)) } catch { result = .failure(error) }
        await store.close()
        return try result.get()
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
        }
    }
}
