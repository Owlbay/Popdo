import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Synchronization
import ToolkitTestSupport

/// 按脚本作答的系统索引。
final class FakeSpotlight: Spotlight {
    struct State {
        /// 名称、正文两路各自的批次。
        var names: [[SpotlightFile]] = [], contents: [[SpotlightFile]] = []
        /// 没有系统索引的目录；nil 是全都没有。
        var missing: Set<String>? = []
        /// 设了就在给完批次后停住，直到放行。
        var holdsNames = false, holdsContents = false
        var error: (any Error)?
        var probes: [String] = [], searches: [SpotlightSearch] = [], held: [AsyncThrowingStream<[SpotlightFile], any Error>.Continuation] = [], ended = 0
    }
    let state = Mutex(State())
    func set(_ change: (inout State) -> Void) { state.withLock { change(&$0) } }
    func get<T: Sendable>(_ read: (State) -> T) -> T { state.withLock { read($0) } }

    func isIndexed(_ folder: String) -> Bool { state.withLock { $0.probes.append(folder); return $0.missing.map { !$0.contains(folder) } ?? false } }
    func find(_ search: SpotlightSearch) -> AsyncThrowingStream<[SpotlightFile], any Error> {
        AsyncThrowingStream { continuation in
            continuation.onTermination = { [weak self] _ in self?.state.withLock { $0.ended += 1 } }
            state.withLock { $0.searches.append(search) }
            let now = state.withLock { $0 }
            for batch in search.inContents ? now.contents : now.names { continuation.yield(batch) }
            // 结束会当场回调上面那句，不能在锁里做。
            if search.inContents ? now.holdsContents : now.holdsNames { state.withLock { $0.held.append(continuation) } } else { continuation.finish(throwing: now.error) }
        }
    }
    /// 停住的那几路补一批再结束。
    func release(_ files: [SpotlightFile] = []) {
        for continuation in state.withLock({ state in defer { state.held = [] }; return state.held }) { continuation.yield(files); continuation.finish() }
    }
}

