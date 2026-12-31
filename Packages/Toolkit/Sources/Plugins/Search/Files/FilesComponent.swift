import Contracts
import Foundation
import SearchCommon
import Words

/// 文件检索（FIL-01 至 FIL-07）：系统搜索与独立索引两路合一。自己不列目录、不监听；那是索引的事。
public final class FilesComponent: SearchProviding, FileIndexHolder {
    public nonisolated static let manifest = ComponentManifest(
        id: "search.files", title: name("文件"), summary: tr("按名称、所在目录或正文找文件"), enabledByDefault: true,
        actions: [
            ActionDescriptor(id: "search.files.addFolder", title: name("添加搜索目录…"), aliases: synonyms("添加搜索目录…、"), symbol: "folder.badge.plus", entries: [.search], requires: [Capability.fileIndex.id]),
            ActionDescriptor(id: "search.files.sync", title: name("核对搜索目录"), symbol: "arrow.clockwise", entries: [.settings, .resume]),
            ActionDescriptor(id: "search.files.refresh", title: name("刷新搜索目录"), symbol: "arrow.clockwise", accepts: [.text], entries: [.settings], requires: [Capability.fileIndex.id]),
            ActionDescriptor(id: "search.files.rebuild", title: name("重建目录索引"), symbol: "arrow.uturn.backward", accepts: [.text], entries: [.settings], requires: [Capability.fileIndex.id]),
            // 有目录就有实例（启动后由 `sync` 建起来），所以没有实例时这两项本来就用不上。
            ActionDescriptor(id: "search.files.pauseIndex", title: name("暂停目录索引"), aliases: synonyms("暂停目录索引、"), symbol: "pause", entries: [.search, .settings], role: .whileLive, requires: [Capability.fileIndex.id]),
            ActionDescriptor(id: "search.files.resumeIndex", title: name("继续目录索引"), aliases: synonyms("继续目录索引、"), symbol: "play", entries: [.search, .settings], role: .whileLive, requires: [Capability.fileIndex.id]),
            ActionDescriptor(id: "search.files.clearIndex", title: name("清除目录索引"), symbol: "trash", entries: [.settings], requires: [Capability.fileIndex.id]),
        ],
        optional: [Capability.fileIndex.id, Capability.spotlight.id, Capability.fileDisk.id, Capability.preferences.id, Capability.clipboard.id,
                   Capability.files.id, Capability.imageFiles.id, Capability.reveal.id, Capability.handoff.id, Capability.prompts.id, Capability.fileWork.id,
                   // 索引替本组件存盘、排队，用的是本组件名下的这两项。
                   Capability.dataFolder.id, Capability.workload.id],
        background: tr("监听已添加目录里的改动"), storedData: [tr("目录索引（只有文件名与位置，没有正文）")], symbol: "doc",
        resume: "search.files.sync", data: [DataDeclaration(kind: .cache, title: tr("目录索引"), clear: "search.files.clearIndex")],
        sources: [SearchSourceDescriptor(id: FileToken.source, title: tr("文件"), order: 20, understandsTokens: true, categories: [.apps, .folders, .files], answersBlank: true)])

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
    /// 会碰磁盘的都走它，免得一块不答复的盘拖住查询、收起与停用。
    private let lane = DiskLane(), keys = NameKeys()
    let files: FileActions
    /// 目标迟迟不答复的链接。单独看它们，免得每打一个字就又有一条线程停在同一个上。
    private var silent: Set<String> = []
    /// 扫描中的目录又有进展，等着重问。
    private var hasProgress = false, isFollowing = false
    /// 系统搜索上次问到开没开，nil 是没问过。只决定刚打开那一刻先画什么；查询用的是 `indexed`。
    private var isSystemOn: Bool?
    /// 选目录卡上的位置：现成的（上次问到的），与「选其他…」加进来的。
    private var ready = ReadyPlaces(), others: [String] = []
    /// 「固定」一组里已经找到、核对过的，动作照它做，凭行号认。面板先收起、动作后做，所以收起时不清，下次列出来时才清。
    private var located: [String: FileHit] = [:]
    /// 列着的时候改名、移动过的，行号不跟着变：现在的编号对行号。
    private var rowIDs: [String: String] = [:]
    private func rowID(_ pin: PinnedFile) -> String { rowIDs[pin.id] ?? pin.id }
    /// 这次打开面板里放回、改名、移动到的位置。撤销后面板马上重查，索引与系统搜索这时可能只知道它没了，还不知道它回来了，所以自己去看。
    private var placed: Set<String> = []
    /// 勾选改过的。收起面板后还记得，退出后不记。
    private var choices: [String: Bool] = [:]
    /// 按了「开始」，系统还在一个个问：问的是哪几处。做完自己清掉。
    private var adding: (id: UUID, folders: [String], task: Task<ActionError?, Never>)?
    /// 个人文件夹里系统要单独问的三处。
    private static let guarded = ["Desktop", "Documents", "Downloads"].map { "\(FilePlaces.home)/\($0)" }

