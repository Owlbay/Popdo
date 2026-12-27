import Contracts
import Foundation
import Synchronization
import Words

/// 全应用唯一的调度处。按 Owner 各发一份门面，在 App 的 `Workload+Registration.swift` 里登记。
/// 用锁而不用主线程：视频帧在采集线程上要当场得到答复。续体与 `Hold` 都在锁外处理，释放 `Hold` 会再进来。
public final class WorkCenter: Sendable {
    /// 后台写入给系统和用户留的余地。规格没给数，先取 1 GiB。
    public static let backgroundReserve: Int64 = 1 << 30

    public let changes: ChangeSignal
    private let pressure: any PressureSource
    private let state = Mutex(State())
    @MainActor private var listening: Subscription?

    @MainActor public init(pressure: any PressureSource) { self.pressure = pressure; changes = ChangeSignal() }
    @MainActor public func service(for owner: Owner) -> any Workload { Service(center: self, owner: owner) }

    // MARK: 状态

    private struct State {
        struct Job { let owner: Owner, purpose: String, kind: WorkKind, folder: URL?, order: Int; var isPaused = false, isDiskLow = false }
        struct Load { var items = 0, bytes = 0 }
        struct Waiter: Sendable {
            let ticket: UUID, job: UUID, lane: WorkLane?, bytes: Int, order: Int
            let answer: CheckedContinuation<Result<Hold?, ActionError>, Never>
        }
        struct Cache {
            let owner: Owner, label: String, storage: CacheStorage, bytes: Int, drop: @Sendable () throws -> Void, hold: Hold
            var lastUse: Int, uses = 0, isDropping = false, isForgotten = false
            /// 丢弃进行中来问的，丢完再答复。
            var asking: [CheckedContinuation<Owner?, Never>] = []
            func isIdle(in component: ComponentID?) -> Bool {
                uses == 0 && !isDropping && (component == nil || owner.component == component)
            }
        }
        var jobs: [UUID: Job] = [:], loads: [WorkLane: Load] = [:], waiters: [Waiter] = [], caches: [UUID: Cache] = [:]
        var tight: Set<Pressure> = []
        private var clock = 0
        mutating func tick() -> Int { clock += 1; return clock }

        /// 磁盘上的缓存在写入前现查空间，不必听。
        var needsPressure: Bool { caches.values.contains(where: \.storage.isMemory) || jobs.values.contains { $0.kind == .background && !$0.isPaused } }
        func status(of id: UUID) -> WorkState {
            guard let job = jobs[id] else { return .stopped }
            if job.isPaused { return .paused }
            return job.kind == .background ? deferral(of: job).map(WorkState.deferred) ?? .running : .running
        }
        /// 除了空间，没有别的要等。
        func isWaitingOnlyForRoom(_ id: UUID) -> Bool {
            guard var job = jobs[id], !job.isPaused else { return false }
            job.isDiskLow = false
            return deferral(of: job) == nil
        }
        mutating func use(_ id: UUID) -> Owner? {
            let now = tick()
            caches[id]?.uses += 1
            caches[id]?.lastUse = now
            return caches[id]?.owner
        }
        /// 几个原因同时成立时，报最能让用户明白要等什么的那个。
        private func deferral(of job: Job) -> DeferralReason? {
            if jobs.values.contains(where: { $0.kind == .recording }) { return .recording }
            if jobs.values.contains(where: { $0.kind == .longCapture }) { return .longCapture }
            if tight.contains(.memory) { return .memory }
            if job.isDiskLow { return .disk }
            if tight.contains(.thermal) { return .thermal }
            return jobs.values.contains { $0.kind == .foreground && !$0.isPaused } ? .foreground : nil
        }
        mutating func reserve(_ lane: WorkLane, _ bytes: Int) -> Bool {
            let load = loads[lane] ?? Load()
            guard load.items < lane.maxItems, bytes <= lane.maxBytes - load.bytes else { return false }
            loads[lane] = Load(items: load.items + 1, bytes: load.bytes + bytes)
            return true
        }
        /// 取出现在就能放行的，占位已经记好。先按种类再按先来后到；
        /// 排在前面的一块还放不下时，后面更小的不插队，否则大块永远等不到。
        mutating func admit() -> [Waiter] {
            guard !waiters.isEmpty else { return [] }
            var full: Set<WorkLane> = [], admitted: [Waiter] = []
            for waiter in waiters.sorted(by: { (rank($0), $0.order) < (rank($1), $1.order) }) where status(of: waiter.job) == .running {
                if let lane = waiter.lane {
                    guard !full.contains(lane), reserve(lane, waiter.bytes) else { full.insert(lane); continue }
                }
                admitted.append(waiter)
            }
            let tickets = Set(admitted.map(\.ticket))
            waiters.removeAll { tickets.contains($0.ticket) }
            return admitted
        }
        private func rank(_ waiter: Waiter) -> Int {
            switch jobs[waiter.job]?.kind {
            case .recording, .longCapture: 0
            case .foreground: 1
            case .background, nil: 2
            }
        }
    }

