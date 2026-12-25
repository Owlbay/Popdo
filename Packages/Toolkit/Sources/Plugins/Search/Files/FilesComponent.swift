import Contracts
import Foundation
import SearchCommon

/// 文件检索（FIL-01 至 FIL-07）：系统搜索与独立索引两路合一。自己不列目录、不监听；那是索引的事。
public final class FilesComponent: SearchProviding, FileIndexHolder {
    public nonisolated static let manifest = ComponentManifest(
        id: "search.files", title: "文件", summary: "按名称、所在目录或正文找文件", enabledByDefault: true,
        actions: [
            ActionDescriptor(id: "search.files.addFolder", title: "添加搜索目录…", symbol: "folder.badge.plus", entries: [.search], requires: [Capability.fileIndex.id]),
            ActionDescriptor(id: "search.files.sync", title: "核对搜索目录", symbol: "arrow.clockwise", entries: [.settings, .resume]),
            ActionDescriptor(id: "search.files.refresh", title: "刷新搜索目录", symbol: "arrow.clockwise", accepts: [.text], entries: [.settings], requires: [Capability.fileIndex.id]),
            ActionDescriptor(id: "search.files.rebuild", title: "重建目录索引", symbol: "arrow.uturn.backward", accepts: [.text], entries: [.settings], requires: [Capability.fileIndex.id]),
            // 有目录就有实例（启动后由 `sync` 建起来），所以没有实例时这两项本来就用不上。
            ActionDescriptor(id: "search.files.pauseIndex", title: "暂停目录索引", symbol: "pause", entries: [.search, .settings], role: .whileLive, requires: [Capability.fileIndex.id]),
            ActionDescriptor(id: "search.files.resumeIndex", title: "继续目录索引", symbol: "play", entries: [.search, .settings], role: .whileLive, requires: [Capability.fileIndex.id]),
            ActionDescriptor(id: "search.files.clearIndex", title: "清除目录索引", symbol: "trash", entries: [.settings], requires: [Capability.fileIndex.id]),
        ],
        optional: [Capability.fileIndex.id, Capability.spotlight.id, Capability.fileDisk.id, Capability.preferences.id, Capability.clipboard.id,
                   Capability.files.id, Capability.reveal.id, Capability.handoff.id, Capability.prompts.id,
                   // 索引替本组件存盘、排队，用的是本组件名下的这两项。
                   Capability.dataFolder.id, Capability.workload.id],
        background: "监听已添加目录里的改动", storedData: ["目录索引（只有文件名与位置，没有正文）"], symbol: "doc",
        resume: "search.files.sync", data: [DataDeclaration(kind: .cache, title: "目录索引", clear: "search.files.clearIndex")],
        sources: [SearchSourceDescriptor(id: FileToken.source, title: "文件", order: 20, understandsTokens: true, categories: [.folders, .files])])

    private let context: ComponentContext
    private var owner: Owner { context.owner }
    /// 只读的缓存，设置区改完偏好调 `reload()` 才重读。
    private lazy var settings = readSettings()
    /// 没有登记独立索引时是 nil，只剩系统搜索一路。
    public let fileIndex: (any FileIndex)?
    private var watching: Subscription?, shown: [Activity] = []
    /// 面板上正显示着的那次查询。
    private var latest: FileSearch?
    private var queries: [UUID: Task<Void, Never>] = [:]
    /// 这次打开面板里已经确认有系统索引的目录。没有的不记，重试时才会再问。
    private var indexed: (session: UUID, folders: Set<String>)?

    public init(context: ComponentContext) throws(ActionError) {
        self.context = context
        fileIndex = try? context.service(.fileIndex)
    }