    public init(context: ComponentContext) throws(ActionError) {
        self.context = context
        files = FileActions(context, lane)
        fileIndex = try? context.service(.fileIndex)
        files.moved = { [weak self] in await self?.follow(from: $0, to: $1) }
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
        latest = nil; watching = nil; indexed = nil; located = [:]; rowIDs = [:]; placed = []; keys.clear()
        adding?.task.cancel()   // 剩下的不再问用户要授权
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
    /// 只影响查询的偏好，无须重建索引。收窄范围时也要取消还在路上的旧结果。
    func reloadSearchSettings() {
        let old = settings
        settings = readSettings()
        if old.source != settings.source || old.hidesGenerated != settings.hidesGenerated { askAgain() }
    }
    private func changeOpens(_ change: (inout OpenCounts) -> Void) {
        let wasEmpty = settings.opens.isEmpty
        guard let new = (try? context.service(.preferences))?.editOpens(of: FilesSettings.self, change) else { return }
        settings = new
        // 设置页开着时，「清除」能不能按要跟着变。
        if new.opens.isEmpty != wasEmpty { try? context.service(.handoff).changes.send() }
    }
    private func setPaused(_ isPaused: Bool, only roots: [UUID]? = nil) throws(ActionError) {
        _ = try openIndex()
        try edit { settings in for index in settings.roots.indices where roots?.contains(settings.roots[index].id) ?? true { settings.roots[index].isPaused = isPaused } }
    }
    private func clearIndex() async throws(ActionError) {
        let index = try openIndex(), bytes = index.roots.reduce(0) { $0 + $1.bytes }
        let question = Question(title: tr("清除目录索引？"), detail: tr("释放 \(FileRows.size(bytes))。下次搜索要重新扫描 \(settings.roots.count) 个目录，文件不受影响。"),
                                buttons: [.init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "clear", title: tr("清除"), role: .destructive)])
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
            guard let self else { return }
            follow()
            guard shown != activities else { return }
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
            found.append(Activity(id: "scan", title: tr("目录扫描"), symbol: "folder", detail: tr("\(root.title)　\(root.count) 项"),
                                  fraction: root.total.map { $0 > 0 ? min(1, Double(root.count) / Double($0)) : 0 }, state: .running, control: "search.files.pauseIndex"))
        } else if let (root, reason) = waiting {
            found.append(Activity(id: "scan", title: tr("目录扫描"), symbol: "folder", detail: tr("\(root.title)　\(root.count) 项"), state: .deferred(reason), control: "search.files.pauseIndex"))
        } else if roots.allSatisfy({ $0.display == .paused }) {
            found.append(Activity(id: "scan", title: tr("目录索引"), symbol: "folder", detail: tr("\(roots.count) 个目录"), state: .paused, control: "search.files.resumeIndex"))
        } else if case let count = roots.count(where: \.isWatched), count > 0 {
            found.append(Activity(id: "watch", title: tr("目录监听"), symbol: "folder", detail: tr("\(count) 个目录"), state: .listening))
        }
        return found + roots.compactMap { root in
            let reason: String? = switch root.display {
            case .offline: tr("磁盘未连接")
            case .denied: tr("无权访问")
            case .missing: tr("目录不见了")
            case .unreadable: tr("有文件夹读不了")
            case .full: tr("磁盘已满，索引停了")
            case .failed: tr("索引写不进去")
            case .newer: tr("索引来自新版本")
            default: nil
            }
            return reason.map { Activity(id: "root.\(root.id)", title: root.title, symbol: root.symbol, state: .attention($0)) }
        }
    }

    // MARK: 查询

    public nonisolated static func lift(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)? { lift(source, text, at: nil) }
    public nonisolated static func lift(_ source: String, _ text: String, at place: SearchToken?) -> (tokens: [SearchToken], rest: String)? { FileQuery.lift(text, at: place) }
    public nonisolated static func token(_ source: String, for file: URL) -> SearchToken? { source == FileToken.source && file.isFileURL ? FileToken.only(path: file.standardized.path).token : nil }

    public func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        // 换了词，上一次就没有人要了。
        queries.values.forEach { $0.cancel() }
        let request = FileSearch.settled(request), isStart = FileSearch.isStart(request)
        if !isStart, FileSearch.only(request) == nil, !FileSearch.isElsewhere(request) { _ = try? openIndex() }   // 刚打开时只看偏好
        let run = FileSearch(request, settings: settings, roots: isStart ? fileIndex.map { _ in [] } : fileIndex?.roots, update: update)
        let isAgain = latest?.mode == .start && latest?.request.session == request.session
        if run.mode == .browsing, let latest, let folder = run.place { run.keeping = latest.names(in: folder) }
        // 输入行的两项临时选择只跟随本次查询，换词或重开面板即恢复。
        if let latest, latest.request.session == request.session, latest.query == run.query, latest.settings.source == settings.source {
            run.showsFragments = latest.showsFragments
            run.expandsScope = latest.expandsScope
        }
        run.placed = placed
        // 只有正文对得上的，名称认不出来：原来列着它的还是这几个字，就照样要。
        if let latest, latest.request.text == request.text, run.searchesContents { run.placedByText = placed.filter { latest.found[$0]?.level == 4 } }
        latest = run
        if isStart {
            if !isAgain { located = [:]; rowIDs = [:] }
            return greet(run)
        }
        if run.plan().isEmpty { publish(run); return nil }
        run.publishControls(actions(for: run))   // 面板还列着这一问的旧结果时，由它自己不收
        return start { [weak self] in
            switch run.mode {
            case .browsing: await self?.browse(run)
            case .spots: await self?.askSpots(run)
            case .only(let path): await self?.look(at: path, run)
            case .files, .folders, .choosing, .blank, .idle, .start:
                async let opened: Void? = self?.askOpened(run)
                async let aliases: Void? = self?.askAliases(run)
                await self?.askSources(run)
                await self?.askSkipped(run)
                await self?.askMissed(run)
                _ = await (opened, aliases)   // 可能停在一块不答复的盘上，别的不等它们
            }
        }
    }
    /// 换词、收起时取消，停用时等它结束。
    @discardableResult private func start(_ body: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let id = UUID(), task = Task { await body(); queries[id] = nil }
        queries[id] = task
        return task
    }
    /// 原样再问一次：选好了目录、改了偏好。等系统问完的时候可能换过词，问的是现在这个。
    private func askAgain() { if let latest { _ = search(FileToken.source, latest.request, update: latest.update) } }
    public func searchEnded(_ session: UUID) {
        if settings.opens.hasExpired() { changeOpens { $0.prune() } }
        if indexed?.session == session { indexed = nil }
        placed = []
        guard latest?.request.session == session else { return }
        latest = nil; keys.clear()
        queries.values.forEach { $0.cancel() }
        fileIndex?.searchEnded()
    }

    private func isWanted(_ run: FileSearch) -> Bool { !Task.isCancelled && owner.isActive && latest === run }
    private func finish(_ run: FileSearch, _ steps: FileSearch.Step...) {
        guard isWanted(run), !run.pending.isDisjoint(with: steps) else { return }
        steps.forEach { run.finish($0) }
        if run.pending == [.places] { return }   // 马上就问完，先不说「没有结果」
        publish(run)
    }
    private func publish(_ run: FileSearch) { run.publish(actions(for: run)) }
    private func actions(for run: FileSearch) -> FileSearch.Actions {
        let site = site
        return FileSearch.Actions(
            row: { self.actions(for: $0, in: run, at: site) },
            pinned: { pin in
                let id = self.rowID(pin)
                return FileRows.pinned(pin, id: id, isSure: self.located[id] != nil, in: run.places, actions: self.actions(for: pin, in: run, at: site), container: run.container(of: pin.place.path)) { [weak self] in if let self { await verify(id) } else { FileRows.lost } }
            },
            verify: { hit in { [weak self, isNamed = run.isNamed] in if let self { await verify(hit, isNamed: isNamed) } else { FileRows.gone } } },
            isSystemOn: { [weak self] in
                guard let self else { return nil }
                start { [weak self] in
                    guard let self, let isOn = await probe(run.places.scopes) else { return }
                    let isChanged = isOn != (isSystemOn ?? false)
                    isSystemOn = isOn
                    if isChanged, isWanted(run) { publish(run) }
                }
                return isSystemOn
            },
            edit: { [weak self] change in try? self?.edit(change) },
            openFolders: go("folders", tr("搜索范围…"), "folder", FilesReveal.folders), addFolder: pickAndAdd, openRules: go("rules", tr("看不查找的规则"), "eye.slash", FilesReveal.rules),
            resume: { [weak self] roots in
                SearchResult.Action(id: "resume", title: tr("继续"), symbol: "play", effect: .run { () throws(ActionError) in try self?.setPaused(false, only: roots.map(\.id)) })
            },
            showInFinder: { [weak self] path in SearchResult.Action(id: "reveal", title: tr("在访达中显示"), symbol: "folder", effect: .run { () throws(ActionError) in try self?.context.service(.files).reveal([URL(filePath: path)]) }) },
            setup: { self.setup() },
            listSkipped: SearchResult.Action(id: "skipped", title: tr("列出来"), symbol: "eye", staysOpen: true, effect: .run { [weak self, weak run] () throws(ActionError) in
                guard let self, let run, latest === run else { throw .stale }
                run.listSkipped(); publish(run)
            }))
    }
    private var site: FileActions.Site { files.site(roots: settings.roots.map(\.path) + (fileIndex?.roots.compactMap(\.path) ?? [])) }
    /// 系统搜索开没开。
    private func probe(_ scopes: [String]) async -> Bool? {
        let spotlight = try? context.service(.spotlight)
        return await lane.run("system") { spotlight.map { spotlight in scopes.contains { spotlight.isIndexed($0) } } ?? false }
    }
    private func go(_ id: String, _ title: String, _ symbol: String, _ target: RevealTarget) -> SearchResult.Action {
        SearchResult.Action(id: id, title: title, symbol: symbol, effect: .run { [weak self] () throws(ActionError) in try self?.context.service(.reveal).reveal(target) })
    }

    // MARK: 首次选目录

    /// 刚打开面板。一个目录也没加、也没点过「不用」的，才看系统搜索开没开：先照上次的画，每次都在后台重问，变了就补上或撤掉卡。
    private func greet(_ run: FileSearch) -> Task<Void, Never>? {
        if run.mayNeedFolders { run.indexed = isSystemOn.map { $0 ? run.scopes : [] } }
        _ = run.plan()
        publish(run)
        guard run.mayNeedFolders else { return nil }
        return start { [weak self] in
            guard let self else { return }
            let scopes = run.scopes
            guard let isOn = await probe(scopes) else { return }
            isSystemOn = isOn
            let old = (run.needsFolders, picks)
            run.indexed = isOn ? scopes : []
            if !isOn { await askPlaces(run) }
            if run.pending.isEmpty { if isWanted(run), old != (run.needsFolders, picks) { publish(run) } } else { finish(run, .names) }
        }
    }
    /// 有哪些盘、iCloud 云盘在不在、有哪些网盘：要画选目录卡、列去处、说哪里没查时才问。答得慢的先不写，答了再补。
    /// - Returns: 还没答的。
    @discardableResult private func askPlaces(_ run: FileSearch) async -> [Task<Void, Never>] {
        guard let disk = try? context.service(.fileDisk) else { return [] }
        async let drives = ask("volumes", run, { disk.volumes() }) { $0.ready.volumes = $1; run.ready.volumes = $1 }
        async let cloud = ask("cloud", run, { disk.leadsToFolder(FolderNames.cloud) }) { $0.ready.hasCloud = $1; run.ready.hasCloud = $1 }
        // 去处里不列网盘，不必问，也不必等。
        async let clouds = run.mode == .spots ? nil : ask("clouds", run, { disk.names(in: ReadyPlaces.cloudStorage) }) { $0.ready.setCloudDrives($1); run.ready.setCloudDrives($1) }
        return await [drives, cloud, clouds].compactMap(\.self)
    }
    private func ask<T: Sendable>(_ key: String, _ run: FileSearch, _ work: @escaping @Sendable () -> T, _ take: @escaping @MainActor (FilesComponent, T) -> Void) async -> Task<Void, Never>? {
        if let found = await soon(key, work) { take(self, found); return nil }
        guard isWanted(run) else { return nil }   // 是取消了，不是答得慢：停用时已经点过要等谁，再开一个就取消不到
        return start { [weak self, lane] in
            guard let found = await lane.run(key, work), let self else { return }
            take(self, found)
            if isWanted(run) { publish(run) }
        }
    }

    /// 卡上列出的位置。勾着整个个人文件夹时，里面的三处不必再列。
    private var picks: [String] {
        var seen: Set<String> = []
        return (ready.paths.flatMap { $0 == FilePlaces.home && !isPicked($0) ? [$0] + Self.guarded : [$0] } + others).filter { seen.insert($0).inserted }
    }
    private func isPicked(_ path: String) -> Bool { choices[path] ?? (path == FilePlaces.home || Self.guarded.contains(path)) }

    /// 点「开始」之前什么也不扫（FIL-01）。
    private func setup() -> SearchNotice {
        func act(_ id: String, _ title: String, _ symbol: String, opensWindow: Bool = false, asksSystem: Bool = false, _ body: @escaping @MainActor (FilesComponent) async throws(ActionError) -> Void) -> SearchResult.Action {
            SearchResult.Action(id: id, title: title, symbol: symbol, failureTitle: tr("没有添加"), staysOpen: true, opensWindow: opensWindow, effect: .run { [weak self] () throws(ActionError) in
                guard let self else { throw .stale }
                try await body(self)
            }, asksSystem: asksSystem)
        }
        return SearchNotice(id: "setup", text: tr("选几个文件夹，就能按名称找文件\n只记文件名，不记正文。开发缓存会自动略过。会收录 Spotlight 里排除的位置。"), symbol: "folder",
                            button: act("start", tr("开始"), "checkmark", asksSystem: true) { this throws(ActionError) in try await this.addPicks() }, category: .files,
                            options: picks.map { path in SearchControl(id: path, title: ReadyPlaces.title(of: path), isOn: isPicked(path)) { [weak self] in if let self { choices[path] = !isPicked(path) } } },
                            moreButtons: [act("decline", tr("不用"), "xmark") { this throws(ActionError) in try this.edit { $0.hasDeclinedFolders = true }; this.askAgain() },
                                          act("other", tr("选其他…"), "folder.badge.plus", opensWindow: true) { this throws(ActionError) in
                                              let path = try await this.pickFolder()
                                              this.others.append(path); this.choices[path] = true
                                              this.askAgain()
                                          }])
    }
    private func pickFolder() async throws(ActionError) -> String {
        try await context.service(.files).pick(FilePick(kind: .folder, message: tr("会收录 Spotlight 里排除的位置"))).url.path
    }
    /// 没有结果时就地加一个目录。
    private var pickAndAdd: SearchResult.Action {
        SearchResult.Action(id: "add", title: tr("添加目录…"), symbol: "folder.badge.plus", failureTitle: tr("没有添加"), staysOpen: true, opensWindow: true, effect: .run { [weak self] () throws(ActionError) in
            guard let self else { throw .stale }
            try await include([pickFolder()])
        }, asksSystem: true)
    }
    private func addPicks() async throws(ActionError) {
        let chosen = picks.filter(isPicked)
        if adding?.folders != chosen {
            // 勾选改过了就照新的重做：先前那次可能停在一块不答复的盘上。正在问的位置 `lane` 不会重复问。
            adding?.task.cancel()
            let id = UUID(), work = Task { () -> ActionError? in
                defer { if adding?.id == id { adding = nil } }
                do throws(ActionError) { try await include(chosen); return nil } catch { return error }
            }
            adding = (id, chosen, work)
            if let error = await work.value, !work.isCancelled { throw error }
        }
        // 重复按的、被换掉的都等最后那次做完，成没成由它说。先返回的话，面板会当成已经答完。
        while let adding { _ = await adding.task.value }
    }
    /// 加上以后照现在的词重查；加不上的说是哪几处。
    private func include(_ folders: [String]) async throws(ActionError) {
        if folders.isEmpty { return }
        let failure = try await add(folders).failure
        askAgain()
        if let failure { throw failure }
    }
    /// 系统要问的先各打开一次，全部答完再一起加，免得边扫边弹窗。答了不允许的照样加，设置里会写出来。
    private func add(_ folders: [String]) async throws(ActionError) -> (new: [RootRecord], failure: ActionError?) {
        let index = try openIndex()
        /// 等的时候停用了、改了勾选：剩下的不再问，也不加。
        func check() throws(ActionError) { if Task.isCancelled { throw .cancelled }; try owner.checkActive() }
        var asked: Set<String> = [], found: [RootRecord] = [], lost: [String] = []
        if let disk = try? context.service(.fileDisk) {
            for folder in folders {
                let inner = Self.guarded.filter { FilePlaces.contains($0, in: folder) }
                for place in inner.isEmpty ? [folder] : inner where asked.insert(place).inserted {
                    try check()
                    _ = await lane.run("unlock:\(place)") { disk.list(place, limit: 1) }
                }
            }
        }
        for folder in folders {
            try check()
            guard var root = await index.locate(URL(filePath: folder, directoryHint: .isDirectory)) else { lost.append(FolderNames.title(of: folder)); continue }
            // 个人文件夹里的照访达的叫法，不写 `Desktop`、用户名。
            if FilePlaces.contains(folder, in: FilePlaces.home) { root.title = FolderNames.savedTitle(of: folder) }
            found.append(root)
        }
        try check()
        let new = found.filter { new in !settings.roots.contains { $0.id == new.id } }
        if !new.isEmpty { try edit { $0.roots += new } }
        return (new, lost.isEmpty ? nil : .failed(.file, tr("\(QuotedNames.text(lost))读不了")))
    }

    // MARK: 浏览

    /// 先读这一层，换成真实路径；更深的再去问索引与系统搜索，都没有才当场往下找。
    private func browse(_ run: FileSearch) async {
        guard let path = run.place else { return finish(run, .level) }
        guard let disk = try? context.service(.fileDisk) else { run.fail(.missing(Capability.fileDisk.id)); return finish(run, .level, .index, .names, .contents, .walk, .opened, .aliases) }
        let places = run.places, excludes = ExcludeFilter(run.settings.excludes, off: run.settings.offCacheGroups)
        guard var look = await lane.run("list:\(path)", { FolderLevel.open(path, disk) }), isWanted(run) else { return }
        // 固定的文件夹可能换了挂载点。
        if look == .missing || look == .offline, let now = await relocated(path), now != path, let again = await lane.run("list:\(now)", { FolderLevel.open(now, disk) }) { look = again }
        guard isWanted(run) else { return }
        guard case .found(let contents) = look else { run.open(look, hits: []); return publish(run) }
        let rules = run.settings.excludes, work: @Sendable () -> Marks = {
            func filter(_ excludes: ExcludeFilter) -> FileFilter { FileFilter(query: FileQuery(), places: places, excludes: excludes, disk: disk, place: contents.path, inContents: false) }
            var whole = filter(excludes), own = filter(ExcludeFilter(rules, off: Set(CacheRule.Group.allCases)))
            let start = contents.path == "/" ? "/" : contents.path + "/"
            let skipped = contents.items.filter { $0.facts.kind == .folder && whole.skips(start + $0.name, $0.name, $0.facts) }
            // 上级要看磁盘才知道带不带隐藏标志。`/Volumes` 系统总是藏着，不算：里面是用户的盘。
            let isAllowed = ExcludeFilter(rules).allows(contents.path, under: places.base(of: contents.path), isFolder: true) { path in
                if path != "/Volumes", case .found(let facts) = disk.look(path) { facts.isHidden } else { false }
            }
            return Marks(skipped: Set(skipped.map(\.name)), cached: Set(skipped.filter { !own.skips(start + $0.name, $0.name, $0.facts) }.map { start + $0.name }), isAllowed: isAllowed)
        }
        let start = contents.path == "/" ? "/" : contents.path + "/", links = contents.items.filter { $0.facts.kind == .link }.map { start + $0.name }
        async let early = soon("marks:\(contents.path)", work)
        func names(_ paths: Set<String>) -> Set<String> { Set(paths.map { ($0 as NSString).lastPathComponent }) }
        let (known, rest) = await leading(links), hits = await list(contents, names(known), run), marks = await early
        guard isWanted(run) else { return }
        run.open(look, hits: hits.shown, isCut: hits.isCut, leading: names(known))
        follow(rest, known, run) { [weak self] known in
            guard let self else { return }
            let hits = await list(contents, names(known), run)
            if isWanted(run) { run.relist(hits.shown, isCut: hits.isCut, leading: names(known)) }
        }
        marks?.apply(to: run)
        finish(run, .level)
        async let late: Void = marks == nil ? mark(run, work) : ()
        await goDeeper(run, disk)
        await late
    }
    /// 这一层里平时找不到的文件夹的名称，与其中只是被内置规则略过的那些的位置；这一层自己没被「不查找」挡下。
    private struct Marks: Sendable {
        var skipped: Set<String>, cached: Set<String>, isAllowed: Bool
        @MainActor func apply(to run: FileSearch) { run.mark(skipped); run.cached = cached; run.isPlaceAllowed = isAllowed }
    }
    private func list(_ contents: FolderContents, _ leading: Set<String>, _ run: FileSearch) async -> (shown: [FileHit], isCut: Bool) {
        var level = FolderLevel(contents)
        level.leading = leading
        return (try? await owner.run(tr("列文件夹"), work: run.hits(in: level, keys), commit: { $0 })) ?? (shown: [], isCut: false)
    }
    /// 认哪些是缓存要看每个文件夹里面，其中一个卡住时先列出来，标记随后补。
    private func soon<T: Sendable>(_ key: String, _ work: @escaping @Sendable () -> T) async -> T? {
        await withTaskGroup(of: T?.self) { [lane] group in
            group.addTask { await lane.run(key, work) }
            group.addTask { try? await Task.sleep(for: .milliseconds(80)); return nil }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }
    private func mark(_ run: FileSearch, _ work: @escaping @Sendable () -> Marks) async {
        guard let path = run.place, let marks = await lane.run("marks:\(path)", work), isWanted(run), !marks.skipped.isEmpty || !marks.isAllowed else { return }
        marks.apply(to: run); publish(run)
    }
    /// 这些链接里哪些指向文件夹，写绝对路径。目标可能在不答复的盘上：等不到的放在 `rest` 里，先当文件列出，再交给 `follow`。
    private func leading(_ links: [String]) async -> (known: Set<String>, rest: [String]) {
        guard !links.isEmpty, let disk = try? context.service(.fileDisk) else { return ([], []) }
        let late = links.filter(silent.contains), quick = late.isEmpty ? links : links.filter { !silent.contains($0) }
        if quick.isEmpty { return ([], late) }
        guard let known = await soon("links:" + quick.joined(separator: "\n"), { Set(quick.filter(disk.leadsToFolder)) }) else { return ([], links) }
        return (known, late)
    }
    /// 没等到的分开看，一个不答复不耽误别的：先补上答了的，其余的答一个补一个。
    /// - Parameter take: 收下至今知道指向文件夹的全部，随后会发布。
    private func follow(_ links: [String], _ known: Set<String>, _ run: FileSearch, _ take: @escaping @MainActor (Set<String>) async -> Void) {
        guard !links.isEmpty, let disk = try? context.service(.fileDisk) else { return }
        start { [weak self] in
            guard let self else { return }
            var all = known, late: [String] = []
            @MainActor func give() async { if isWanted(run) { await take(all); publish(run) } }
            await withTaskGroup(of: (String, Bool?).self) { group in
                var rest = links[...]
                // 停着的太多就不再看别的，每个都占着一条线程。
                func next() { if late.count < 32, let link = rest.popFirst() { group.addTask { (link, await self.soon("link:\(link)") { disk.leadsToFolder(link) }) } } }
                for _ in 0..<8 { next() }
                while let (link, leads) = await group.next(), isWanted(run) {
                    if let leads { silent.remove(link); if leads { all.insert(link) } } else { silent.insert(link); late.append(link) }
                    next()
                }
            }
            if all.count > known.count { await give() }
            await withTaskGroup(of: (String, Bool?).self) { [lane] group in
                for link in late { group.addTask { (link, await lane.run("link:\(link)") { disk.leadsToFolder(link) }) } }
                for await case (let link, let leads?) in group {
                    silent.remove(link)
                    if leads { all.insert(link); await give() }
                }
            }
        }
    }
    /// 收下一批，里面的链接归到它指向的那一类。
    private func add(_ hits: [FileHit], cut: Set<SearchCategory> = [], to run: FileSearch) async {
        let links = hits.filter { $0.kind == .link }, (known, rest) = await leading(links.map(\.path))
        guard isWanted(run) else { return }
        run.add(hits, cut: cut, leading: known)
        follow(rest, known, run) { known in run.add(links.filter { known.contains($0.path) }, leading: known) }
    }
    private func goDeeper(_ run: FileSearch, _ disk: any FileDisk) async {
        if run.pending.isEmpty { return }
        async let opened: Void = askOpened(run)
        async let aliases: Void = askAliases(run)
        await askSources(run)
        if isWanted(run), run.canWalk {
            var isNeeded = !run.isAnswered
            // 索引不收略过的文件夹里面，`dist` 也只收第一层，答得再肯定也不全。看不出来时宁可多找一遍。
            if !isNeeded, let path = run.level?.contents.path {
                let places = run.places, excludes = ExcludeFilter(run.settings.excludes, off: run.settings.offCacheGroups)
                isNeeded = await soon("skips:\(path)") {
                    var filter = FileFilter(query: FileQuery(), places: places, excludes: excludes, disk: disk, place: nil, inContents: false)
                    return filter.skips(path, (path as NSString).lastPathComponent)
                } ?? true
            }
            if isWanted(run), isNeeded || run.missesApps { await walk(run, disk, onlyApps: !isNeeded) }
        }
        finish(run, .walk)
        _ = await (opened, aliases)
    }
    /// - Parameter onlyApps: 别的索引已经答全了，只补它不收的应用。
    private func walk(_ run: FileSearch, _ disk: any FileDisk, onlyApps: Bool) async {
        guard let level = run.level?.contents else { return }
        var query = run.query
        if onlyApps { query.category = .apps }
        let walk = FolderWalk(), filter = FileFilter(query: query, places: run.places, excludes: ExcludeFilter(run.settings.excludes, off: run.settings.offCacheGroups), disk: disk, place: level.path, inContents: false)
        lane.start { walk.run(from: level, filter, disk) }
        // 停在某个文件夹里不出来时，它自己到不了点。
        let bell = Task { try await Task.sleep(for: FolderWalk.longest + .milliseconds(300)); walk.stop() }
        var shown = ContinuousClock.now
        for await hits in walk.found where isWanted(run) {
            await add(hits, to: run)
            if ContinuousClock.now - shown > .milliseconds(150) { publish(run); shown = .now }
        }
        bell.cancel()
        run.finishWalk(isComplete: walk.isComplete)
    }
    /// 只看用户点名的这一个。看不到也留着那一行，写明原因。
    private func look(at path: String, _ run: FileSearch) async {
        if let reason = blocked(path) { run.trouble = reason } else {
            let look = await files.look(path)
            guard isWanted(run) else { return }
            switch look {
            case .found(let facts):
                if !facts.isReadable, facts.kind != .link { run.trouble = FileRows.denied }   // 链接读不了多半是断了
                await add([FileHit(path: path, kind: facts.kind, level: 0, modified: facts.modified, size: facts.size, inode: facts.inode, device: facts.device, isRemote: facts.isPlaceholder)], to: run)
            case .unknown: run.trouble = FileRows.denied
            case .missing, nil: run.trouble = FileRows.gone
            }
        }
        finish(run, .only)
    }
    private func askSpots(_ run: FileSearch) async {
        let late = await askPlaces(run)
        if !late.isEmpty, isWanted(run) { publish(run) }   // 有块盘不答复，别的先列出来
        for task in late { await task.value }
        finish(run, .spots)
    }
    /// 什么也没找到：说得出哪里没查。要请用户选目录的已经问过了。
    private func askMissed(_ run: FileSearch) async {
        guard isWanted(run), run.pending.contains(.places) else { return }
        if run.isNothing, !run.needsFolders { await askPlaces(run) }
        finish(run, .places)
    }

    // MARK: 问索引与系统搜索

    private func askSources(_ run: FileSearch) async {
        if run.settings.source == .mixed {
            async let index: Void = askIndex(run)
            await askSystem(run)
            await index
        } else {
            await askIndex(run)
            guard isWanted(run), run.usesSystem else { return }
            // 即使名称已经够了，用户主动打开的正文搜索仍照常进行。
            if run.hasEnoughLocalNames, !run.expandsScope { finish(run, .names) }
            await askSystem(run)
        }
    }
    private func askIndex(_ run: FileSearch) async {
        if run.asksIndexNow { await query(run) }
        finish(run, .index)
        if isWanted(run) { follow() }   // 答复在路上时可能正好扫完了，那之后就没有通知了
    }
    private func query(_ run: FileSearch) async {
        do throws(ActionError) {
            let index = try openIndex(), answer = try await index.query(run.indexQuery, limit: FileMerge.kept)
            guard isWanted(run) else { return }
            // 索引只记着是链接，不知道指向哪里。
            let links = (answer.hits + answer.links).filter { $0.kind == .link }, (known, rest) = await leading(links.map(\.path))
            guard isWanted(run) else { return }
            run.accept(answer, roots: index.roots, leading: known)
            follow(rest, known, run) { known in run.take(links.filter { known.contains($0.path) }, leading: known) }
        } catch { if isWanted(run), error != .cancelled { run.fail(error) } }
    }
    /// 正显示着的这次查询，有的目录还没扫完：有了进展就重问，至多每秒一次，扫完再问最后一次。
    private func follow() {
        guard let run = latest, run.isIncomplete else { return }
        hasProgress = true
        if isFollowing { return }
        isFollowing = true
        start { [weak self] in
            defer { self?.isFollowing = false; if self?.hasProgress == true { self?.follow() } }   // 换了词，原来的停下以前可能又有进展
            while let self, hasProgress, run.isIncomplete {
                try? await Task.sleep(for: .seconds(1))
                guard isWanted(run) else { return }
                hasProgress = false
                await query(run)
                if run.asksSkipped, !run.pending.contains(.skipped) { await querySkipped(run) }
                guard isWanted(run) else { return }
                publish(run)
            }
        }
    }
    /// 一个文件夹也没找到，看看是不是有同名的被内置规则略过了。
    private func askSkipped(_ run: FileSearch) async {
        guard isWanted(run), run.pending.contains(.skipped) else { return }
        await querySkipped(run)
        finish(run, .skipped)
    }
    private func querySkipped(_ run: FileSearch) async {
        guard isWanted(run), !run.hasFolders else { return }
        var hits = run.skippedBySystem
        if run.hasIndex, !run.roots.isEmpty, let index = try? openIndex() { hits += (try? await index.querySkipped(run.query, limit: FileMerge.kept)) ?? [] }
        if isWanted(run) { run.cached.formUnion(hits.map(\.path)); run.skip(hits) }
    }
    /// 撤了权、不在线的目录里面的一个也不碰，连它所在的盘也不问（FIL-02）。
    private func reachable(_ items: [(path: String, id: String?)]) -> [(path: String, id: String?)] {
        let places = FilePlaces(settings, fileIndex?.roots)
        return items.filter { !places.isHidden($0.path) }
    }
    /// 打开过的、固定的、刚放好的自己去看：索引每类只给前 200 条，名称长的常用文件可能不在里面。变成了文件夹的（或反过来）、被略过的不要。
    private func askOpened(_ run: FileSearch) async {
        guard isWanted(run), run.pending.contains(.opened) else { return }
        guard let disk = try? context.service(.fileDisk) else { return finish(run, .opened) }
        let matcher = FileMatcher(run.query), place = run.level?.contents.path, known = run.known.filter { item in place.map { FilePlaces.contains(item.path, in: $0) } ?? true }, mounts = files.mounts().map(\.path), byText = run.placedByText
        let named = await lane.run(nil) { [keys] in known.filter { byText.contains($0.path) || matcher.level(keys.key(($0.path as NSString).lastPathComponent)) != nil } } ?? []
        guard isWanted(run) else { return }
        let query = run.query.showingGenerated
        func filter(inContents: Bool) -> FileFilter { FileFilter(query: query, places: run.places, excludes: ExcludeFilter(run.settings.excludes, off: run.settings.offCacheGroups), disk: disk, place: place, inContents: inContents) }
        let filters = (name: filter(inContents: false), text: filter(inContents: true))
        let disks = Dictionary(grouping: reachable(named)) { item in mounts.filter { FilePlaces.contains(item.path, in: $0) }.max { $0.count < $1.count } ?? "/" }
        // 只是补上名额以外的，盘不答复时不能让这次查询一直答不完：等一小会儿就先算答完，答了再补。
        let bell = start { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            // 要看的里面有刚放好的就多等一会儿：先算答完，选中的那一行会被说成失效，按下的键就白按了。
            if named.contains(where: { run.placed.contains($0.path) }) { try? await Task.sleep(for: .seconds(2)) }
            self?.finish(run, .opened)
        }
        defer { bell.cancel() }
        // 各盘分开看，一块不答复不耽误别的。先只问那块盘本身：同一块同时只问一次，免得每打一个字就又停住一条线程。
        await withTaskGroup(of: [FileHit].self) { [files, lane] group in
            for (mount, items) in disks {
                group.addTask {
                    guard await files.look(mount) != nil else { return [] }
                    let items = await self.reachable(items)   // 等的时候可能撤了权
                    return await lane.run(nil) {
                        var filters = filters
                        return items.compactMap { item in
                            guard case .found(let facts) = disk.look(item.path) else { return nil }
                            let file = SpotlightFile(path: item.path, kind: facts.kind, modified: facts.modified, size: facts.size)
                            return (byText.contains(item.path) ? filters.text.hit(file, facts) : filters.name.hit(file, facts)).flatMap { item.id == nil || $0.openID == item.id ? $0 : nil }
                        }
                    } ?? []
                }
            }
            for await hits in group where !hits.isEmpty { await add(hits, to: run); if disks.count > 1 || !run.pending.contains(.opened), isWanted(run) { publish(run) } }
        }
        let isLate = !run.pending.contains(.opened)
        run.hasSeenOpened = true
        finish(run, .opened)
        if isLate, run.offersFolders, run.isNothing, isWanted(run) { publish(run) }   // 先算答完时没出的卡，现在补上
    }
    /// 靠别名对得上的：照存着的位置直接去找，不问索引，没加进搜索目录的也有。找不到的不列。
    private func askAliases(_ run: FileSearch) async {
        guard isWanted(run), run.pending.contains(.aliases) else { return }
        guard let disk = try? context.service(.fileDisk) else { return finish(run, .aliases) }
        let bell = start { [weak self] in   // 理由同 `askOpened`
            try? await Task.sleep(for: .milliseconds(80))
            self?.finish(run, .aliases)
        }
        defer { bell.cancel() }
        let places = FilePlaces(settings, fileIndex?.roots)
        await withTaskGroup(of: (FolderAlias, FileHit?).self) { [lane] group in
            for (alias, level) in run.named {
                // 名目固定，一块不答复的盘不会每打一个字就又停住一条线程。级别因此另给。
                group.addTask {
                    var hit = await lane.run("alias:\(alias.id)") { AliasedFolder.find(alias.place, in: places, disk) } ?? nil
                    hit?.level = level
                    return (alias, hit)
                }
            }
            for await (alias, hit) in group {
                guard let hit, isWanted(run), run.add(hit, alias: alias.alias) else { continue }
                remember(hit.path, for: alias.id)
                publish(run)
            }
        }
        finish(run, .aliases)
    }
    private func askSystem(_ run: FileSearch) async {
        guard run.pending.contains(.names) || run.pending.contains(.contents) else { return }
        let known = indexed.flatMap { $0.session == run.request.session ? $0.folders : nil } ?? [], scopes = run.scopes
        guard let spotlight = try? context.service(.spotlight) else {
            run.indexed = []
            if run.needsFolders { await askPlaces(run) }
            return finish(run, .names, .contents)
        }
        let ready = await lane.run("indexed:\(scopes)") { scopes.filter { known.contains($0) || spotlight.isIndexed($0) } } ?? []
        guard isWanted(run) else { return }
        indexed = (run.request.session, known.union(ready))
        run.indexed = ready
        if run.needsFolders { await askPlaces(run) }
        if ready.isEmpty || run.isTooShort { return finish(run, .names, .contents) }
        async let names: Void = run.pending.contains(.names) ? find(.names, in: ready, spotlight, run) : ()
        async let contents: Void = run.pending.contains(.contents) ? find(.contents, in: ready, spotlight, run) : ()
        _ = await (names, contents)
    }
    /// 一路系统搜索。符合条件的够多了就停：系统按自己的次序给，头一批里不一定有最像的。只写条件时不停，最近的可能在最后一批。
    /// 被过滤掉的不算数，不然前面全是 `node_modules` 时会把没看完说成没有。
    private static let enough = 2000
    private func find(_ step: FileSearch.Step, in scopes: [String], _ spotlight: any Spotlight, _ run: FileSearch) async {
        let hold = owner.ledger.hold(label: step == .names ? tr("查文件名") : tr("查正文"), for: owner)
        defer { hold.release() }
        let sieve = Sieve(FileFilter(query: run.query, places: run.places, excludes: ExcludeFilter(run.settings.excludes, off: run.settings.offCacheGroups), disk: try? context.service(.fileDisk), place: run.level?.contents.path, inContents: step == .contents), run.found.pinned, run.opens), isByTime = run.query.isByTime
        func give(_ part: Sieve.Part) async { await add(part.hits, cut: !isByTime && part.count >= Self.enough ? [.apps, .folders, .files] : part.cut, to: run) }
        var shown: ContinuousClock.Instant?
        var search = SpotlightSearch(run.query, scopes: scopes, inContents: step == .contents)
        if run.query.category == .apps, search.extensions.isEmpty { search.extensions = ["app"] }   // 让系统先挑出来，不必把别的都看一遍
        do {
            for try await files in spotlight.find(search) {
                // 要收完的可能有几百批，不必批批都画。
                let isDue = !isByTime || shown.map { ContinuousClock.now - $0 > .milliseconds(150) } ?? true
                guard let part = await lane.run(nil, { isByTime ? sieve.sift(files, gives: isDue) : sieve.take(files) }), isWanted(run) else { return }
                if step == .names { run.skippedBySystem = part.skipped; run.blocked = part.blocked }   // 查正文的那一路不认名称，不能拿它的盖掉
                if part.isFresh { await give(part); publish(run); shown = .now }
                if !isByTime, part.count >= Self.enough { break }
            }
        } catch {
            if isWanted(run) { if step == .contents { run.contentsFailed = true } else { run.fail(.failed(.file, tr("系统搜索出错了"))) } }
        }
        // 攒着没画的，出了错也给。
        if isByTime, isWanted(run), let rest = await lane.run(nil, { sieve.sift([], gives: true) }), rest.isFresh { await give(rest) }
        finish(run, step)
    }
    /// 一次系统搜索的过滤，要看磁盘，在 `lane` 上做。一批做完才给下一批，不会同时进来两批。
    private final class Sieve: @unchecked Sendable {
        typealias Part = (hits: [FileHit], skipped: [FileHit], blocked: [FileHit], cut: Set<SearchCategory>, count: Int, isFresh: Bool)
        private var filter: FileFilter, best: FileMerge, count = 0
        /// 以下只有 `sift` 用。链接归哪一类还不知道，自己一份名额。
        private var links = FileMerge(isByTime: true), waiting: Set<String> = [], cut: Set<SearchCategory> = [], isFresh = false
        /// 名额满了的，留着的最后一条是什么时候改的。链接记在 nil 名下。
        private var last: [SearchCategory?: Date] = [:]
        init(_ filter: FileFilter, _ pinned: Set<String>, _ opens: OpenRanks) { self.filter = filter; best = FileMerge(pinned: pinned, opens: opens, isByTime: filter.query.isByTime, relevance: FileRelevance(filter.query, in: filter.places)) }
        func take(_ files: [SpotlightFile]) -> Part {
            let hits = files.compactMap { filter.hit($0) }, links = hits.filter { $0.kind == .link }
            // 链接归哪一类还不知道，不占名额，只给一次。
            best.add(hits.filter { $0.kind != .link }); count += hits.count
            let sorted = hits.isEmpty ? [] : best.sorted()
            return (sorted + links, filter.skipped, filter.blocked, best.paths.count > sorted.count ? FileMerge.cut(sorted) : [], count, !hits.isEmpty)
        }
        /// 只写条件时：每一批都看，各类只留最新的。
        /// - Parameter gives: 为假时先攒着，下次一起给。
        func sift(_ files: [SpotlightFile], gives: Bool) -> Part {
            // 一批里也从新的看起，分成小段：名额一满，剩下更旧的就不必去看盘。系统没说时间的要看了盘才知道，不跳过。
            let files = files.sorted { $0.modified ?? .distantFuture > $1.modified ?? .distantFuture }
            for start in stride(from: 0, to: files.count, by: FileMerge.kept) {
                let hits = files[start..<min(start + FileMerge.kept, files.count)].compactMap { isTooOld($0) ? nil : filter.hit($0) }
                if hits.isEmpty { continue }
                let new = hits.filter { $0.kind == .link }
                best.add(hits.filter { $0.kind != .link }); links.add(new); waiting.formUnion(new.map(\.path))
                isFresh = true
                for (category, oldest) in trim(&best) { last[category] = oldest }
                for oldest in trim(&links).values { last[.none] = oldest }
            }
            guard gives, isFresh else { return ([], filter.skipped, filter.blocked, cut, 0, false) }
            defer { waiting = []; isFresh = false }
            return (best.sorted() + links.sorted().filter { waiting.contains($0.path) }, filter.skipped, filter.blocked, cut, 0, true)
        }
        /// 比留着的最后一条还旧的。没看它合不合条件，也算还有。
        private func isTooOld(_ file: SpotlightFile) -> Bool {
            guard let modified = file.modified else { return false }
            let category = file.kind == .link ? nil : FileHit.category(of: file.kind == .folder ? (file.path as NSString).lastPathComponent : "", file.kind)
            guard let oldest = last[category], modified < oldest else { return false }
            drop(category)
            return true
        }
        private func drop(_ category: SearchCategory?) {
            let missing = Set(category.map { [$0] } ?? [.folders, .files]).subtracting(cut)
            if !missing.isEmpty { cut.formUnion(missing); isFresh = true }
        }
        /// 名额以外的去掉。答已经满了的几类各留到什么时候。
        private func trim(_ merge: inout FileMerge) -> [SearchCategory: Date] {
            let kept = merge.sorted()
            if merge.count > kept.count { FileMerge.cut(kept).forEach { drop(kept[0].kind == .link ? nil : $0) }; merge = FileMerge(kept, isByTime: true) }
            return Dictionary(grouping: kept, by: \.category).filter { $0.value.count >= FileMerge.kept }.compactMapValues { $0.last?.modified }
        }
    }

    // MARK: 动作

    private func actions(for hit: FileHit, in run: FileSearch, at site: FileActions.Site) -> [SearchResult.Action] {
        let isFolder = hit.category == .folders
        var choose: SearchResult.Action.Effect?
        if isFolder, case .choosing(let text) = run.mode { choose = run.entering(hit.path, text: text) }
        var add: FileActions.Change?
        if fileIndex != nil, run.isAddable(hit) {
            add = { [weak self, weak run] () throws(ActionError) in
                guard let self else { throw .stale }
                return try await addFolder(hit.path, run)
            }
        }
        var actions = files.list(hit, at: site, enter: isFolder ? run.entering(hit.path) : nil, choose: choose, pin: pin(hit, in: run), alias: isFolder ? aliasing(hit) : nil, add: add, parent: run.parentAction(for: hit.path))
        if add != nil, let index = actions.firstIndex(where: { $0.id == "addFolder" }) { actions[index].asksSystem = true }
        for id in ["open", "openWith"] { if let index = actions.firstIndex(where: { $0.id == id }) { count(&actions[index], hit) } }
        return actions
    }
    /// 真的打开了才记一次，用「打开方式」里的也算。
    private func count(_ action: inout SearchResult.Action, _ hit: FileHit) {
        switch action.effect {
        case .run(let open): action.effect = .run { [weak self] () throws(ActionError) in
            try await open()
            self?.changeOpens { $0.add(hit.path, id: hit.openID) }
        }
        case .submenu(let list): action.effect = .submenu { [weak self] () throws(ActionError) in
            var actions = try await list()
            if let self { for index in actions.indices { count(&actions[index], hit) } }
            return actions
        }
        default: break
        }
    }
    /// 把列着的一个文件夹添加成搜索目录（决策 10）。
    private func addFolder(_ path: String, _ run: FileSearch?) async throws(ActionError) -> SearchOutcome {
        let (new, failure) = try await add([path])
        if let failure { throw failure }
        if let run, latest === run, run.mode == .start { askAgain() } else if let run, latest === run {
            run.cached.remove(path); run.added.append(path)
            if run.mode == .browsing { run.mark((run.level?.skipped ?? []).subtracting([(path as NSString).lastPathComponent])) } else if run.mode != .spots, !run.isNamed { await query(run) }   // 边扫边出
            if latest === run { publish(run) }
        }
        var done = SearchOutcome(text: tr("已添加到搜索目录"), keepsRow: true)
        if let root = new.first { done.undo = { [weak self] () throws(ActionError) in
            guard let self else { throw .stale }
            try edit { $0.roots.removeAll { $0.id == root.id } }
        } }
        return done
    }
    /// 执行、预览、拖出之前再看一眼：所在的目录仍可查，还在原处、还是列出时的那一个。不对就停，绝不换成同名的另一个（FIL-05、FIL-06）。
    /// - Parameter isNamed: 用户点名的那一个。它所在的搜索目录只是自己不见了的，不拦，与列出时一样。
    private func verify(_ hit: FileHit, isNamed: Bool) async -> String? {
        // 列出以后目录可能撤了权、断了盘。几路的命中都要看，而且不再去碰它（FIL-02）。
        if isNamed, let reason = blocked(hit.path) { return reason }
        if isNamed || !FilePlaces(settings, fileIndex?.roots).isHidden(hit.path) {
            switch await files.look(hit.path) {
            case .unknown: return hit.root == nil || fileIndex?.isCurrent(hit) == true ? nil : FileRows.gone
            case .found(let facts) where facts.kind == hit.kind:
                if hit.root != nil { return fileIndex?.isCurrent(hit) == true ? nil : FileRows.gone }
                if hit.device == nil || hit.device == facts.device && hit.inode == facts.inode { return nil }
            default: break
            }
        }
        return FileRows.gone
    }

    /// 盖住它的搜索目录撤了权、不在线，为什么读不了：里面的一个也不碰（FIL-02）。
    private func blocked(_ path: String) -> String? {
        switch FilePlaces(settings, fileIndex?.roots).blocker(of: path) {
        case .offline: FileRows.offline
        case .denied: FileRows.denied
        default: nil
        }
    }

    // MARK: 别名

    private func alias(at path: String) -> FolderAlias? { settings.aliases.first { $0.place.path == path } }
    private func aliasing(_ hit: FileHit) -> SearchResult.Action {
        let path = hit.path
        return .init(id: "alias", title: RowWords.setAlias, symbol: "tag", failureTitle: RowWords.noAlias, effect: .edit(SearchEdit(text: alias(at: path)?.alias ?? "", button: RowWords.done, validate: { [weak self] text in
            let text = FolderAlias.trimmed(text)
            if text.isEmpty { return nil }
            if let problem = FolderAlias.problem(in: text) { return problem }
            guard let self else { return nil }
            return settings.aliases.count >= FilesSettings.aliasLimit && alias(at: path) == nil ? tr("先清除一个别名") : nil
        }, commit: { [weak self] text throws(ActionError) in
            guard let self else { throw .stale }
            return try await setAlias(FolderAlias.trimmed(text), of: path)
        })), progressTitle: RowWords.settingAlias)
    }
    /// - Parameter alias: 空的是去掉。
    private func setAlias(_ alias: String, of path: String) async throws(ActionError) -> SearchOutcome {
        if alias.isEmpty { try change { $0.aliases.removeAll { $0.place.path == path } } } else {
            let disk = try context.service(.fileDisk)
            guard let spot = await lane.run(nil, { disk.spot(of: path) }) ?? nil else { throw .failed(.file, FileRows.gone) }
            let new = FolderAlias(place: SavedPlace(spot, path: path, name: FolderNames.title(of: path)), alias: alias)
            try change { settings in
                // 换过挂载点的那个又设了一次：认位置，不加成两条。
                if let old = settings.aliases.firstIndex(where: { $0.id == new.id }) { settings.aliases[old] = new } else { settings.aliases.append(new) }
            }
        }
        latest?.forgetAlias(of: path)
        if let latest { publish(latest) }
        return SearchOutcome(text: alias.isEmpty ? tr("已清除别名") : tr("已设置别名"), keepsRow: true)
        func change(_ body: (inout FilesSettings) -> Void) throws(ActionError) {
            settings = try FilesSettings.edit(context.service(.preferences), body)
            try? context.service(.handoff).changes.send()   // 设置页写着有几个
        }
    }

    // MARK: 固定

    /// 已固定的给「取消固定」。文件夹里的应用不给：固定应用是应用来源的事，两边各存一份就重了。
    private func pin(_ hit: FileHit, in run: FileSearch) -> SearchResult.Action? {
        let path = hit.path, isFolder = hit.category == .folders
        if let old = run.pins.first(where: { $0.place.path == path }) { return unpin(old.id) }
        if hit.category == .apps { return nil }
        // 满了的写在底栏：`.run` 没做成会弹窗。
        if run.pins.count >= FilesSettings.pinLimit { return .init(id: "pin", title: RowWords.pin, symbol: "pin", effect: .change { SearchOutcome(text: tr("先取消固定一个"), keepsRow: true) }, progressTitle: RowWords.pinning) }
        return .init(id: "pin", title: RowWords.pin, symbol: "pin", failureTitle: RowWords.notPinned, staysOpen: true, effect: .run { [weak self] () throws(ActionError) in
            guard let self else { throw .stale }
            let disk = try context.service(.fileDisk)
            guard let spot = await lane.run(nil, { disk.spot(of: path) }) ?? nil else { throw .failed(.file, FileRows.gone) }
            let new = PinnedFile(place: SavedPlace(spot, path: path, name: FolderNames.title(of: path)), isFolder: isFolder)
            try changePins { settings in
                // 换过挂载点的那个又固定了一次：只记下新路径。
                if let old = settings.pins.firstIndex(where: { $0.id == new.id }) { settings.pins[old].place = new.place } else { settings.pins.append(new) }
            }
        })
    }
    private func unpin(_ id: String) -> SearchResult.Action {
        .init(id: "unpin", title: RowWords.unpin, symbol: "pin.slash", staysOpen: true, effect: .run { [weak self] () throws(ActionError) in try self?.changePins { $0.pins.removeAll { $0.id == id } } })
    }
    /// 与索引、设置页无关，不对账。正显示着的跟着换，不重查。
    private func changePins(_ change: (inout FilesSettings) -> Void) throws(ActionError) {
        settings = try FilesSettings.edit(context.service(.preferences), change)
        if let latest { latest.pins = settings.pins; publish(latest) }
    }
    /// 查出来的不动：那一行标着「已处理」，撤销后面板会重问。「固定」一组里可能还列着它里面的，要换成新位置。
    private func follow(from old: String, to new: String) async {
        placed.remove(old); placed.insert(new)
        // 放回的是文件夹：正列着的、在它里面的也跟着回来了，索引同样还不知道。
        if let latest { placed.formUnion(latest.found.sorted { FilePlaces.contains($0.path, in: new) }.map(\.path)) }
        guard !settings.pins.isEmpty || !settings.aliases.isEmpty, let disk = try? context.service(.fileDisk) else { return }
        guard let (from, to) = await lane.run(nil, { (disk.spot(of: old), disk.spot(of: new)) }), let from, let to, let preferences = try? context.service(.preferences) else { return }
        var renamed: [String: String] = [:]
        let aliases = settings.aliases
        guard let new = try? FilesSettings.edit(preferences, { renamed = $0.follow(from: from, to: to, path: new) }) else { return }
        settings = new
        if new.aliases != aliases { try? context.service(.handoff).changes.send() }
        let rows = renamed.mapValues { rowIDs[$0] ?? $0 }
        renamed.values.forEach { rowIDs[$0] = nil }
        rowIDs.merge(rows) { $1 }
        if let latest, latest.mode == .start { latest.pins = settings.pins; publish(latest) }
    }

    /// 存着的位置现在的路径。路径没变时只问它自己那块盘。盘没插是 nil。
    private func locate(_ place: SavedPlace) async -> String? {
        guard let disk = try? context.service(.fileDisk) else { return nil }
        return await lane.run("locate:\(place.id)") { AliasedFolder.path(of: place, disk) } ?? nil
    }
    /// 路径变了就存回去。
    private func remember(_ path: String, for id: String) {
        guard (settings.pins.map(\.place) + settings.aliases.map(\.place)).contains(where: { $0.id == id && $0.path != path }) else { return }
        try? changePins { settings in
            for index in settings.pins.indices where settings.pins[index].id == id { settings.pins[index].place.path = path }
            for index in settings.aliases.indices where settings.aliases[index].id == id { settings.aliases[index].place.path = path }
        }
    }
    /// 要进的文件夹是固定的、在固定的里面，或正是某个固定项所在的（「看所在的文件夹」）：它现在在哪。
    private func relocated(_ path: String) async -> String? {
        let inside = settings.pins.filter({ $0.isFolder && FilePlaces.contains(path, in: $0.place.path) }).max(by: { $0.place.path.count < $1.place.path.count })
        guard let pin = inside ?? settings.pins.first(where: { FilePlaces.parent(of: $0.place.path) == path }), let now = await locate(pin.place) else { return nil }
        remember(now, for: pin.id)
        return inside == nil ? FilePlaces.parent(of: now) : now + path.dropFirst(pin.place.path.count)
    }
    /// 「固定」一组里的，执行之前：先照位置找到现在的路径，再看还在不在、种类对不对。不比文件号：很多应用存盘会换掉原文件。
    private func verify(_ id: String) async -> String? {
        guard let pin = settings.pins.first(where: { rowID($0) == id }) else { return FileRows.lost }
        if let reason = blocked(pin.place.path) { return reason }
        guard let path = await locate(pin.place) else { return FileRows.offline }
        if path != pin.place.path, let reason = blocked(path) { return reason }
        var hit = FileHit(path: path, kind: pin.isFolder ? .folder : .file, level: 0)
        switch await files.look(path) {
        case .unknown: break
        case .found(let facts):
            hit = FileHit(path: path, kind: facts.kind, level: 0, modified: facts.modified, size: facts.size, inode: facts.inode, device: facts.device, isRemote: facts.isPlaceholder)
            if facts.kind == .link, let disk = try? context.service(.fileDisk) { hit.leadsToFolder = await lane.run("link:\(path)") { disk.leadsToFolder(path) } ?? false }
            if (hit.category == .folders) != pin.isFolder { return FileRows.lost }
        case .missing, nil: return FileRows.lost
        }
        let isNew = located.updateValue(hit, forKey: id) == nil
        // 接着要用行上的路径预览、拖出，所以在答复之前就换好。
        if path != pin.place.path { remember(path, for: pin.id) } else if isNew, let latest, latest.mode == .start { publish(latest) }
        return nil
    }
    /// 列的时候没看过盘，做的时候照 `verify` 刚找到的那一个来：路径、文件号都是现在的。
    private func actions(for pin: PinnedFile, in run: FileSearch, at site: FileActions.Site) -> [SearchResult.Action] {
        let id = rowID(pin)
        // 两个号是占位的：没有它们就不列要动磁盘的几项。
        let shown = FileHit(path: pin.place.path, kind: pin.isFolder ? .folder : .file, level: 0, inode: 0, device: 0)
        return actions(for: shown, in: run, at: site).map { listed in
            if ["pin", "unpin"].contains(listed.id) { return listed }
            var action = listed
            let now = { @MainActor @Sendable [weak self] () throws(ActionError) -> SearchResult.Action.Effect in
                guard let self, let hit = located[id], let found = actions(for: hit, in: run, at: self.site).first(where: { $0.id == listed.id }) else { throw .stale }
                return found.effect
            }
            switch listed.effect {
            case .run: action.effect = .run { () throws(ActionError) in if case .run(let body) = try now() { try await body() } }
            case .change: action.effect = .change { () throws(ActionError) in
                guard case .change(let body) = try now() else { throw .stale }
                return try await body()
            }
            case .submenu: action.effect = .submenu { () throws(ActionError) in
                guard case .submenu(let load) = try now() else { throw .stale }
                return try await load()
            }
            case .edit(var edit):
                edit.validate = { text in if case .edit(let edit)? = try? now() { await edit.validate(text) } else { nil } }
                edit.commit = { text throws(ActionError) in
                    guard case .edit(let edit) = try now() else { throw .stale }
                    return try await edit.commit(text)
                }
                action.effect = .edit(edit)
            case .rewrite: break
            }
            return action
        }
    }
}