    /// 改状态，并放行因此轮到的。
    private func update(_ change: (inout State) -> Void) {
        for waiter in state.withLock({ change(&$0); return $0.admit() }) {
            waiter.answer.resume(returning: .success(waiter.lane.flatMap { slot($0, waiter.bytes, for: waiter.job) }))
        }
    }
    /// 占位已经记好，这里只开凭据。工作恰在此时结束就当场退回，由等待处按已取消处理。
    private func slot(_ lane: WorkLane, _ bytes: Int, for job: UUID) -> Hold? {
        guard let owner = state.withLock({ $0.jobs[job]?.owner }) else { giveBack(lane, bytes); return nil }
        return owner.ledger.hold(label: tr("处理中的内容"), bytes: bytes, for: owner) { [self] in giveBack(lane, bytes) }
    }
    private func giveBack(_ lane: WorkLane, _ bytes: Int) {
        update { $0.loads[lane]?.items -= 1; $0.loads[lane]?.bytes -= bytes }
    }

    /// 工作有增减、暂停有变化之后。
    @MainActor private func settle() { listen(); changes.send() }
    /// 没有要让路的就不听系统压力。
    @MainActor private func listen() {
        if !state.withLock({ $0.needsPressure }) {
            listening = nil
        } else if listening == nil {
            listening = pressure.observe { [weak self] in self?.pressureChanged() }
        }
        let tight = pressure.tight
        update { $0.tight = tight }
    }
    private func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated(body) } else { Task { @MainActor in body() } }
    }
    @MainActor private func pressureChanged() {
        let tight = pressure.tight
        if state.withLock({ $0.tight }) != tight { update { $0.tight = tight }; changes.send() }
        if tight.contains(.memory) { reclaimMemory() }
        recheckDisk()
    }

    // MARK: 工作

    @MainActor fileprivate func begin(_ purpose: String, _ kind: WorkKind, _ folder: URL?, _ owner: Owner) throws(ActionError) -> any WorkJob {
        try owner.checkActive()
        let id = UUID()
        state.withLock { $0.jobs[id] = .init(owner: owner, purpose: purpose, kind: kind, folder: folder, order: $0.tick()) }
        settle()
        return Job(center: self, id: id, owner: owner, hold: owner.ledger.hold(label: purpose, for: owner))
    }
    fileprivate func status(of id: UUID) -> WorkState { state.withLock { $0.status(of: id) } }
    @MainActor fileprivate func setPaused(_ paused: Bool, _ id: UUID) {
        // 先不放行：没人要让路时不听压力，记着的可能是旧的，`settle` 读过新的再说。
        state.withLock { $0.jobs[id]?.isPaused = paused }
        settle()
        if !paused { recheckDisk() }
    }
    fileprivate func finish(_ id: UUID) {
        let waiting = state.withLock { state -> [State.Waiter]? in
            guard state.jobs.removeValue(forKey: id) != nil else { return nil }
            defer { state.waiters.removeAll { $0.job == id } }
            return state.waiters.filter { $0.job == id }
        }
        guard let waiting else { return }
        waiting.forEach { $0.answer.resume(returning: .failure(.cancelled)) }
        update { _ in }
        onMain { self.settle() }
    }

    fileprivate func wait(_ id: UUID, _ owner: Owner, _ lane: WorkLane?, _ bytes: Int) async throws(ActionError) -> Hold? {
        try owner.checkActive()
        if let lane, !lane.fits(bytes) { throw Self.tooLarge }
        var room = checkDisk(of: id)
        while true {
            let hold = try await line(id, owner, lane, bytes)
            // 刚才在等别的，没看空间；轮到了补看，不够就把位置让出来接着等。
            if room == .notAsked { room = checkDisk(of: id) } else { return hold }
            if room == .enough { return hold }
            hold?.release()
        }
    }
    private func line(_ id: UUID, _ owner: Owner, _ lane: WorkLane?, _ bytes: Int) async throws(ActionError) -> Hold? {
        let ticket = UUID()
        let answer = await withTaskCancellationHandler {
            await withCheckedContinuation { answer in
                var isKnown = false
                update { state in
                    isKnown = state.jobs[id] != nil
                    if isKnown { state.waiters.append(.init(ticket: ticket, job: id, lane: lane, bytes: bytes, order: state.tick(), answer: answer)) }
                }
                if !isKnown { answer.resume(returning: .failure(.cancelled)) }
                // 取消可能赶在排进去之前，那时 `onCancel` 什么也没找到。
                if Task.isCancelled { withdraw(ticket) }
            }
        } onCancel: { withdraw(ticket) }
        do throws(ActionError) {
            try owner.checkActive()   // 先看这个：停用时是组件自己的 `finish()` 放行的，不算取消
            let hold = try answer.get()
            if Task.isCancelled || status(of: id) == .stopped { throw .cancelled }
            return hold
        } catch { (try? answer.get())?.release(); throw error }
    }
    /// 供测试确认已经排上队。
    var waitingCount: Int { state.withLock { $0.waiters.count } }
    private func withdraw(_ ticket: UUID) {
        let waiter = state.withLock { state in
            state.waiters.firstIndex { $0.ticket == ticket }.map { state.waiters.remove(at: $0) }
        }
        waiter?.answer.resume(returning: .failure(.cancelled))
        if waiter != nil { update { _ in } }   // 它可能正挡着后面更小的
    }
    fileprivate func offer(_ id: UUID, _ owner: Owner, _ lane: WorkLane, _ bytes: Int) throws(ActionError) -> Hold? {
        try owner.checkActive()
        if !lane.fits(bytes) { throw Self.tooLarge }
        let accepted = state.withLock { state -> Bool? in
            switch state.status(of: id) {
            case .stopped: return nil
            case .paused, .deferred: return false
            case .running: break
            }
            if state.waiters.contains(where: { $0.lane == lane && state.status(of: $0.job) == .running }) { return false }
            return state.reserve(lane, bytes)
        }
        guard let accepted else { throw .cancelled }
        return accepted ? slot(lane, bytes, for: id) : nil
    }
    private static let tooLarge = ActionError.failed(.image, tr("画面太大，请缩小范围"))

    // MARK: 磁盘

    private enum Room { case enough, low, notAsked }
    /// 没有轮询：派发每一批时看一次，暂缓之后等系统通知、切换应用、清理缓存或用户按继续时再看。
    /// 用户暂停着、或还在等别的，就不为它清缓存，等轮到时再看。
    @discardableResult private func checkDisk(of id: UUID) -> Room {
        let (folder, isNext, wasLow) = state.withLock { state in
            let job = state.jobs[id]
            return (job?.kind == .background ? job?.folder : nil, state.isWaitingOnlyForRoom(id), job?.isDiskLow == true)
        }
        guard let folder else { return .enough }
        guard isNext || wasLow else { return .notAsked }
        var low = isLow(folder)
        if low, isNext {
            _ = discard(.volume(of: folder)) { !self.isLow(folder) }
            low = isLow(folder)
        }
        let changed = state.withLock { state in
            guard let job = state.jobs[id], job.isDiskLow != low else { return false }
            state.jobs[id]?.isDiskLow = low
            return true
        }
        if changed { update { _ in }; onMain { self.settle() } }
        return !isNext ? .notAsked : low ? .low : .enough
    }
    private func recheckDisk() {
        let low = state.withLock { $0.jobs.filter(\.value.isDiskLow).map(\.key) }
        // 网络卷可能很久才答复，不在主线程问。
        if !low.isEmpty { Task.detached(priority: .utility) { [self] in low.forEach { checkDisk(of: $0) } } }
    }
    private func isLow(_ folder: URL) -> Bool { (pressure.freeSpace(at: folder, purgeable: false) ?? .max) < Self.backgroundReserve }

    @concurrent fileprivate func ensureSpace(_ bytes: Int64, _ folder: URL, _ owner: Owner) async throws(ActionError) {
        try owner.checkActive()
        // 先问快的，不够再把系统能腾出来的算上。查不到就放行，写不进去时由写入处报错。
        let hasRoom = { [pressure] in
            guard let free = pressure.freeSpace(at: folder, purgeable: false), free < bytes else { return true }
            return (pressure.freeSpace(at: folder, purgeable: true) ?? free) >= bytes
        }
        if hasRoom() { return }
        _ = reclaim(.volume(of: folder), until: hasRoom)
        if !hasRoom() { throw .failed(.diskFull, tr("磁盘空间不足")) }
    }

    // MARK: 可重建缓存

    @MainActor fileprivate func cache(_ label: String, _ storage: CacheStorage, _ bytes: Int, _ owner: Owner,
                                      _ drop: @escaping @Sendable () throws -> Void) throws(ActionError) -> any CacheItem {
        try owner.checkActive()
        let id = UUID(), hold = owner.ledger.hold(label: label, bytes: bytes, for: owner)
        state.withLock { $0.caches[id] = .init(owner: owner, label: label, storage: storage, bytes: bytes, drop: drop, hold: hold, lastUse: $0.tick()) }
        if listening == nil { listen() }
        return Item(center: self, id: id)
    }
    nonisolated(nonsending) fileprivate func use(_ id: UUID) async -> Hold? {
        let owner = await withCheckedContinuation { answer in
            let now = state.withLock { state -> Owner?? in
                guard state.caches[id]?.isDropping == true else { return .some(state.use(id)) }
                state.caches[id]?.asking.append(answer)
                return nil
            }
            if let now { answer.resume(returning: now) }
        }
        return owner.map { owner in
            owner.ledger.hold(label: tr("使用中的缓存"), for: owner) { [self] in stopUsing(id) }
        }
    }
    private func stopUsing(_ id: UUID) {
        let isUnwanted = state.withLock { state in
            state.caches[id]?.uses -= 1
            return state.tight.contains(.memory) && state.caches[id].map { $0.uses == 0 && $0.storage.isMemory } == true
        }
        if isUnwanted { reclaimMemory() }   // 紧张时还在用，所以没丢；现在可以了
    }
    private func reclaimMemory() { Task.detached(priority: .utility) { [self] in _ = reclaim(.memory) } }
    fileprivate func forget(_ id: UUID) {
        // 记录带到锁外再放：`drop` 可能牵着别的凭据，在锁里析构会再进来。
        let (cache, isLast) = state.withLock { state -> (State.Cache?, Bool) in
            let cache = state.caches[id]
            // 正在丢的留到丢完，好让来问的等得到；账上当场放手，停用不必等它。
            if cache?.isDropping == true { state.caches[id]?.isForgotten = true } else { state.caches[id] = nil }
            return (cache, !state.needsPressure)
        }
        cache?.hold.release()
        if cache != nil, isLast { onMain { self.listen() } }
    }

    public enum CacheScope: Sendable {
        case memory, disk
        /// 与这个文件夹同一个卷上的磁盘缓存。
        case volume(of: URL)
    }
    /// 丢弃没人在用的可重建缓存，最久没用的先丢，返回放掉的字节。也供「清理缓存」使用；会删文件，不在主线程调用。
    /// - Parameter enough: 每丢一份之前问一次，够了就停。
    public func reclaim(_ scope: CacheScope, of component: ComponentID? = nil, until enough: () -> Bool = { false }) -> Int {
        let freed = discard(scope, of: component, until: enough)
        // 空间是自己腾出来的，不会有系统通知。
        if freed > 0, !scope.isMemory { recheckDisk() }
        return freed
    }
    private func discard(_ scope: CacheScope, of component: ComponentID? = nil, until enough: () -> Bool) -> Int {
        // 一次取出再逐个丢：采集线程也要这把锁，不能每丢一份就全部扫一遍。
        let idle = state.withLock { $0.caches.filter { $0.value.isIdle(in: component) }.map { (id: $0.key, storage: $0.value.storage, lastUse: $0.value.lastUse) } }
        let isInScope = filter(scope)
        var freed = 0
        for next in idle.sorted(by: { $0.lastUse < $1.lastUse }) where isInScope(next.storage) {
            if enough() { break }
            let cache = state.withLock { state -> State.Cache? in
                guard let cache = state.caches[next.id], cache.isIdle(in: component) else { return nil }
                state.caches[next.id]?.isDropping = true
                return cache
            }
            guard let cache else { continue }
            let isGone = (try? cache.drop()) != nil
            if isGone { freed += cache.bytes; cache.hold.release() }
            let answers = state.withLock { state in
                let asking = state.caches[next.id]?.asking ?? []
                state.caches[next.id]?.isDropping = false
                state.caches[next.id]?.asking = []
                if isGone || state.caches[next.id]?.isForgotten == true { state.caches[next.id] = nil }
                return asking.map { ($0, state.use(next.id)) }
            }
            answers.forEach { $0.resume(returning: $1) }
        }
        if !idle.isEmpty, !state.withLock({ $0.needsPressure }) { onMain { self.listen() } }
        return freed
    }
    /// 查卷要访问磁盘，同一个文件夹只查一次。
    private func filter(_ scope: CacheScope) -> (CacheStorage) -> Bool {
        guard case .volume(let folder) = scope else {
            return { [isMemory = scope.isMemory] in $0.isMemory == isMemory }
        }
        let volume = pressure.volume(of: folder)
        var known: [URL: Bool] = [:]
        return { [pressure] storage in
            guard case .disk(let place) = storage, let volume else { return false }
            if let answer = known[place] { return answer }
            let answer = pressure.volume(of: place) == volume
            known[place] = answer
            return answer
        }
    }

    // MARK: 供「正在运行」与「占用空间」按需查看

    public struct JobStatus: Sendable, Identifiable {
        public let id: UUID, component: ComponentID, purpose: String, kind: WorkKind, state: WorkState
    }
    /// 按登记先后。
    public var jobs: [JobStatus] {
        state.withLock { state in
            state.jobs.sorted { $0.value.order < $1.value.order }.map { id, job in
                JobStatus(id: id, component: job.owner.component, purpose: job.purpose, kind: job.kind, state: state.status(of: id))
            }
        }
    }
    /// 现在清理能放掉多少，不含正在用的。
    public func reclaimableBytes(_ scope: CacheScope, of component: ComponentID? = nil) -> Int {
        let isInScope = filter(scope)
        return state.withLock { $0.caches.values.filter { $0.isIdle(in: component) } }.filter { isInScope($0.storage) }.reduce(0) { $0 + $1.bytes }
    }
}
extension CacheStorage {
    fileprivate var isMemory: Bool { if case .memory = self { true } else { false } }
}
extension WorkCenter.CacheScope {
    fileprivate var isMemory: Bool { if case .memory = self { true } else { false } }
}