    public static func wantsResume(_ probe: ResumeProbe) -> Bool { !FilesSettings.load(probe.preferences).roots.isEmpty }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case "search.files.addFolder":
            // 没有索引，添加了也没有用。
            if fileIndex == nil { throw .missing(Capability.fileIndex.id) }
            try context.service(.reveal).reveal(FilesReveal.addFolder)
        case "search.files.sync": reload()
        case "search.files.refresh": try openIndex().refresh(root(call.input))
        case "search.files.rebuild": try openIndex().rebuild(root(call.input))
        case "search.files.clearIndex": try await clearIndex()
        case "search.files.pauseIndex": try setPaused(true)
        case "search.files.resumeIndex": try setPaused(false)
        default: throw .notAccepted
        }
        return .empty
    }
    public func availability(of action: ActionID) -> ActionError? {
        switch action {
        case "search.files.sync": nil
        case _ where fileIndex == nil: .missing(Capability.fileIndex.id)
        case "search.files.pauseIndex": settings.roots.contains { !$0.isPaused } ? nil : .stale
        case "search.files.resumeIndex": settings.roots.contains(where: \.isPaused) ? nil : .stale
        default: nil
        }
    }

    public func shutdown() async throws(ActionError) {
        latest = nil; watching = nil; indexed = nil
        let running = Array(queries.values)
        running.forEach { $0.cancel() }
        for query in running { await query.value }
        await fileIndex?.shutdown()
    }

    // MARK: 设置与索引

    /// 偏好变了：重读，让索引照新的对账。
    func reload() {
        settings = readSettings()
        if watching == nil { watch() } else { fileIndex?.apply(settings) }
    }
    private func readSettings() -> FilesSettings { .load(try? context.service(.preferences)) }
    private func edit(_ change: (inout FilesSettings) -> Void) throws(ActionError) {
        settings = try FilesSettings.edit(context.service(.preferences), change)
        fileIndex?.apply(settings)
        // 设置页开着时要跟着变。
        try? context.service(.handoff).changes.send()
    }
    private func setPaused(_ isPaused: Bool, only root: UUID? = nil) throws(ActionError) {
        _ = try openIndex()
        try edit { settings in for index in settings.roots.indices where root == nil || settings.roots[index].id == root { settings.roots[index].isPaused = isPaused } }
    }
    private func clearIndex() async throws(ActionError) {
        let index = try openIndex(), bytes = index.roots.reduce(0) { $0 + $1.bytes }
        let question = Question(title: "清除目录索引？", detail: "释放 \(FileRows.size(bytes))。下次搜索要重新扫描 \(settings.roots.count) 个目录，文件不受影响。",
                                buttons: [.init(id: "cancel", title: "取消", role: .cancel), .init(id: "clear", title: "清除", role: .destructive)])
        guard try await context.service(.prompts).ask(question).button == "clear" else { throw .cancelled }
        try await index.clear()
    }
    private func root(_ input: Content) throws(ActionError) -> UUID {
        guard case .text(let text) = input, let id = UUID(uuidString: text), settings.roots.contains(where: { $0.id == id }) else { throw .stale }
        return id
    }
    /// 第一次用到时才对账、订阅。
    @discardableResult private func openIndex() throws(ActionError) -> any FileIndex {
        guard let fileIndex else { throw .missing(Capability.fileIndex.id) }
        if watching == nil { watch() }
        return fileIndex
    }
    private func watch() {
        guard let fileIndex else { return }
        watching = fileIndex.changes.observe { [weak self] in
            guard let self, shown != activities else { return }
            shown = activities
            try? context.service(.handoff).changes.send()
        }
        fileIndex.apply(settings)
    }

    public var activities: [Activity] {
        guard let roots = fileIndex?.roots, !roots.isEmpty else { return [] }
        var found: [Activity] = []
        let waiting = roots.lazy.compactMap { root -> (RootStatus, DeferralReason)? in if case .deferred(let reason) = root.display { (root, reason) } else { nil } }.first
        if let root = roots.first(where: { [.scanning, .rebuilding, .checking].contains($0.display) }) {
            found.append(Activity(id: "scan", title: "目录扫描", symbol: "folder", detail: "\(root.title)　\(root.count.formatted()) 项",
                                  fraction: root.total.map { $0 > 0 ? min(1, Double(root.count) / Double($0)) : 0 }, state: .running, control: "search.files.pauseIndex"))
        } else if let (root, reason) = waiting {
            found.append(Activity(id: "scan", title: "目录扫描", symbol: "folder", detail: "\(root.title)　\(root.count.formatted()) 项", state: .deferred(reason), control: "search.files.pauseIndex"))
        } else if roots.allSatisfy({ $0.display == .paused }) {
            found.append(Activity(id: "scan", title: "目录索引", symbol: "folder", detail: "\(roots.count) 个目录", state: .paused, control: "search.files.resumeIndex"))
        } else if case let count = roots.count(where: \.isWatched), count > 0 {
            found.append(Activity(id: "watch", title: "目录监听", symbol: "folder", detail: "\(count) 个目录", state: .listening))
        }
        return found + roots.compactMap { root in
            let reason: String? = switch root.display {
            case .offline: "磁盘未连接"
            case .denied: "无权访问"
            case .missing: "目录不见了"
            case .unreadable: "有文件夹读不了"
            case .full: "磁盘已满，索引停了"
            case .failed: "索引写不进去"
            case .newer: "索引来自新版本"
            default: nil
            }
            return reason.map { Activity(id: "root.\(root.id)", title: root.title, symbol: root.symbol, state: .attention($0)) }
        }
    }

    // MARK: 查询

    public nonisolated static func lift(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)? { FileQuery.lift(text) }

    public func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        // 换了词，上一次就没有人要了。
        queries.values.forEach { $0.cancel() }
        _ = try? openIndex()
        let run = FileSearch(request, settings: settings, roots: fileIndex?.roots, update: update)
        latest = run
        let steps = run.plan()
        if steps.isEmpty { publish(run); return nil }
        let id = UUID()
        let task = Task {
            defer { queries[id] = nil }
            async let index: Void = steps.contains(.index) ? askIndex(run) : ()
            async let system: Void = steps.contains(.names) ? askSystem(run) : ()
            async let itself: Void = steps.contains(.itself) ? askItself(run) : ()
            _ = await (index, system, itself)
        }
        queries[id] = task
        return task
    }
    public func searchEnded(_ session: UUID) {
        if indexed?.session == session { indexed = nil }
        guard latest?.request.session == session else { return }
        latest = nil
        queries.values.forEach { $0.cancel() }
        fileIndex?.searchEnded()
    }

    private func isWanted(_ run: FileSearch) -> Bool { !Task.isCancelled && owner.isActive && latest === run }
    private func finish(_ run: FileSearch, _ steps: FileSearch.Step...) {
        guard isWanted(run) else { return }
        steps.forEach { run.finish($0) }
        publish(run)
    }
    private func publish(_ run: FileSearch) {
        run.publish(FileSearch.Actions(
            row: { self.actions(for: $0, in: run) },
            setContents: { [weak self] isOn in try? self?.edit { $0.searchesContent = isOn } },
            openFolders: go("folders", "搜索范围…", "folder", FilesReveal.folders), addFolder: go("add", "添加目录…", "folder.badge.plus", FilesReveal.addFolder),
            resume: { [weak self] root in
                SearchResult.Action(id: "resume", title: "继续", symbol: "play", effect: .run { () throws(ActionError) in try self?.setPaused(false, only: root.id) })
            }))
    }
    private func go(_ id: String, _ title: String, _ symbol: String, _ target: RevealTarget) -> SearchResult.Action {
        SearchResult.Action(id: id, title: title, symbol: symbol, effect: .run { [weak self] () throws(ActionError) in try self?.context.service(.reveal).reveal(target) })
    }

    private func askIndex(_ run: FileSearch) async {
        do throws(ActionError) {
            let index = try openIndex(), answer = try await index.query(run.query, limit: FileMerge.kept)
            if isWanted(run) { run.accept(answer, roots: index.roots) }
        } catch { if isWanted(run), error != .cancelled { run.fail(error) } }
        finish(run, .index)
    }
    /// 限定的目录自己。
    private func askItself(_ run: FileSearch) async {
        if let path = run.place, let disk = try? context.service(.fileDisk) {
            let look = try? await owner.run("核对文件", work: { disk.look(path) }, commit: { $0 })
            if isWanted(run), case .found(let facts)? = look, facts.kind == .folder { run.add([FileHit(path: path, kind: .folder, level: 0, modified: facts.modified)]) }
        }
        finish(run, .itself)
    }
    private func askSystem(_ run: FileSearch) async {
        let known = indexed.flatMap { $0.session == run.request.session ? $0.folders : nil } ?? [], scopes = run.scopes
        guard let spotlight = try? context.service(.spotlight) else { run.indexed = []; return finish(run, .names, .contents) }
        let ready = (try? await owner.run("问系统索引", work: { scopes.filter { known.contains($0) || spotlight.isIndexed($0) } }, commit: { $0 })) ?? []
        guard isWanted(run) else { return }
        indexed = (run.request.session, known.union(ready))
        run.indexed = ready
        if ready.isEmpty { return finish(run, .names, .contents) }
        async let names: Void = find(.names, in: ready, spotlight, run)
        async let contents: Void = run.pending.contains(.contents) ? find(.contents, in: ready, spotlight, run) : ()
        _ = await (names, contents)
    }
    /// 一路系统搜索。符合条件的够多了就停：系统按自己的次序给，头一批里不一定有最像的。
    /// 被过滤掉的不算数，不然前面全是 `node_modules` 时会把没看完说成没有。
    private nonisolated static let enough = 2000
    private func find(_ step: FileSearch.Step, in scopes: [String], _ spotlight: any Spotlight, _ run: FileSearch) async {
        let query = run.query, disk = try? context.service(.fileDisk)
        let search = SpotlightSearch(scopes: scopes, words: query.words, extensions: query.extensions, inContents: step == .contents, onlyFolders: query.onlyFolders)
        let deliver: @MainActor @Sendable ([FileHit]) -> Void = { [weak self] hits in
            guard let self, isWanted(run) else { return }
            run.add(hits); publish(run)
        }
        let blank = FileFilter(query: query, places: run.places, excludes: ExcludeFilter(run.settings.excludes, off: run.settings.offCacheGroups), disk: disk, place: run.place, inContents: step == .contents)
        do throws(ActionError) {
            try await owner.run(step == .names ? "查文件名" : "查正文", work: {
                var filter = blank, best = FileMerge(), count = 0
                for try await files in spotlight.find(search) {
                    try Task.checkCancellation()
                    let hits = files.compactMap { filter.hit($0) }
                    best.add(hits)
                    if !hits.isEmpty { await deliver(best.sorted(limit: FileMerge.kept)) }
                    count += hits.count
                    if count >= Self.enough { break }
                }
            }, commit: { _ in })
        } catch {
            if isWanted(run), error != .cancelled {
                if step == .contents { run.contentsFailed = true } else { run.fail(.failed(.file, "系统搜索出错了")) }
            }
        }
        finish(run, step)
    }

    // MARK: 动作

    private func actions(for hit: FileHit, in run: FileSearch) -> [SearchResult.Action] {
        let isFolder = hit.kind == .folder && !Packages.contains(hit.name), url = URL(filePath: hit.path)
        let actions = [
            action("open", "打开", isFolder ? "folder" : "doc", failure: "没有打开", on: hit, in: run) { this, facts throws(ActionError) in
                do throws(ActionError) { try await this.context.service(.files).open(url) } catch {
                    if case .failed = error, facts?.isReadable != true { throw .failed(.file, "没有权限打开这个文件") }
                    throw error
                }
            },
            action("preview", "预览", "eye", key: KeyCombo(49), failure: "没有打开", on: hit, in: run) { this, _ throws(ActionError) in try this.context.service(.files).preview(url) },
            action("reveal", "在访达中显示", "folder", key: KeyCombo(36, .command), failure: "没有打开", on: hit, in: run) { this, _ throws(ActionError) in try this.context.service(.files).reveal([url]) },
            action("copyPath", "复制路径", "doc.on.doc", key: KeyCombo(8, [.option, .command]), failure: "没有复制", on: hit, in: run) { this, _ throws(ActionError) in
                try await this.context.service(.clipboard).write(.text(hit.path))
            },
        ]
        if !isFolder { return actions }
        let here = SearchResult.Action(id: "here", title: "只在这里搜索", symbol: "magnifyingglass", effect: run.narrowed(to: hit.path))
        return if case .choosing = run.mode { [here] + actions } else { actions + [here] }
    }
    private func action(_ id: String, _ title: String, _ symbol: String, key: KeyCombo? = nil, failure: String, on hit: FileHit, in run: FileSearch,
                        _ body: @escaping @MainActor @Sendable (FilesComponent, FileFacts?) async throws(ActionError) -> Void) -> SearchResult.Action {
        SearchResult.Action(id: id, title: title, symbol: symbol, key: key, failureTitle: failure, effect: .run { [weak self, weak run] () throws(ActionError) in
            guard let self else { throw .stale }
            try await body(self, verify(hit, in: run))
        })
    }
    /// 执行前再看一眼：所在的目录仍可查，还在原处、还是原来那个。不对就停，绝不换成同名的另一个（FIL-05、FIL-06）。
    /// - Returns: 看不到时是 nil，多半是所在目录没有权限。
    private func verify(_ hit: FileHit, in run: FileSearch?) async throws(ActionError) -> FileFacts? {
        // 列出以后目录可能撤了权、断了盘。两路的命中都要看，而且不再去碰它（FIL-02）。
        if !FilePlaces(settings, fileIndex?.roots).isHidden(hit.path) {
            let disk = try context.service(.fileDisk)
            let look = try await owner.run("核对文件", work: { disk.look(hit.path) }, commit: { $0 })
            let isSame = switch look {
            case .missing: false
            case .unknown: true
            case .found(let facts): facts.kind == hit.kind
            }
            if isSame, hit.root == nil || fileIndex?.isCurrent(hit) == true { return if case .found(let facts) = look { facts } else { nil } }
        }
        if let run, latest === run { run.markGone(hit.path); publish(run) }
        throw .failed(.file, FileRows.gone)
    }
}
