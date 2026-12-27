import Contracts
import Foundation
import SearchCommon
import Words

/// 已添加目录的独立名称索引（FIL-01、FIL-02、FIL-05、FIL-06）。主线程上只有这一层：照目录清单对账、开关监听、一批批派活；
/// 看磁盘在 `FileTree`，写库在 `IndexStore`，查询在 `IndexReader`。
@MainActor public final class DirectoryIndex: FileIndex {
    public let changes = ChangeSignal()
    private let context: ComponentContext, disk: any FileTree, volumes: any Volumes, feed: any ChangeFeed, now: @Sendable () -> Date
    private var owner: Owner { context.owner }

    /// - Parameter context: 文件组件的上下文：索引存在它的缓存目录里，后台活记在它名下。
    public convenience init(context: ComponentContext) {
        self.init(context: context, disk: SystemFileTree(), volumes: SystemVolumes(), feed: SystemChangeFeed(), now: { Date() })
    }
    init(context: ComponentContext, disk: any FileTree, volumes: any Volumes, feed: any ChangeFeed, now: @escaping @Sendable () -> Date) {
        self.context = context; self.disk = disk; self.volumes = volumes; self.feed = feed; self.now = now
    }

    private var settings = FilesSettings()
    private var places: [UUID: Place] = [:], facts: [UUID: RootFacts] = [:]
    public private(set) var skipped: [CacheRule.Group: Int] = [:]
    private var store: IndexStore?, reader: IndexReader?
    /// 库出了什么事。有它时不听也不写，等用户重试或重建。
    private(set) var failure: StoreFailure?
    /// 损坏后已经自动重来过一次，再坏就不反复试了。
    private var didRepair = false
    private var isClosed = false

    private var settling: Task<Void, Never>?, settlesAgain = false
    private var wantsErase = false, refreshing: Set<UUID> = [], rebuilding: Set<UUID> = []
    private var watches: [UUID: Watch] = [:], mounts: Subscription?
    private var worker: Task<Void, Never>?, job: (any WorkJob)?, hasWork = false, stamp = 0
    private var shown: (roots: [RootStatus], skipped: [CacheRule.Group: Int]) = ([], [:]), sending: Task<Void, Never>?

    /// 对账与派活都停下了；供测试等待。
    var isIdle: Bool { settling == nil && worker == nil }

    /// 一条监听。
    private struct Watch { var volume: Volume, relative: String, task: Task<Void, Never>, hold: Hold }
    /// 刚看到的一个根目录。
    struct Place: Sendable { var plan: RootPlan, volume: Volume? }

    // MARK: 状态