private final class Service: Workload {
    let center: WorkCenter, owner: Owner
    init(center: WorkCenter, owner: Owner) { self.center = center; self.owner = owner }
    var changes: ChangeSignal { center.changes }
    func begin(_ purpose: String, _ kind: WorkKind, writingTo folder: URL?) throws(ActionError) -> any WorkJob { try center.begin(purpose, kind, folder, owner) }
    func cache(_ label: String, in storage: CacheStorage, bytes: Int, drop: @escaping @Sendable () throws -> Void) throws(ActionError) -> any CacheItem {
        try center.cache(label, storage, bytes, owner, drop)
    }
    nonisolated func ensureSpace(_ bytes: Int64, at folder: URL) async throws(ActionError) { try await center.ensureSpace(bytes, folder, owner) }
}

private final class Job: WorkJob {
    let center: WorkCenter, id: UUID, owner: Owner, hold: Hold
    init(center: WorkCenter, id: UUID, owner: Owner, hold: Hold) { self.center = center; self.id = id; self.owner = owner; self.hold = hold }
    var state: WorkState { center.status(of: id) }
    func pause() { center.setPaused(true, id) }
    func resume() { center.setPaused(false, id) }
    func turn() async throws(ActionError) { _ = try await center.wait(id, owner, nil, 0) }
    func take(_ lane: WorkLane, bytes: Int) async throws(ActionError) -> Hold {
        guard let hold = try await center.wait(id, owner, lane, bytes) else { throw .cancelled }
        return hold
    }
    func offer(_ lane: WorkLane, bytes: Int) throws(ActionError) -> Hold? { try center.offer(id, owner, lane, bytes) }
    func finish() { center.finish(id); hold.release() }
    deinit { center.finish(id) }
}

private final class Item: CacheItem {
    let center: WorkCenter, id: UUID
    init(center: WorkCenter, id: UUID) { self.center = center; self.id = id }
    nonisolated(nonsending) func use() async -> Hold? { await center.use(id) }
    func forget() { center.forget(id) }
    deinit { center.forget(id) }
}
