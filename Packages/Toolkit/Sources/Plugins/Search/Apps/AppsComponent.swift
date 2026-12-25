import Contracts
import Foundation
import SearchCommon

/// 应用搜索与启动（APP-01 至 APP-04）。没有监听和定时器，只在有查询时读应用文件夹。
public final class AppsComponent: SearchProviding {
    public nonisolated static let manifest = ComponentManifest(
        id: "search.apps", title: "应用", summary: "按名称、拼音或别名打开应用", enabledByDefault: true,
        actions: [
            ActionDescriptor(id: "search.apps.refresh", title: "刷新应用列表", symbol: "arrow.clockwise", entries: [.search]),
            ActionDescriptor(id: "search.apps.aliases", title: "管理应用别名…", aliases: ["别名"], symbol: "tag", entries: [.search]),
        ],
        optional: [Capability.appFolders.id, Capability.appWorkspace.id, Capability.preferences.id, Capability.clipboard.id, Capability.files.id, Capability.reveal.id],
        symbol: "a.square",
        sources: [SearchSourceDescriptor(id: "apps", title: "应用", order: 10, categories: [.apps])])

    private let context: ComponentContext
    private var owner: Owner { context.owner }
    /// 只读的缓存，设置区改完偏好调 `reload()` 才重读。
    private lazy var settings = readSettings()
    private var catalog: AppCatalog?
    /// 这次打开面板已经核对过目录（APP-01：先列已有结果，再刷新）。
    private var checked: UUID?
    /// 正在读的那一轮；`session` 是哪次打开面板要的，nil 是手动刷新。几次输入共用它，取消其中一次查询不会让它白读。
    private var reading: (session: UUID?, task: Task<ActionError?, Never>)?
    /// 最近开始的一轮，可能已经取消。每一轮都先等上一轮放手，所以收尾只要等它。
    private var last: Task<ActionError?, Never>?
    private var round = 0
    private var queries: [UUID: Task<Void, Never>] = [:]
    /// 面板上正显示着的那次查询。执行时发现应用没了，凭它把这一行撤下来。
    private var latest: (request: SearchRequest, update: @MainActor (SearchBatch) -> Void)?