    public var roots: [RootStatus] {
        settings.roots.map { record in
            let place = places[record.id], facts = facts[record.id], display = display(record)
            return RootStatus(id: record.id, title: record.shownTitle, symbol: record.symbol, path: place?.plan.path, display: display, count: facts?.count ?? 0,
                              total: facts?.total, bytes: facts?.bytes ?? 0, checkedAt: facts?.checkedAt, isWatched: isWatched(record), unreadable: display == .unreadable ? facts?.unreadable : nil)
        }
    }
    /// 先说要用户处理的，再说正在做的。
    private func display(_ record: RootRecord) -> RootStatus.Display {
        switch places[record.id]?.plan.reach {
        case .offline: return .offline
        case .denied: return .denied
        case .missing: return .missing
        case .ok, nil: break
        }
        if failure == .newer { return .newer }
        if record.isPaused { return .paused }
        if let failure { return failure == .full ? .full : .failed }
        guard let facts = facts[record.id] else { return .checking }
        if facts.isBusy || facts.mode != Schema.Mode.normal {
            if case .deferred(let reason)? = job?.state { return .deferred(reason) }
            return facts.mode == Schema.Mode.scanning ? .scanning : facts.mode == Schema.Mode.rebuilding ? .rebuilding : .checking
        }
        return facts.unreadable != nil ? .unreadable : .current
    }
    private func isWatched(_ record: RootRecord) -> Bool {
        let relative = places[record.id]?.plan.relative ?? record.relative
        return watches.values.contains { $0.volume.key == record.volume && Relative.parts(relative, below: $0.relative) != nil }
    }
    /// 平时至多每半秒一次，而且没变就不发：存一次文件不该让设置页闪一下。
    private func announce(now: Bool = false) {
        if isClosed { return }
        guard now else {
            if sending == nil {
                sending = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled, let self else { return }
                    sending = nil
                    send()
                }
            }
            return
        }
        sending?.cancel(); sending = nil
        send()
    }
    private func send() {
        let roots = roots
        if (roots, skipped) != shown { shown = (roots, skipped); changes.send() }
    }

    // MARK: 对账

    public func apply(_ settings: FilesSettings) {
        if isClosed { return }
        self.settings = settings
        let known = Set(settings.roots.map(\.id))
        places = places.filter { known.contains($0.key) }; facts = facts.filter { known.contains($0.key) }
        for root in settings.roots { places[root.id]?.plan.isPaused = root.isPaused }
        // 盘接上、断开时重看。一个目录都没有就不听。
        if known.isEmpty { mounts = nil } else if mounts == nil { mounts = volumes.observe { [weak self] in self?.settle() } }
        announce(now: true)
        settle()
    }
    public func refresh(_ root: UUID) {
        failure = nil
        refreshing.insert(root)
        settle()
    }
    public func rebuild(_ root: UUID) {
        // 新版本写的库里分不出单个目录，只能整个重来。
        if failure == .newer { wantsErase = true } else { rebuilding.insert(root) }
        failure = nil
        settle()
    }
    public func clear() async throws(ActionError) {
        wantsErase = true; failure = nil
        settle()
        await settling?.value
        guard wantsErase else { return }
        // 已经说了没清成，之后点「重试」就不能再悄悄清掉。
        wantsErase = false
        throw isClosed || !owner.isActive ? .cancelled : .failed(.file, tr("目录索引删不掉"))
    }

    /// 同时只有一次在做；做的时候又有变化，做完再来一遍。
    private func settle() {
        if isClosed { return }
        if settling != nil { settlesAgain = true; return }
        settling = Task {
            repeat { settlesAgain = false; await settleOnce() } while settlesAgain && !isClosed
            settling = nil
            work()
        }
    }
    private func settleOnce() async {
        let records = settings.roots, excludes = settings.excludes, off = settings.offCacheGroups
        do {
            if let failure {
                await stopWorker(); await stopWatches()
                if failure != .corrupt || didRepair { await store?.close(); return announce(now: true) }
                didRepair = true
                await reader?.close()
                try await write(tr("修复目录索引")) { try await $0.setAside() }
                self.failure = nil; facts = [:]; skipped = [:]
            }
            if wantsErase {
                await stopWorker(); await stopWatches()
                await reader?.close()
                try await write(tr("清除目录索引")) { try await $0.erase() }
                wantsErase = false; didRepair = false; facts = [:]; skipped = [:]
            }
            if records.isEmpty, try !FileManager.default.fileExists(atPath: folder().appending(path: Schema.file).path) { return }
            let found = try await owner.run(tr("查看目录"), work: { [disk, volumes] in records.map { Self.look(at: $0, disk, volumes) } }, commit: { $0 })
            if records != settings.roots { settlesAgain = true; return }
            places = Dictionary(zip(records.map(\.id), found), uniquingKeysWith: { first, _ in first })

            let wanted = outermost(found)
            for (key, watch) in watches where wanted[key]?.volume != watch.volume || wanted[key]?.plan.relative != watch.relative { await stop(key) }
            let starting = wanted.filter { watches[$0.key] == nil }
            // 先取事件位置、开监听，再枚举：扫描途中的改动不会落在两者之间。
            let (report, starts) = try await write(tr("核对目录清单")) { [feed] store in
                try await store.sync(found.map(\.plan), excludes: excludes, off: off, feeds: starting.compactMapValues { place in place.volume.map(feed.position) })
            }
            if isClosed { return }
            for (key, start) in starts { if let place = starting[key], let volume = place.volume { watch(key, place.plan.relative, on: volume, after: start) } }
            accept(report, isSettling: true)
            for root in refreshing { refreshing.remove(root); accept(try await write(tr("刷新目录")) { try await $0.refresh(root) }) }
            for root in rebuilding { rebuilding.remove(root); accept(try await write(tr("重建目录索引")) { try await $0.rebuild(root) }) }
            announce(now: true)
        } catch let error as StoreFailure { fail(error) } catch {
            // 停用、取消不算。取不到存放的目录才是真的写不了。
            if owner.isActive, !isClosed, error as? ActionError != .cancelled { failure = .other(-1); announce(now: true) }
        }
    }
    private nonisolated static func look(at record: RootRecord, _ disk: any FileTree, _ volumes: any Volumes) -> Place {
        var plan = RootPlan(key: record.id, isPaused: record.isPaused, reach: .offline, volume: record.volume, relative: record.relative)
        guard let volume = volumes.find(record.volume) else { return Place(plan: plan, volume: nil) }
        let path = volume.path(of: record.relative)
        plan.path = path; plan.isLocal = volume.isLocal; plan.hasStableIDs = volume.hasStableIDs; plan.device = volume.device
        switch disk.look(path) {
        case .missing: plan.reach = .missing
        case .denied: plan.reach = .denied
        case .failed: plan.reach = .offline
        case .found(var item):
            // 只改了大小写的，按旧写法照样看得到，系统事件却照新写法给：一律以盘上的为准。
            if let real = volumes.locate(path), real.volume.key == volume.key, real.relative != plan.relative, Relative.isSameIgnoringCase(real.relative, plan.relative) {
                plan.relative = real.relative; plan.path = volume.path(of: real.relative)
                item.name = (real.relative as NSString).lastPathComponent
            }
            plan.item = item
            plan.reach = item.kind != .folder ? .missing : disk.canEnter(path) ? .ok : .denied
        }
        return Place(plan: plan, volume: volume)
    }
    /// 每一组套着的目录只听最外面那个。暂停的不听；网络卷的事件不全，也不听，靠手动刷新。
    private func outermost(_ found: [Place]) -> [UUID: Place] {
        let alive = found.filter { $0.plan.isWorkable && $0.plan.isLocal }
        var kept: [UUID: Place] = [:]
        for (index, place) in alive.enumerated() {
            let isInside = alive.enumerated().contains { other, outer in
                other != index && outer.plan.volume == place.plan.volume && Relative.parts(place.plan.relative, below: outer.plan.relative) != nil
                    && (outer.plan.relative != place.plan.relative || other < index)
            }
            if !isInside { kept[place.plan.key] = place }
        }
        return kept
    }

    // MARK: 监听

    private func watch(_ key: UUID, _ relative: String, on volume: Volume, after last: UInt64?) {
        let batches = feed.watch(relative, on: volume, after: last)
        let task = Task { [weak self] in
            for await batch in batches {
                guard let self, !Task.isCancelled else { return }
                do { if let report = try await write(tr("记下改动"), { try await $0.take(batch, for: key) }) { accept(report) } }
                catch let error as StoreFailure { return fail(error) } catch { return }
            }
        }
        watches[key] = Watch(volume: volume, relative: relative, task: task, hold: owner.ledger.hold(label: tr("目录监听"), for: owner))
    }
    private func stop(_ key: UUID) async {
        guard let watch = watches.removeValue(forKey: key) else { return }
        watch.task.cancel()
        await watch.task.value
        // 存不下就从更早的地方接着听，只是多看几个目录。
        try? await store?.stopped(key)
        watch.hold.release()
    }
    private func stopWatches() async { for key in Array(watches.keys) { await stop(key) } }

    // MARK: 派活

    private func work() {
        guard worker == nil, hasWork, failure == nil, !isClosed, owner.isActive else { return }
        let job: any WorkJob, waiting: Subscription
        do throws(ActionError) {
            let workload = try context.service(.workload)
            job = try workload.begin(tr("目录索引"), .background, writingTo: folder())
            waiting = workload.changes.observe { [weak self] in self?.announce(now: true) }
        } catch { return fail(.other(-1)) }
        self.job = job
        worker = Task {
            while hasWork, failure == nil, !Task.isCancelled {
                do {
                    try await job.turn()
                    // 清单刚变或有目录不对劲，等对完账再派：用户按了暂停的，一批都不能多做。
                    if settling != nil { break }
                    accept(try await write(tr("扫描目录")) { try await $0.step() })
                } catch let error as StoreFailure { fail(error) } catch { break }
            }
            waiting.cancel(); job.finish()
            self.job = nil; worker = nil
            if !hasWork { didRepair = false }
            announce()
            // 刚收尾又来了新的。
            if settling == nil, !Task.isCancelled { work() }
        }
    }
    private func stopWorker() async {
        worker?.cancel(); job?.finish()
        await worker?.value
    }
    /// - Parameter isSettling: 正在对账给的，刚刚看过，不必为它再来一遍。
    private func accept(_ report: StoreReport, isSettling: Bool = false) {
        if isClosed { return }
        if report.stamp > stamp {
            stamp = report.stamp; hasWork = report.hasWork
            if let new = report.roots { facts = new.filter { places[$0.key] != nil } }
            if let new = report.skipped { skipped = new.reduce(into: [:]) { if let group = CacheRule.named($1.key)?.group { $0[group, default: 0] += $1.value } } }
        }
        if !report.lost.isEmpty, !isSettling { settle() } else if hasWork { work() } else { job?.finish() }
        announce()
    }
    private func fail(_ error: StoreFailure) {
        if error == .interrupted || isClosed { return }
        failure = error
        announce(now: true)
        settle()
    }

    // MARK: 库

    private func folder() throws(ActionError) -> URL { try context.service(.dataFolder).url(.cache) }
    /// `Owner.run` 会把不认识的错误抹平，所以库的错误装在结果里带出来。
    private func write<T: Sendable>(_ purpose: String, _ body: @escaping @Sendable (IndexStore) async throws -> T) async throws -> T {
        if store == nil { store = IndexStore(folder: try folder(), disk: disk, now: now) }
        let store = store!
        return try await owner.run(purpose, work: { () -> Result<T, StoreFailure> in
            do { return .success(try await body(store)) } catch { return .failure(error as? StoreFailure ?? .other(-1)) }
        }, commit: { $0 }).get()
    }

    // MARK: 查询

    /// 在后台问库。
    private func read<T: Sendable>(_ body: @escaping @Sendable (IndexReader, [RootView], StopFlag) async throws -> T) async throws(ActionError) -> T {
        // 刚启动，还不知道各个目录在不在。
        if settings.roots.contains(where: { places[$0.id] == nil }) { await settling?.value }
        // 移走又移回、权限给回来，都没有通知：用到的时候再看一眼，回来了就先接上。
        let gone = settings.roots.compactMap { places[$0.id]?.plan }.filter { $0.isLocal && [.missing, .denied].contains($0.reach) }.compactMap(\.path)
        if !gone.isEmpty, try await owner.run(tr("查看目录"), work: { [disk] in gone.contains(where: disk.canEnter) }, commit: { $0 }) {
            settle()
            await settling?.value
        }
        if isClosed { throw .cancelled }
        if reader == nil { reader = IndexReader(folder: try folder(), disk: disk) }
        let reader = reader!, flag = StopFlag()
        let views = settings.roots.map { root in
            RootView(id: root.id, title: root.title, path: places[root.id]?.plan.path, display: display(root), isPaused: root.isPaused, isLocal: places[root.id]?.volume?.isLocal ?? false)
        }
        let result = try await owner.run(tr("查目录索引"), work: {
            await withTaskCancellationHandler { () -> Result<T, StoreFailure> in
                do { return .success(try await body(reader, views, flag)) } catch { return .failure(error as? StoreFailure ?? .other(-1)) }
            } onCancel: { flag.raise() }
        }, commit: { $0 })
        switch result {
        case .success(let answer): return answer
        case .failure(.interrupted): throw .cancelled
        case .failure(let error):
            if error == .corrupt { fail(error) }
            throw .failed(.file, tr("目录索引读不出来"))
        }
    }
    private func find(_ query: FileQuery, limit: Int, isSkipped: Bool) async throws(ActionError) -> Found {
        let found = try await read { [now = now()] in try await $0.find(query, limit: limit, isSkipped: isSkipped, now: now, in: $1, by: $2) }
        if !found.lost.isEmpty {
            for (key, display) in found.lost { places[key]?.plan.reach = display == .missing ? .missing : .denied }
            announce(now: true)
            settle()
        }
        return found
    }
    public func querySkipped(_ query: FileQuery, limit: Int) async throws(ActionError) -> [FileHit] {
        let hits = try await find(query, limit: limit, isSkipped: true).hits
        return hits.filter { hit in settings.roots.contains { $0.id == hit.root && !display($0).hidesResults } }
    }
    public func skips(_ paths: [String]) async throws(ActionError) -> [String: CacheRule.ID] { try await read { reader, roots, _ in try await reader.skips(paths, in: roots) } }
    public func locate(_ folder: URL) async -> RootRecord? {
        guard let found = await RootRecord.locate(folder.path, volumes) else { return nil }
        return settings.roots.first { $0.isSame(as: found, at: places[$0.id]?.plan.path) } ?? found
    }
    public func query(_ query: FileQuery, limit: Int) async throws(ActionError) -> IndexAnswer {
        let found = try await find(query, limit: limit, isSkipped: false)
        // 查的时候目录可能刚断开、撤了权。
        let now = Dictionary(settings.roots.map { ($0.id, display($0)) }, uniquingKeysWith: { first, _ in first })
        func isHidden(_ id: UUID) -> Bool { now[id]?.hidesResults ?? true }
        var answer = IndexAnswer(hits: found.hits.filter { !isHidden($0.root!) }, links: found.links.filter { !isHidden($0.root!) }, stale: found.stale.filter { !isHidden($0) }, counts: found.counts)
        for hit in found.hits where isHidden(hit.root!) { answer.counts[FileQuery.category(of: hit.name, hit.kind)]?.value -= 1 }
        for id in found.hidden.union(found.hits.compactMap(\.root)) where isHidden(id) { answer.hidden[id] = now[id] }
        // 限定的目录里面单独添加的，结果也算在内，没扫完一样要说。
        let outer = query.place?.root.flatMap { places[$0]?.plan }
        func isAsked(_ id: UUID) -> Bool {
            guard let place = query.place, place.root != id else { return true }
            guard let outer, let plan = places[id]?.plan, plan.volume == outer.volume else { return false }
            return Relative.parts(plan.relative, below: Relative.join(outer.relative, place.path)) != nil
        }
        for root in settings.roots where isAsked(root.id) {
            if [.newer, .full, .failed].contains(display(root)) { answer.stopped.insert(root.id); continue }
            guard facts[root.id].map({ $0.mode != Schema.Mode.normal }) ?? true else { continue }
            // 没扫完又看不到的，不能说成没有这个文件。
            if isHidden(root.id) { answer.hidden[root.id] = now[root.id] } else { answer.incomplete.insert(root.id) }
        }
        if !answer.incomplete.isEmpty || !answer.stopped.isEmpty { for category in answer.counts.keys { answer.counts[category]?.isExact = false } }
        return answer
    }
    public func isCurrent(_ hit: FileHit) -> Bool {
        guard let id = hit.root, let record = settings.roots.first(where: { $0.id == id }), !display(record).hidesResults, let plan = places[id]?.plan else { return false }
        guard plan.hasStableIDs, let inode = hit.inode else { return true }
        return if case .found(let item) = disk.look(hit.path) { item.inode == inode } else { false }
    }
    public func searchEnded() { if let reader { Task { await reader.close() } } }

    public func shutdown() async {
        isClosed = true
        mounts = nil; sending?.cancel(); sending = nil
        settling?.cancel()
        await stopWorker()
        await settling?.value
        // 对账收尾时可能又派了活、开了监听。
        await stopWorker()
        await stopWatches()
        await store?.close()
        await reader?.close()
    }
}
extension RootRecord {
    var symbol: String { !relative.isEmpty ? "folder" : path == "/" ? "internaldrive" : "externaldrive" }
}
