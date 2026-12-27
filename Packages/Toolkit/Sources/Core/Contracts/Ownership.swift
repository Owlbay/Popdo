import Foundation
import Synchronization
import Words

/// 某组件的一次启用。停用时作废，旧回调拿着它什么也做不了；重新启用得到新的 Owner。
public final class Owner: Sendable {
    public let component: ComponentID
    /// 启用代次，每次创建实例递增。
    public let epoch: Int
    public let ledger: Ledger
    private struct State { var isActive = true; var watchers: [UUID: @MainActor @Sendable () -> Void] = [:] }
    private let state = Mutex(State())

    /// 组件和 App 都不自行创建：组件用 `ComponentContext.owner`，宿主代码用 `Ledger.host`。
    package init(component: ComponentID, epoch: Int = 1, ledger: Ledger) {
        self.component = component; self.epoch = epoch; self.ledger = ledger
    }
    /// 任意线程可读。
    public var isActive: Bool { state.withLock { $0.isActive } }
    /// 只由插件运行时在停用时调用（宿主租约由 `Ledger.hostLease()` 给的 `end` 调用）。随即通知 `onRevoke` 的订阅者。
    package func revoke() {
        let bodies = state.withLock { state -> [@MainActor @Sendable () -> Void] in
            state.isActive = false
            defer { state.watchers = [:] }
            return Array(state.watchers.values)
        }
        for body in bodies { Self.onMain(body) }
    }
    /// 作废时在主线程执行一次。共享服务凭它在组件停用时收走这位 Owner 名下的东西（提示、占用、卡片、采集），
    /// 组件忘了清理也不会留下。已经作废时立即执行。凭据结束即不再通知。
    public func onRevoke(_ body: @escaping @MainActor @Sendable () -> Void) -> Subscription {
        let id = UUID()
        // 取下的闭包带到锁外才释放：它可能握着这位 Owner 的另一份凭据，在锁里释放会再次要这把锁而崩溃。
        let token = Subscription { [weak self] in _ = self?.state.withLock { $0.watchers.removeValue(forKey: id) } }
        // 执行前再看一眼凭据：作废时是取出来逐个执行，或排队等主线程，这期间凭据可能刚被前一个取消。
        let checked: @MainActor @Sendable () -> Void = { [weak token] in if token?.isActive == true { body() } }
        let isLate = state.withLock { state -> Bool in
            if state.isActive { state.watchers[id] = checked }
            return !state.isActive
        }
        if isLate { Self.onMain(checked) }
        return token
    }
    private static func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated(body) } else { Task { @MainActor in body() } }
    }
    /// 共享服务的每个有副作用的方法先调用它。
    public func checkActive() throws(ActionError) {
        if !isActive { throw .disabled(component) }
    }

    /// 重活的唯一写法：`work` 在后台算，`commit` 在主线程写回，迟到的结果到不了 `commit`。
    ///
    /// `commit` 是同步闭包，与它前面的检查处在同一段主线程执行里，
    /// 因此「检查通过之后、写入之前被停用」不会发生。执行期间在账本上记一笔，
    /// 组件若在 `shutdown()` 里没有等它结束，停用会报告释放失败。
    /// - Parameter version: 结果依赖的画布版本，提交时已过期则抛 `.stale`。
    @MainActor @discardableResult
    public func run<Value: Sendable, Output>(
        _ purpose: String, following version: ContentVersion? = nil,
        work: @escaping @concurrent @Sendable () async throws -> Value,
        commit: @MainActor (Value) -> Output
    ) async throws(ActionError) -> Output {
        try checkActive()
        let hold = ledger.hold(label: purpose, for: self)
        defer { hold.release() }
        let result: Result<Value, any Error>
        do { result = .success(try await work()) } catch { result = .failure(error) }
        try checkActive()
        if Task.isCancelled { throw .cancelled }
        if let version, !version.isCurrent { throw .stale }
        switch result {
        case .success(let value): return commit(value)
        case .failure(let error as ActionError): throw error
        case .failure(is CancellationError): throw .cancelled
        case .failure: throw .failed(.internalError, tr("操作没有完成"))
        }
    }
}

/// 谁还持有什么。图像、后台工作、采集会话、麦克风占用都记在同一本账里（MOD-03、LIT-01）。
/// 用锁而不用 actor：份额可能在任意线程随 deinit 释放。
public final class Ledger: Sendable {
    public struct Holder: Sendable, Hashable {
        public let component: ComponentID
        public let epoch: Int
    }
    /// 一份资源一条，被几方共享都只出现一次。
    public struct Entry: Sendable, Identifiable {
        public let id: UUID
        /// 只写类别与尺寸，不写用户内容或路径；会进入诊断。
        public let label: String
        public let bytes: Int
        public let holders: [Holder]
        public let stage: Stage
    }
    /// 后两种情况下最后一个持有者已放手，holders 就是它：清理正在进行，或没有成功、可据此定位并重试。
    public enum Stage: Sendable { case held, cleaning, cleanupFailed }
    private struct Record {
        let label: String, bytes: Int
        var holders: [UUID: Holder]
        /// 取走即表示正在清理，同一时刻因此只有一方在清理；失败时放回。
        var cleanup: (@Sendable () throws -> Void)?
        /// 最后一位持有者。从放手到清理成功为止都算在它名下，账上不会出现「没人持有」的空档。
        var last: Holder?
        mutating func takeCleanup() -> (@Sendable () throws -> Void)? { defer { cleanup = nil }; return cleanup }
    }
    private let table = Mutex<[UUID: Record]>([:])
    /// 占用增减之后在主线程发出；同一轮里的多次增减合并成一次。从任意线程放手都可以。
    public let changes = ChangeSignal()
    private let isAnnouncing = Mutex(false)
    public init() {}

