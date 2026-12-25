import Contracts
import Foundation
@testable import SearchApps
import Synchronization
import ToolkitTestSupport

/// 内存里的应用文件夹，记下每次列目录与读包信息。
final class FakeAppFolders: AppFolders {
    struct Package { var info: AppInfo, modified: Date?, real: String? }
    private struct State { var apps: [String: Package] = [:], listed: [String] = [], read: [String] = [] }
    private let state = Mutex(State())
    /// 设了就在列目录时停住，直到放行。
    let stop = Mutex<DispatchSemaphore?>(nil)

    func put(_ path: String, _ name: String? = nil, id: String? = "app", version: String? = "1.0", others: [String] = [], modified: Date = .init(timeIntervalSince1970: 1), real: String? = nil) {
        let file = String((path as NSString).lastPathComponent.dropLast(4))
        state.withLock { $0.apps[path] = Package(info: AppInfo(bundleID: id, version: version, name: name ?? file, others: [file] + others), modified: modified, real: real) }
    }
    func remove(_ path: String) { state.withLock { $0.apps[path] = nil } }
    var listed: [String] { state.withLock { $0.listed } }
    var reads: [String] { state.withLock { $0.read } }

    func list(_ root: String) -> [FoundApp] {
        state.withLock { $0.listed.append(root) }
        stop.withLock { $0 }?.wait()
        return state.withLock { state in
            state.apps.filter { $0.key == root || $0.key.hasPrefix(root + "/") }.sorted { $0.key < $1.key }
                .map { FoundApp(path: $0.key, real: $0.value.real ?? $0.key, modified: $0.value.modified) }
        }
    }
    func read(_ path: String) -> AppInfo? { state.withLock { $0.read.append(path); return $0.apps[path]?.info } }
    func real(_ path: String) -> String { state.withLock { $0.apps[path]?.real ?? path } }
    func title(of folder: String) -> String { (folder as NSString).lastPathComponent }
    func contents(_ path: String) -> String? { state.withLock { $0.apps[path] == nil ? nil : "\(path)/Contents" } }
}

@MainActor final class FakeWorkspace: Workspace {
    enum Call: Equatable { case open(String, newInstance: Bool), hide(String), quit(String, force: Bool) }
    var copies: [String: [String]] = [:]
    /// 设了就打不开。
    var failure: ActionError?
    private(set) var calls: [Call] = []
    /// 正在运行的真实路径。
    var live: Set<String> = []
    /// 收到退出请求后还赖着不走（在问要不要保存）；`refuses` 是连请求都不接。
    var isAsking = false, refuses = false
    func running(_ bundleID: String) -> [String] { copies[bundleID] ?? [] }
    func runningApps() -> Set<String> { live }
    func hide(_ path: String) -> Bool { calls.append(.hide(path)); return !refuses }
    func quit(_ path: String, force: Bool) -> Bool {
        calls.append(.quit(path, force: force))
        if refuses { return false }
        if force || !isAsking { live.remove(path) }
        return true
    }
    func open(_ app: URL, newInstance: Bool) async throws(ActionError) {
        calls.append(.open(app.path, newInstance: newInstance))
        if let failure { throw failure }
    }
}

/// 真实的运行时加本组件；系统的部分全是替身，不列真的目录，也不启动任何应用。
@MainActor final class AppsBench {
    let bench = Bench(plugin: "search", AppsComponent.self), disk = FakeAppFolders(), workspace = FakeWorkspace()
    let text = FakeTextClipboard()
    var fakes: HostFakes { bench.fakes }
    init() {
        bench.addHostServices()
        bench.capabilities.register(.appFolders) { [disk] _ in disk }
        bench.capabilities.register(.appWorkspace) { [workspace] _ in workspace }
        bench.capabilities.register(.clipboard) { [text] _ in text }
        disk.put("/Applications/流水账.app", id: "ledger", version: "2.4.1", others: ["Ledger"])
        disk.put(Self.personal, id: "ledger", version: "1.9.0")
        disk.put("/Applications/量时照.app", id: "meter", version: "3.0")
    }
    static let personal = URL.homeDirectory.appending(path: "Applications/流水账.app").path
    var component: AppsComponent { get throws { try bench.runtime.activate("search.apps").0 as! AppsComponent } }
    var preferences: any Preferences { fakes.vault.preferences("search.apps", version: 1) }
    var settings: AppsSettings {
        get { .load(preferences) }
        set { try! preferences.save(newValue); bench.instance(AppsComponent.self)?.reload() }
    }

    /// 一次查询的全部批次。
    @MainActor final class Answer {
        var batches: [SearchBatch] = [], task: Task<Void, Never>?
        var items: [SearchResult] { batches.last?.items ?? [] }
        var isDone: Bool { batches.last?.isFinal == true }
    }
    func start(_ text: String, session: UUID = UUID()) throws -> Answer {
        let answer = Answer()
        answer.task = try component.search("apps", SearchRequest(session: session, text: text)) { answer.batches.append($0) }
        return answer
    }
    func search(_ text: String, session: UUID = UUID()) async throws -> [SearchResult] {
        let answer = try start(text, session: session)
        await answer.task?.value
        return answer.items
    }
    func act(_ id: String, on item: SearchResult) async throws(ActionError) {
        guard case .run(let run)? = item.actions.first(where: { $0.id == id })?.effect else { throw .notAccepted }
        try await run()
    }
}
/// 只收文字，不碰系统剪贴板。
@MainActor final class FakeTextClipboard: Clipboard {
    private(set) var written: [String] = []
    func write(_ content: Content) async throws(ActionError) { if case .text(let text) = content { written.append(text) } }
    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content { throw .notAccepted }
}

/// 从建它起花掉的时间：处理器算了多久，加上什么也没在算的时候。机器空闲时不少于墙钟；机器忙时，轮不到处理器的那段不算。
/// 数的是整个进程，所以限时的用例各在自己的子进程里跑（`processExitsWith`，里面抛出的错误要接住，不然算崩溃）。与 `SearchFilesTests` 里的是同一份：两个测试目标互相看不到。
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
