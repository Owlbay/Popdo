import Contracts
import Foundation
@testable import SearchApps
import SearchCommon
import SearchFiles
@testable import SearchIndex
import Synchronization
import ToolkitTestSupport

/// 只看得见 `root` 里面的真实应用文件夹，并记下列过哪些目录。系统固定的三个一律是空的，不碰用户的。
final class OwnAppFolders: AppFolders {
    private let root: String, disk = SystemAppFolders(), asked = Mutex<[String]>([])
    init(_ root: String) { self.root = root }
    var listed: [String] { asked.withLock { $0 } }
    private func isOwn(_ path: String) -> Bool { path.hasPrefix(root) }
    func list(_ root: String) -> [FoundApp] { asked.withLock { $0.append(root) }; return isOwn(root) ? disk.list(root) : [] }
    func read(_ path: String) -> AppInfo? { isOwn(path) ? disk.read(path) : nil }
    func real(_ path: String) -> String { isOwn(path) ? disk.real(path) : path }
    func title(of folder: String) -> String { isOwn(folder) ? disk.title(of: folder) : (folder as NSString).lastPathComponent }
    func contents(_ path: String) -> String? { isOwn(path) ? disk.contents(path) : nil }
}
/// `root` 里的看真的磁盘；个人目录里的由测试说有哪些，不去碰。
final class OwnFileDisk: FileDisk {
    private let root: String, disk = SystemFileDisk(), known = Mutex<Set<String>>([])
    init(_ root: String) { self.root = root }
    func add(_ path: String) { _ = known.withLock { $0.insert(path) } }
    func look(_ path: String) -> FileLook { path.hasPrefix(root) ? disk.look(path) : known.withLock { $0.contains(path) } ? .found(FileFacts(kind: .file)) : .missing }
    func head(_ path: String, _ count: Int) -> Data? { path.hasPrefix(root) ? disk.head(path, count) : Data() }
    func list(_ folder: String, limit: Int) -> FolderLook { folder.hasPrefix(root) ? disk.list(folder, limit: limit) : .missing }
    func volumes() -> [String] { [] }
    func leadsToFolder(_ path: String) -> Bool { path.hasPrefix(root) && disk.leadsToFolder(path) }
    func names(in folder: String) -> [String]? { folder.hasPrefix(root) ? disk.names(in: folder) : [] }
    /// 别处的盘认得出，只是不看上面有什么。
    func spot(of path: String) -> VolumeSpot? { path.hasPrefix(root) ? disk.spot(of: path) : nil }
    func path(of spot: VolumeSpot) -> String? { disk.path(of: spot) }
}
@MainActor final class NoteWorkspace: Workspace {
    private(set) var opened: [String] = []
    func running(_ bundleID: String) -> [String] { [] }
    func runningApps() -> Set<String> { [] }
    func hide(_ path: String) -> Bool { false }
    func quit(_ path: String, force: Bool) -> Bool { false }
    func open(_ app: URL, newInstance: Bool) async throws(ActionError) { opened.append(app.path) }
}
/// 系统索引的替身。平时当场答「没有」；`hold()` 以后每次查询先停住，`release` 才给结果。
final class HeldSpotlight: Spotlight {
    private struct State { var probes = 0, searches: [SpotlightSearch] = [], held: [AsyncThrowingStream<[SpotlightFile], any Error>.Continuation] = [], ended = 0, holds = false, isOff = false }
    private let state = Mutex(State())
    var probes: Int { state.withLock { $0.probes } }
    var searches: [SpotlightSearch] { state.withLock { $0.searches } }
    var ended: Int { state.withLock { $0.ended } }
    func hold(_ isOn: Bool = true) { state.withLock { $0.holds = isOn } }
    /// 这台电脑没有系统索引。
    func turnOff() { state.withLock { $0.isOff = true } }
    func isIndexed(_ folder: String) -> Bool { state.withLock { $0.probes += 1; return !$0.isOff } }
    func find(_ search: SpotlightSearch) -> AsyncThrowingStream<[SpotlightFile], any Error> {
        AsyncThrowingStream { continuation in
            continuation.onTermination = { [weak self] _ in self?.state.withLock { $0.ended += 1 } }
            // 结束会当场回调上面那句，不能在锁里做。
            if !state.withLock({ $0.searches.append(search); $0.held.append(continuation); return $0.holds }) { continuation.finish() }
        }
    }
    func release(_ index: Int, _ paths: String...) {
        let one = state.withLock { $0.held[index] }
        one.yield(paths.map { SpotlightFile(path: $0, kind: .file) }); one.finish()
    }
}
@MainActor final class NoteClipboard: Clipboard {
    private(set) var written: [String] = []
    func write(_ content: Content) async throws(ActionError) { if case .text(let text) = content { written.append(text) } }
    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content { throw .notAccepted }
}