    public init(context: ComponentContext) throws(ActionError) { self.context = context }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case "search.apps.refresh":
            let read = refresh()
            if let error = await withTaskCancellationHandler(operation: { await read.value }, onCancel: { read.cancel() }) { throw error }
        case "search.apps.aliases": try context.service(.reveal).reveal(AppsReveal.target())
        default: throw .notAccepted
        }
        return .empty
    }

    public func shutdown() async throws(ActionError) {
        latest = nil
        let running = Array(queries.values)
        running.forEach { $0.cancel() }; last?.cancel()
        for query in running { await query.value }
        _ = await last?.value
        reading = nil; last = nil; catalog = nil; checked = nil
    }

    // MARK: 查询

    public func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        latest = nil
        // 空输入只列命令（APP-03），也就不用读目录。
        guard request.tokens.isEmpty, !request.text.allSatisfy(\.isWhitespace) else { update(SearchBatch(items: [], isFinal: true)); return nil }
        latest = (request, update)
        let isChecked = checked == request.session && catalog != nil
        if catalog != nil { update(SearchBatch(items: items(for: request.text), isFinal: isChecked)) }
        if isChecked { return nil }
        // 上一次输入要的那一轮还在读就一起等，不另读。
        let first = reading?.task ?? startReading(for: request.session), id = UUID()
        let task = Task {
            defer { queries[id] = nil }
            // 面板收起、停用、取消之后都没有人等结果了。
            @MainActor func isWanted() -> Bool { !Task.isCancelled && owner.isActive && latest?.request.session == request.session }
            var error = await first.value
            // 等的那一轮可能中途被「刷新」或改过的设置换掉，接着等新的一轮。
            while error == .cancelled, isWanted() { error = await (reading?.task ?? startReading(for: request.session)).value }
            if isWanted() { update(SearchBatch(items: items(for: request.text), isFinal: true, failure: error)) }
        }
        queries[id] = task
        return task
    }
    public func searchEnded(_ session: UUID) {
        if latest?.request.session == session { latest = nil }
        guard let reading, reading.session == session else { return }
        reading.task.cancel()
        self.reading = nil
    }

    private func items(for text: String) -> [SearchResult] {
        (catalog?.matches(text, aliases: settings.aliases) ?? []).map(row)
    }
    private func row(_ match: AppCatalog.Match) -> SearchResult {
        let app = match.app
        return SearchResult(id: app.path, title: app.info.name, icon: .file(URL(filePath: app.path)), subtitle: app.place, origin: "应用", level: match.level,
                            accessories: [app.info.version.map { .text($0) }, match.alias.map { .tag($0) }].compactMap(\.self),
                            actions: [
                                action("open", "打开", "a.square", failure: "没有打开", on: app) { this, app throws(ActionError) in try await AppLauncher.open(app, with: this.context.service(.appWorkspace)) },
                                action("reveal", "在访达中显示", "folder", key: KeyCombo(36, .command), failure: "没有打开", on: app) { this, app throws(ActionError) in
                                    try this.context.service(.files).reveal([URL(filePath: app.path)])
                                },
                                action("copyPath", "复制路径", "doc.on.doc", key: KeyCombo(8, [.option, .command]), failure: "没有复制", on: app) { this, app throws(ActionError) in
                                    try await this.context.service(.clipboard).write(.text(app.path))
                                },
                                SearchResult.Action(id: "alias", title: "设置别名…", symbol: "tag", startsGroup: true, effect: .run { [weak self] () throws(ActionError) in
                                    guard let self else { throw .stale }
                                    try context.service(.reveal).reveal(AppsReveal.target(app: app.path))
                                }),
                            ])
    }
    private func action(_ id: String, _ title: String, _ symbol: String, key: KeyCombo? = nil, failure: String, on app: InstalledApp,
                        _ run: @escaping @MainActor @Sendable (AppsComponent, InstalledApp) async throws(ActionError) -> Void) -> SearchResult.Action {
        SearchResult.Action(id: id, title: title, symbol: symbol, key: key, failureTitle: failure, effect: .run { [weak self] () throws(ActionError) in
            guard let self else { throw .stale }
            try await verify(app)
            try await run(self, app)
        })
    }
    /// 执行前再看一眼：还在原处、还是原来那个应用。不对就停，绝不换成同名的另一份（APP-04）。
    private func verify(_ app: InstalledApp) async throws(ActionError) {
        let disk = try context.service(.appFolders)
        let info = try await owner.run("核对应用", work: { disk.read(app.path) }, commit: { $0 })
        if let info, info.bundleID == app.info.bundleID { return }
        catalog?.apps.removeAll { $0.path == app.path }
        checked = nil
        if let latest { latest.update(SearchBatch(items: items(for: latest.request.text), isFinal: true)) }
        throw .failed(.file, "应用不在原处了")
    }

    // MARK: 目录

    /// 全部重读一遍，不沿用上一轮（APP-01 的手动刷新）。
    @discardableResult func refresh() -> Task<ActionError?, Never> { startReading(for: nil) }
    /// 偏好变了。平时不当场读目录，等下一次查询；正在读的那一轮用的是旧清单，换一轮。
    func reload() {
        settings = readSettings(); checked = nil
        if let reading { startReading(for: reading.session) }
    }
    private func readSettings() -> AppsSettings { .load(try? context.service(.preferences)) }

    @discardableResult private func startReading(for session: UUID?) -> Task<ActionError?, Never> {
        let previous = last, folders = settings.folders, old = session == nil ? nil : catalog
        previous?.cancel()
        round += 1
        let task = Task { [weak self, owner, context, round] () -> ActionError? in
            _ = await previous?.value
            do throws(ActionError) {
                let disk = try context.service(.appFolders)
                try await owner.run("读应用列表", work: { try AppCatalog.read(adding: folders, from: disk, reusing: old) }) { self?.accept($0) }
                return nil
            } catch {
                // 已经换了新的一轮就不动 `reading`。
                if let self, self.round == round { reading = nil }
                return error
            }
        }
        reading = (session, task); last = task
        return task
    }
    private func accept(_ fresh: AppCatalog) { catalog = fresh; checked = latest?.request.session; reading = nil }
}

/// 从面板跳到设置里的应用设置区时带的参数。
enum AppsReveal {
    static let anchor = "apps", aliases = "aliases"
    /// - Parameter app: 要设别名的那个应用；nil 只打开别名面板。
    static func target(app: String? = nil) -> RevealTarget {
        .feature("search", anchor: anchor, argument: app.map { "\(aliases):\($0)" } ?? aliases)
    }
}