/// 照存着的位置找一个文件夹。会碰磁盘，只在 `DiskLane` 上调用；搜索与设置里的表单共用。
enum AliasedFolder {
    enum State: Equatable { case /* 现在的路径 */ here(String), gone, offline, denied }
    /// - Parameter places: 撤了权、不在线的目录里面的一个也不碰（FIL-02）。
    static func find(_ place: SavedPlace, in places: FilePlaces, _ disk: any FileDisk) -> FileHit? {
        guard !places.isHidden(place.path), let path = path(of: place, disk), !places.isHidden(path) else { return nil }
        return folder(at: path, disk)
    }
    private static func folder(at path: String, _ disk: any FileDisk) -> FileHit? {
        guard case .found(let facts) = disk.look(path) else { return nil }
        var hit = FileHit(path: path, kind: facts.kind, level: 0, modified: facts.modified, size: facts.size, inode: facts.inode, device: facts.device, isRemote: facts.isPlaceholder)
        if facts.kind == .link { hit.leadsToFolder = disk.leadsToFolder(path) }
        return hit.category == .folders ? hit : nil
    }
    static func state(_ place: SavedPlace, in places: FilePlaces, _ disk: any FileDisk) -> State {
        func blocked(_ path: String) -> State? { places.blocker(of: path).map { $0 == .denied ? .denied : .offline } }
        if let state = blocked(place.path) { return state }
        guard let path = path(of: place, disk) else { return .offline }
        return blocked(path) ?? (disk.look(path) == .unknown || folder(at: path, disk) != nil ? .here(path) : .gone)
    }
    /// 路径没变时只问它自己那块盘。盘没插是 nil。
    static func path(of place: SavedPlace, _ disk: any FileDisk) -> String? { disk.spot(of: place.path) == place.spot ? place.path : disk.path(of: place.spot) }
}