    /// 宿主代码（面板拖入、菜单）使用的身份，永不作废。
    public var host: Owner { Owner(component: .host, epoch: 0, ledger: self) }
    /// 宿主界面的一段临时身份（一扇设置区、一次开启前确认或维护）：记在宿主名下，调用 `end` 之后作废，
    /// 凭它领到的门面此后都抛 `.disabled`，各服务经 `onRevoke` 收走它名下的东西。
    public func hostLease() -> (owner: Owner, end: @Sendable () -> Void) {
        let owner = Owner(component: .host, epoch: 0, ledger: self)
        return (owner, { owner.revoke() })
    }
    private func announce() {
        guard isAnnouncing.withLock({ queued in defer { queued = true }; return !queued }) else { return }
        Task { @MainActor in
            isAnnouncing.withLock { $0 = false }
            changes.send()
        }
    }

    /// 登记一份资源并取得第一份占用。
    /// - Parameter cleanup: 最后一份释放时在锁外执行一次；抛错则留账，等待重试。
    public func hold(label: String, bytes: Int = 0, for owner: Owner,
                     cleanup: @escaping @Sendable () throws -> Void = {}) -> Hold {
        let id = UUID(), key = UUID()
        table.withLock {
            $0[id] = Record(label: label, bytes: bytes, holders: [key: owner.holder], cleanup: cleanup)
        }
        announce()
        return Hold(resource: id, key: key, ledger: self)
    }
    /// 不传组件即全部，供插件中心按需查看。
    public func entries(of component: ComponentID? = nil) -> [Entry] {
        table.withLock { all in
            all.map { id, record in
                Entry(id: id, label: record.label, bytes: record.bytes,
                      holders: record.last.map { [$0] } ?? Array(record.holders.values),
                      stage: record.last == nil ? .held : record.cleanup == nil ? .cleaning : .cleanupFailed)
            }.filter { entry in component == nil || entry.holders.contains { $0.component == component } }
        }
    }
    /// 重试某组件名下失败的清理，返回是否已全部清掉。
    @discardableResult public func retryCleanup(of component: ComponentID) -> Bool {
        let stuck = table.withLock { all in all.filter { $0.value.last?.component == component }.map(\.key) }
        for id in stuck { finish(id, table.withLock { $0[id]?.takeCleanup() }) }
        if !stuck.isEmpty { announce() }
        return !entries(of: component).contains { $0.stage == .cleanupFailed }
    }

    fileprivate func share(_ id: UUID, from key: UUID, with owner: Owner) -> Hold? {
        defer { announce() }
        return table.withLock { all in
            guard all[id]?.holders[key] != nil else { return nil }
            let new = UUID()
            all[id]?.holders[new] = owner.holder
            return Hold(resource: id, key: new, ledger: self)
        }
    }
    fileprivate func isHeld(_ id: UUID, by key: UUID) -> Bool {
        table.withLock { $0[id]?.holders[key] != nil }
    }
    fileprivate func drop(_ id: UUID, _ key: UUID) {
        defer { announce() }
        finish(id, table.withLock { all in
            guard let holder = all[id]?.holders.removeValue(forKey: key), all[id]?.holders.isEmpty == true else { return nil }
            all[id]?.last = holder
            return all[id]?.takeCleanup()
        })
    }
    /// 清理在锁外执行，因此清理闭包可以再次访问账本。
    private func finish(_ id: UUID, _ cleanup: (@Sendable () throws -> Void)?) {
        guard let cleanup else { return }
        do {
            try cleanup()
            table.withLock { $0[id] = nil }
        } catch {
            table.withLock { $0[id]?.cleanup = cleanup }
        }
    }
}
extension Owner {
    fileprivate var holder: Ledger.Holder { .init(component: component, epoch: epoch) }
}

/// 一份占用。显式 `release()`，忘记时由 deinit 兜底；只生效一次，任意线程可调用。
public final class Hold: Sendable {
    public let resource: UUID
    private let key: UUID
    private let ledger: Ledger
    fileprivate init(resource: UUID, key: UUID, ledger: Ledger) {
        self.resource = resource; self.key = key; self.ledger = ledger
    }
    public var isReleased: Bool { !ledger.isHeld(resource, by: key) }
    /// 给另一位持有者另记一份，双方从此各自释放。自己那份已释放时抛 `.stale`。
    public func shared(with owner: Owner) throws(ActionError) -> Hold {
        try owner.checkActive()
        guard let hold = ledger.share(resource, from: key, with: owner) else { throw .stale }
        return hold
    }
    public func release() { ledger.drop(resource, key) }
    deinit { release() }
}