/// 内存里的磁盘，记下看过、列过哪些路径。平时不该列目录，列过就数得出来。
final class FakeDisk: FileDisk {
    private let state = Mutex<(items: [String: FileLook], looked: [String], texts: [String: String], listed: [String])>(([:], [], [:], []))
    /// 打开文件夹时给什么；没写的照上面放进去的那些。
    private let looks = Mutex<[String: FolderLook]>([:])
    /// 开着时一看磁盘就再也不返回，像等授权、网络盘不答复。
    private let stuck = Mutex<(paths: Set<String>, calls: Int)>(([], 0)), mounted = Mutex<[String]>([])
    /// 各个文件夹打开过几次。
    private let opens = Mutex<[String]>([])
    var opened: [String] { opens.withLock { $0 } }
    var stuckCalls: Int { stuck.withLock { $0.calls } }
    func stick(_ paths: String...) { stuck.withLock { $0.paths.formUnion(paths) } }
    private func wait(_ path: String) {
        guard stuck.withLock({ state in if state.paths.contains(path) { state.calls += 1; return true } else { return false } }) else { return }
        while stuck.withLock({ $0.paths.contains(path) }) { Thread.sleep(forTimeInterval: 0.02) }
    }
    func isStuck(_ path: String) -> Bool { stuck.withLock { $0.paths.contains(path) } }
    func unstick(_ path: String) { stuck.withLock { _ = $0.paths.remove(path) } }
    func unstick() { stuck.withLock { $0.paths = [] } }
    func open(_ path: String, _ look: FolderLook) { looks.withLock { $0[path] = look } }
    func mount(_ paths: String...) { mounted.withLock { $0 = paths } }
    func volumes() -> [String] { wait("/Volumes"); return mounted.withLock { $0 } }
    /// 插着的盘：编号与挂在哪里；问过哪些位置。
    private let drives = Mutex<(mounts: [String: String], asked: [String])>((["boot": "/"], []))
    var asked: [String] { drives.withLock { $0.asked } }
    func plug(_ volume: String, at path: String?) { drives.withLock { $0.mounts[volume] = path } }
    func spot(of path: String) -> VolumeSpot? {
        drives.withLock { drives in
            drives.asked.append(path)
            return drives.mounts.filter { FilePlaces.contains(path, in: $0.value) }.max { $0.value.count < $1.value.count }.map { VolumeSpot(volume: $0.key, relative: String(path.dropFirst($0.value.count).drop { $0 == "/" })) }
        }
    }
    func path(of spot: VolumeSpot) -> String? {
        drives.withLock { drives in
            drives.asked.append(spot.relative)
            return drives.mounts[spot.volume].map { spot.relative.isEmpty ? $0 : ($0 == "/" ? "" : $0) + "/" + spot.relative }
        }
    }
    /// 指向文件夹的链接；卡住的写成「→路径」。
    private let leading = Mutex<Set<String>>([])
    func lead(_ paths: String...) { leading.withLock { $0.formUnion(paths) } }
    func leadsToFolder(_ path: String) -> Bool { wait("→" + path); return leading.withLock { $0.contains(path) } }
    func folder(_ path: String) { put(path, .found(FileFacts(kind: .folder, device: 1, inode: UInt64(path.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) & 0xffffff })))) }
    func list(_ folder: String, limit: Int) -> FolderLook {
        opens.withLock { $0.append(folder) }
        wait(folder)
        if let look = looks.withLock({ $0[folder] }) { return look }
        return state.withLock { state in
            let items = state.items.filter { ($0.key as NSString).deletingLastPathComponent == folder && $0.key != folder }
            if state.items[folder] == nil, items.isEmpty { return .missing }
            let found = items.compactMap { path, look in if case .found(let facts) = look { FolderItem(name: (path as NSString).lastPathComponent, facts: facts) } else { nil } }
            return .found(FolderContents(path: folder, items: Array(found.prefix(limit)), isCut: found.count > limit))
        }
    }
    func put(_ path: String, _ look: FileLook = .found(FileFacts(kind: .file))) { state.withLock { $0.items[path] = look } }
    func put(_ path: String, text: String) { put(path); state.withLock { $0.texts[path] = text } }
    var looked: [String] { state.withLock { $0.looked } }
    var listed: [String] { state.withLock { $0.listed } }
    func head(_ path: String, _ count: Int) -> Data? { state.withLock { Data(($0.texts[path] ?? "").utf8.prefix(count)) } }
    /// 用 `open` 写明打不开的读不了。
    func names(in folder: String) -> [String]? {
        wait(folder)
        let isUnreadable = switch looks.withLock({ $0[folder] }) { case nil, .found: false; default: true }
        return state.withLock { $0.listed.append(folder); return isUnreadable ? nil : $0.items.keys.filter { ($0 as NSString).deletingLastPathComponent == folder }.map { ($0 as NSString).lastPathComponent } }
    }
    func look(_ path: String) -> FileLook { wait(path); return state.withLock { $0.looked.append(path); return $0.items[path] ?? .missing } }
}