/// 收图片的功能，只记下收到的文件。
@MainActor final class PictureDesk: Component {
    nonisolated static let manifest = ComponentManifest(id: "desk", title: "编辑", enabledByDefault: true, actions: [
        ActionDescriptor(id: "desk.edit", title: "编辑", symbol: "pencil", accepts: [.image, .file], entries: [.resultPanel]),
    ])
    private(set) var got: [FileRef] = []
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { if case .file(let file) = call.input { got.append(file) }; return .empty }
    func shutdown() async throws(ActionError) {}
}

/// 真实的路由、运行时、两个组件与独立索引，跑在自己建的临时目录里。只有系统搜索、打开应用、剪贴板与宿主面板是替身。
@MainActor final class SearchWorld {
    let bench = Bench(plugin: "search", AppsComponent.self, FilesComponent.self, PictureDesk.self)
    let folder: URL, root: String, apps: OwnAppFolders, disk: OwnFileDisk, spotlight = HeldSpotlight(), workspace = NoteWorkspace(), clipboard = NoteClipboard()
    var fakes: HostFakes { bench.fakes }
    var center: any CommandCenter { bench.router }

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "SearchFlow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        root = SystemVolumes().locate(folder.path).map { $0.volume.path(of: $0.relative) }!
        apps = OwnAppFolders(root); disk = OwnFileDisk(root)
        bench.addHostServices(); _ = bench.addWorkload()
        bench.capabilities.register(.appFolders) { [apps] _ in apps }
        bench.capabilities.register(.appWorkspace) { [workspace] _ in workspace }
        bench.capabilities.register(.spotlight) { [spotlight] _ in spotlight }
        bench.capabilities.register(.fileDisk) { [disk] _ in disk }
        bench.capabilities.register(.clipboard) { [clipboard] _ in clipboard }
        bench.capabilities.register(.fileIndex) { [capabilities = bench.capabilities] in DirectoryIndex(context: capabilities.context(for: $0, manifest: FilesComponent.manifest)) }
        try fakes.vault.preferences("search.apps", version: 1).save(AppsSettings(folders: [root + "/应用"]))
    }
    isolated deinit { try? FileManager.default.removeItem(at: folder) }

    @discardableResult func file(_ path: String) throws -> String {
        let url = URL(filePath: root + "/" + path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("内容".utf8).write(to: url)
        return url.path
    }
    /// 个人目录里只有系统搜索知道的一个文件。
    func elsewhere(_ name: String) -> String { let path = URL.homeDirectory.path + "/没有这个目录/" + name; disk.add(path); return path }
    @discardableResult func app(_ name: String) throws -> String {
        let info = root + "/应用/\(name).app/Contents/Info.plist"
        try FileManager.default.createDirectory(atPath: (info as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "test.\(name)", "CFBundlePackageType": "APPL"], format: .binary, options: 0).write(to: URL(filePath: info))
        return root + "/应用/\(name).app"
    }
    var files: FilesSettings { .load(fakes.vault.preferences("search.files", version: 1)) }
    /// 直接写进偏好，等于上次运行时就添加过。
    func remember(_ path: String) throws {
        let (volume, relative) = SystemVolumes().locate(root + "/" + path)!
        try FilesSettings.edit(fakes.vault.preferences("search.files", version: 1)) { $0.roots.append(RootRecord(title: (path as NSString).lastPathComponent, path: root + "/" + path, volume: volume.key, relative: relative)) }
    }
    var index: DirectoryIndex? { bench.instance(FilesComponent.self)?.fileIndex as? DirectoryIndex }
    var displays: [RootStatus.Display] { index?.roots.map(\.display) ?? [] }
    var held: [String] { bench.ledger.entries(of: "search.files").map(\.label) + bench.ledger.entries(of: "search.apps").map(\.label) }
    var library: URL? { fakes.folders.existing(.cache, of: "search.files").map { $0.appending(path: "index.sqlite") }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } }

    /// 面板那样同时问两个来源，记下各自的批次。
    @MainActor final class Answer {
        var batches: [String: [SearchBatch]] = [:], asked = 0
        func ids(_ source: String) -> [String] { batches[source]?.last?.items.map(\.id) ?? [] }
        var isDone: Bool { batches.count == asked && batches.values.allSatisfy { $0.last?.isFinal == true } }
        func row(_ id: String) -> SearchResult? { batches.values.compactMap(\.last).flatMap(\.items).first { $0.id == id } }
    }
    func ask(_ text: String, session: UUID = UUID(), only category: SearchCategory? = nil) -> Answer {
        let answer = Answer(), lifted = center.liftSearch("files", text)
        for source in center.searchSources.map(\.source) {
            answer.asked += 1
            _ = center.search(source.id, SearchRequest(session: session, text: lifted?.rest ?? text, tokens: lifted?.tokens ?? [], category: category)) { answer.batches[source.id, default: []].append($0) }
        }
        return answer
    }
}
/// 磁盘事件、限流过的通知要等得久些。
@MainActor func soon(_ condition: @MainActor () -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(15)
    while !condition() { if ContinuousClock.now > end { return false }; try? await Task.sleep(for: .milliseconds(5)) }
    return true
}