@MainActor final class FakeFileIndex: FileIndex {
    let changes = ChangeSignal()
    var roots: [RootStatus] = [] { didSet { changes.send() } }
    var answer: (FileQuery) -> IndexAnswer = { _ in IndexAnswer() }
    var error: ActionError?
    var replaced: Set<String> = []
    var gate: Gate?
    private(set) var applied: [FilesSettings] = [], queries: [FileQuery] = [], refreshed: [UUID] = [], rebuilt: [UUID] = [], cleared = 0, ended = 0, shutdowns = 0
    func apply(_ settings: FilesSettings) { applied.append(settings) }
    func query(_ query: FileQuery, limit: Int) async throws(ActionError) -> IndexAnswer {
        queries.append(query)
        await gate?.wait()
        if let error { throw error }
        return answer(query)
    }
    func isCurrent(_ hit: FileHit) -> Bool { !replaced.contains(hit.path) }
    var skipped: [CacheRule.Group: Int] = [:] { didSet { changes.send() } }
    var skippedHits: [FileHit] = []
    func querySkipped(_ query: FileQuery, limit: Int) async throws(ActionError) -> [FileHit] { skippedHits }
    func skips(_ paths: [String]) async throws(ActionError) -> [String: CacheRule.ID] { [:] }
    private(set) var located: [String] = []
    /// 加不上的。
    var lost: Set<String> = []
    func locate(_ folder: URL) async -> RootRecord? { located.append(folder.path); return lost.contains(folder.path) ? nil : RootRecord(title: folder.lastPathComponent, path: folder.path, volume: "v", relative: String(folder.path.dropFirst())) }
    func refresh(_ root: UUID) { refreshed.append(root) }
    func rebuild(_ root: UUID) { rebuilt.append(root) }
    func clear() async { cleared += 1 }
    func searchEnded() { ended += 1 }
    func shutdown() async { shutdowns += 1 }
}

@MainActor final class FakeTextClipboard: Clipboard {
    private(set) var written: [String] = [], files: [FileRef] = []
    func write(_ content: Content) async throws(ActionError) { switch content { case .text(let text): written.append(text); case .file(let file): files.append(file); default: break } }
    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content { throw .notAccepted }
}

/// 真实的运行时加本组件；系统的部分全是替身，不看真的文件，也不问真的 Spotlight。
@MainActor final class FilesBench {
    static let home = URL.homeDirectory.path, work = home + "/Work", contracts = home + "/Work/合同"
    // 各用例并行时主线程排队就可能超过平时的 200 毫秒；卡住的照样会失败。
    let bench: Bench, spotlight = FakeSpotlight(), disk = FakeDisk(), index = FakeFileIndex(), text = FakeTextClipboard()
    let workID = UUID(), contractsID = UUID()
    var fakes: HostFakes { bench.fakes }

    /// - Parameters:
    ///   - hasIndex: 假的时候当作没有装独立索引。
    ///   - others: 一起装着的别的功能。
    init(hasIndex: Bool = true, with others: any Component.Type...) {
        bench = Bench([PluginManifest(id: "search", title: "search", components: [FilesComponent.manifest])] + (others.isEmpty ? [] : [PluginManifest(id: "others", title: "others", components: others.map { $0.manifest })]),
                      types: [FilesComponent.self] + others, grace: .seconds(1))
        bench.addHostServices()
        bench.capabilities.register(.spotlight) { [spotlight] _ in spotlight }
        bench.capabilities.register(.fileDisk) { [disk] _ in disk }
        bench.capabilities.register(.clipboard) { [text] _ in text }
        if hasIndex { bench.capabilities.register(.fileIndex) { [index] _ in index } }
    }
    /// 产品真去等那些停住的，用例会挂死，占住全机的测试锁：到时候放开，由调用处断言它们本该还停着。只用在 `Cost` 说的子进程里。
    func freeLater() { Thread.detachNewThread { [disk, spotlight] in Thread.sleep(forTimeInterval: 30); disk.unstick(); spotlight.release() } }
    /// 添加「工作目录」与它里面的「合同」。
    func addRoots(_ display: RootStatus.Display = .current) throws {
        settings.roots = [RootRecord(id: workID, title: "工作目录", path: Self.work, volume: "v", relative: "w"), RootRecord(id: contractsID, title: "合同", path: Self.contracts, volume: "v", relative: "w/c")]
        index.roots = [RootStatus(id: workID, title: "工作目录", path: Self.work, display: display), RootStatus(id: contractsID, title: "合同", path: Self.contracts, display: .current)]
    }
    var preferences: any Preferences { fakes.vault.preferences("search.files", version: 1) }
    var settings: FilesSettings {
        get { .load(preferences) }
        set { try! preferences.save(newValue); bench.instance(FilesComponent.self)?.reload() }
    }
    func component() async throws -> FilesComponent {
        if let live = bench.instance(FilesComponent.self) { return live }
        _ = try await bench.router.start(Invocation(action: "search.files.sync", source: .resume)).value.get()
        return bench.instance(FilesComponent.self)!
    }

    /// 一次查询的全部批次。
    @MainActor final class Answer {
        var batches: [SearchBatch] = [], task: Task<Void, Never>?
        var last: SearchBatch? { batches.last }
        var items: [SearchResult] { last?.items ?? [] }
        var titles: [String] { items.map(\.title) }
        var isDone: Bool { last?.isFinal == true }
        var notices: [String] { last?.notices.map(\.text) ?? [] }
    }
    func start(_ text: String, _ tokens: [SearchToken] = [], session: UUID = UUID(), only category: SearchCategory? = nil, scope: Set<SearchCategory>? = nil) async throws -> Answer {
        let answer = Answer(), component = try await component()
        answer.task = component.search("files", SearchRequest(session: session, text: text, tokens: tokens, category: category, scope: scope)) { answer.batches.append($0) }
        return answer
    }
    /// 像面板那样先提标签再查，等到查完。
    func search(_ text: String, session: UUID = UUID(), only category: SearchCategory? = nil, scope: Set<SearchCategory>? = nil) async throws -> Answer {
        let lifted = FilesComponent.lift("files", text)
        let answer = try await start(lifted?.rest ?? text, lifted?.tokens ?? [], session: session, only: category, scope: scope)
        await answer.task?.value
        return answer
    }
    /// 像面板那样先复核再执行。
    func act(_ id: String, on item: SearchResult) async throws(ActionError) {
        if let reason = await item.verify?() { throw .failed(.file, reason) }
        guard case .run(let run)? = item.actions.first(where: { $0.id == id })?.effect else { throw .notAccepted }
        try await run()
    }
    func rewrite(_ action: SearchResult.Action?) -> (text: String, tokens: [SearchToken])? { if case .rewrite(let text, let tokens)? = action?.effect { (text, tokens) } else { nil } }
    /// 点一个会改写输入行的动作，再照改写后的查一遍。
    func follow(_ action: SearchResult.Action?) async throws -> Answer {
        guard let next = rewrite(action) else { throw ActionError.notAccepted }
        let answer = try await start(next.text, next.tokens)
        await answer.task?.value
        return answer
    }
}
func file(_ path: String, day: Double = 0, size: Int64? = nil, kind: FileHit.Kind = .file) -> SpotlightFile {
    SpotlightFile(path: path, kind: kind, modified: Date(timeIntervalSince1970: 1_790_000_000 + day * 86400), size: size)
}

/// 从建它起花掉的时间：处理器算了多久，加上什么也没在算的时候。机器空闲时不少于墙钟；机器忙时，轮不到处理器的那段不算。
/// 数的是整个进程，所以限时的用例各在自己的子进程里跑（`processExitsWith`，里面抛出的错误要接住，不然算崩溃）：同一个进程里一百多条挤着主线程，排一次队就要几百毫秒。
struct Cost {
    private let start = Self.now
    private static var now: (wall: UInt64, busy: UInt64, runnable: UInt64) {
        var info = rusage_info_v4()
        let code = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        precondition(code == 0)
        return (mach_absolute_time(), info.ri_user_time + info.ri_system_time, info.ri_runnable_time)
    }
    var spent: Duration {
        let now = Self.now, wall = now.wall - start.wall, runnable = now.runnable - start.runnable   // 能跑的时间：在跑的与等处理器的
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        return .nanoseconds(Int64((now.busy - start.busy + (wall > runnable ? wall - runnable : 0)) * UInt64(base.numer) / UInt64(base.denom)))
    }
}
