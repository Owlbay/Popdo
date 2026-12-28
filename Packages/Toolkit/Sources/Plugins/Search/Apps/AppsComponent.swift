import Contracts
import Foundation
import SearchCommon
import Words

/// 应用搜索与启动（APP-01 至 APP-04）。没有监听和定时器，只在有查询时读应用文件夹。
public final class AppsComponent: SearchProviding {
    public nonisolated static let manifest = ComponentManifest(
        id: "search.apps", title: name("应用"), summary: tr("按名称、拼音或别名打开应用"), enabledByDefault: true,
        actions: [
            ActionDescriptor(id: "search.apps.refresh", title: name("刷新应用列表"), aliases: synonyms("刷新应用列表、"), symbol: "arrow.clockwise", entries: [.search]),
            ActionDescriptor(id: "search.apps.aliases", title: name("管理应用别名…"), aliases: synonyms("别名、管理应用别名…"), symbol: "tag", entries: [.search]),
        ],
        optional: [Capability.appFolders.id, Capability.appWorkspace.id, Capability.preferences.id, Capability.clipboard.id, Capability.files.id, Capability.reveal.id,
                   Capability.fileWork.id, Capability.handoff.id],
        symbol: "a.square",
        sources: [SearchSourceDescriptor(id: "apps", title: tr("应用"), order: 10, categories: [.apps], answersBlank: true)])

    /// 「显示简介」靠访达自带的系统服务，还没有在真机上试过调不调得起。试成了改成 true。
    static let hasTriedInfo = false
    var listsInfo = hasTriedInfo
    /// 访达与本应用不给隐藏和退出：退掉它们，用户会以为电脑或 Popdo 坏了。
    var ownID = Bundle.main.bundleIdentifier
    /// 请求退出后盯多久（每次 100 毫秒）。到时还在，多半是在问要不要保存，不算失败。
    var quitChecks = 30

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
    /// 请求过退出、还在盯着的。动作不能陪着等：它一返回面板就收起动作层，晚几秒返回会收掉用户后来打开的那一层。
    private var watches: [UUID: Task<Void, Never>] = [:]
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
        let running = Array(queries.values) + Array(watches.values)
        running.forEach { $0.cancel() }; last?.cancel()
        for query in running { await query.value }
        _ = await last?.value
        reading = nil; last = nil; catalog = nil; checked = nil
    }

    // MARK: 查询

    public func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        latest = nil
        guard request.tokens.isEmpty, request.category != nil || request.scope?.contains(.apps) != false else { update(SearchBatch(items: [], isFinal: true)); return nil }
        latest = (request, update)
        // 刚打开时只列固定的（APP-03），也就不用读目录；「应用」类别里空输入列全部。
        if Self.isStart(request) { publish(isFinal: true); return nil }
        let isChecked = checked == request.session && catalog != nil
        if catalog != nil { publish(isFinal: isChecked) }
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
            if isWanted() { publish(isFinal: true, failure: error) }
        }
        queries[id] = task
        return task
    }
    private static func isStart(_ request: SearchRequest) -> Bool { request.isAll && request.text.allSatisfy(\.isWhitespace) }
    /// 照目录与此刻谁在运行，给正显示着的那次查询一批结果。
    private func publish(isFinal: Bool, failure: ActionError? = nil) {
        guard let (request, update) = latest else { return }
        // 全照存下的写，不看它还在不在（决策 11）。
        if Self.isStart(request) {
            return update(SearchBatch(items: settings.pins.map { pin in
                row(AppCatalog.Match(app: InstalledApp(path: pin.path, real: pin.path, info: AppInfo(bundleID: pin.bundleID, name: pin.name), place: "", keys: []), level: 0), isRunning: false, pin: pin, isStart: true)
            }, isFinal: true))
        }
        let isBlank = request.text.allSatisfy(\.isWhitespace), isApps = request.category == .apps || request.category == nil && request.scope?.contains(.apps) == true
        let found = (isBlank ? catalog?.all() : catalog?.matches(request.text, aliases: settings.aliases, pins: settings.pins, opens: settings.opens.ranks())) ?? []
        // 一个也没有才猜。条数不算它们：那不是找到的。
        let listed = found.isEmpty && !isBlank ? catalog?.guesses(request.text, opens: settings.opens.ranks()) ?? [] : found
        let running = listed.isEmpty ? [] : (try? context.service(.appWorkspace))?.runningApps() ?? []
        // 全给：分组时面板自己收成几条加组末一行，只有应用一组时要能全部展开。
        update(SearchBatch(items: listed.map { match in row(match, isRunning: running.contains(match.app.real), pin: settings.pins.first { $0.matches(match.app) }) }, isFinal: isFinal, emptyActions: isApps && isFinal && listed.isEmpty ? [addFolder] : [], failure: failure,
                           counts: [.apps: SearchCount(value: found.count, isExact: isFinal)]))
    }
    /// 「应用」没有结果时：要找的可能在别的文件夹里。
    private var addFolder: SearchResult.Action {
        SearchResult.Action(id: "addAppFolder", title: tr("添加应用文件夹…"), symbol: "folder.badge.plus", failureTitle: tr("没有添加"), staysOpen: true, opensWindow: true,
                            effect: .run { [weak self] () throws(ActionError) in
            guard let self else { throw .stale }
            try await pickFolder()
        })
    }
    private func pickFolder() async throws(ActionError) {
        let path = try await context.service(.files).pick(FilePick(kind: .folder)).url.path
        try owner.checkActive()
        let preferences = try context.service(.preferences), disk = try context.service(.appFolders)
        var new = AppsSettings.load(preferences)
        guard !AppFolder.all(adding: new.folders, disk: disk).contains(where: { $0.roots.contains(path) }) else { return }
        new.folders.append(path)
        try preferences.save(new)
        // 设置页开着时要跟着变。
        try? context.service(.handoff).changes.send()
        reload()
        if let latest { _ = search("apps", latest.request, update: latest.update) }
    }
    public func searchEnded(_ session: UUID) {
        if settings.opens.hasExpired() { changeOpens { $0.prune() } }
        if latest?.request.session == session { latest = nil; watches.values.forEach { $0.cancel() } }
        guard let reading, reading.session == session else { return }
        reading.task.cancel()
        self.reading = nil
    }

    /// - Parameter isStart: 在「固定」一组里：组名说了，不再画图钉。
    private func row(_ match: AppCatalog.Match, isRunning: Bool, pin: PinnedApp?, isStart: Bool = false) -> SearchResult {
        let app = match.app, url = URL(filePath: app.path)
        var actions = [
            action("open", RowWords.open, "a.square", failure: RowWords.notOpened) { this throws(ActionError) in
                var app = app
                // 存下的可能是链接；不给真实路径，已经在跑的会被当成别处的那一份，又另起一个（APP-04）。
                if isStart {
                    let disk = try this.context.service(.appFolders), path = app.path
                    app.real = try await this.owner.run(tr("核对应用"), work: { disk.real(path) }, commit: { $0 })
                }
                try await AppLauncher.open(app, with: this.context.service(.appWorkspace))
                this.changeOpens { $0.add(app.path, id: app.info.bundleID) }
            },
            action("reveal", RowWords.reveal, "folder", key: KeyCombo(36, .command), failure: RowWords.notOpened) { this throws(ActionError) in try this.context.service(.files).reveal([url]) },
            self.pin(app, as: pin),
            action("copyPath", RowWords.copyPath, "doc.on.doc", key: KeyCombo(8, [.option, .command]), failure: RowWords.notCopied) { this throws(ActionError) in
                try await this.context.service(.clipboard).write(.text(app.path))
            },
            action("copyName", RowWords.copyName, "doc.on.doc", failure: RowWords.notCopied) { this throws(ActionError) in try await this.context.service(.clipboard).write(.text(app.info.name)) },
            // 访达里打开包里的 Contents，窗口就停在包内。
            action("contents", RowWords.contents, "folder", failure: RowWords.notOpened) { this throws(ActionError) in try await this.showContents(app.path) },
        ]
        if listsInfo, (try? context.service(.fileWork)) != nil {
            actions.append(action("info", RowWords.info, "info.circle", key: KeyCombo(34, .command), failure: RowWords.notOpened) { this throws(ActionError) in try await this.context.service(.fileWork).showInfo(url) })
        }
        actions.append(action("alias", RowWords.setAlias, "tag") { this throws(ActionError) in try this.context.service(.reveal).reveal(AppsReveal.target(app: app.path)) })
        if isRunning, app.info.bundleID != "com.apple.finder", app.info.bundleID == nil || app.info.bundleID != ownID {
            var hide = action("hide", RowWords.hide, "eye.slash", failure: RowWords.notHidden) { this throws(ActionError) in
                if try !this.context.service(.appWorkspace).hide(app.real) { throw .failed(.file, tr("系统没有接受")) }
            }
            hide.startsGroup = true
            // ⇧⌘Q 是系统的「注销」，真机上确认收得到之前不设键。
            var quit = action("quit", RowWords.quit, "power", failure: RowWords.notQuit) { this throws(ActionError) in try this.quit(app, force: false) }
            var force = action("forceQuit", RowWords.forceQuit, "xmark", failure: RowWords.notQuit) { this throws(ActionError) in try this.quit(app, force: true) }
            quit.staysOpen = true; force.staysOpen = true
            force.isDestructive = true; force.confirmation = RowWords.losesChanges
            actions += [hide, quit, force]
        }
        var accessories: [SearchResult.Accessory] = [app.info.version.map { .text($0) }, match.alias.map { .tag($0) }].compactMap(\.self)
        if isRunning { accessories.append(.symbol("circlebadge.fill", name: RowWords.running)) }
        if pin != nil, !isStart { accessories.append(.symbol("pin.fill", name: RowWords.pinned)) }
        let lost = isStart ? RowWords.lost : RowWords.moved
        return SearchResult(id: app.path, title: app.info.name, icon: .file(url), subtitle: isStart ? nil : app.place, origin: RowWords.origin, level: match.level,
                            accessories: accessories, actions: actions, dragFile: url,
                            verify: { [weak self] in if let self { await check(app, lost) } else { lost } }, isGuess: match.isGuess, pinnedAt: pin?.pinnedAt)
    }
    private func pin(_ app: InstalledApp, as pin: PinnedApp?) -> SearchResult.Action {
        if let pin { return .init(id: "unpin", title: RowWords.unpin, symbol: "pin.slash", staysOpen: true, effect: .run { [weak self] () throws(ActionError) in try self?.changePins { $0.removeAll { $0.path == pin.path && $0.bundleID == pin.bundleID } } }) }
        // 满了的写在底栏：`.run` 没做成会弹窗。
        if settings.pins.count >= AppsSettings.pinLimit { return .init(id: "pin", title: RowWords.pin, symbol: "pin", effect: .change { SearchOutcome(text: tr("先取消固定一个"), keepsRow: true) }, progressTitle: RowWords.pinning) }
        return .init(id: "pin", title: RowWords.pin, symbol: "pin", failureTitle: RowWords.notPinned, staysOpen: true, effect: .run { [weak self] () throws(ActionError) in
            try self?.changePins { pins in if !pins.contains(where: { $0.matches(app) }) { pins.append(PinnedApp(path: app.path, name: app.info.name, bundleID: app.info.bundleID)) } }
        })
    }
    /// 与应用列表无关，不重读目录。正显示着的跟着换。
    private func changePins(_ change: (inout [PinnedApp]) -> Void) throws(ActionError) {
        let preferences = try context.service(.preferences)
        var new = AppsSettings.load(preferences)
        change(&new.pins)
        try preferences.save(new)
        settings = new
        publish(isFinal: reading == nil)
    }
    private func action(_ id: String, _ title: String, _ symbol: String, key: KeyCombo? = nil, failure: String? = nil,
                        _ run: @escaping @MainActor @Sendable (AppsComponent) async throws(ActionError) -> Void) -> SearchResult.Action {
        SearchResult.Action(id: id, title: title, symbol: symbol, key: key, failureTitle: failure, effect: .run { [weak self] () throws(ActionError) in
            guard let self else { throw .stale }
            try await run(self)
        })
    }
    private func showContents(_ path: String) async throws(ActionError) {
        let disk = try context.service(.appFolders)
        guard let inside = try await owner.run(tr("读包内容"), work: { disk.contents(path) }, commit: { $0 }) else { throw .failed(.file, tr("应用里没有可显示的内容")) }
        try context.service(.files).reveal([URL(filePath: inside)])
    }
    /// 系统接受请求不等于它退了：另外盯着，真的不在运行了才把圆点撤掉。
    private func quit(_ app: InstalledApp, force: Bool) throws(ActionError) {
        let workspace = try context.service(.appWorkspace)
        if !workspace.quit(app.real, force: force), workspace.runningApps().contains(app.real) { throw .failed(.file, tr("系统没有接受")) }
        let id = UUID()
        watches[id] = Task {
            defer { watches[id] = nil }
            for _ in 0..<quitChecks {
                guard !Task.isCancelled, owner.isActive else { return }
                if !workspace.runningApps().contains(app.real) { return publish(isFinal: reading == nil) }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
    /// 执行、预览、拖出之前再看一眼：还在原处、还是原来那个应用。不对就停，绝不换成同名的另一份（APP-04）。
    private func check(_ app: InstalledApp, _ lost: String) async -> String? {
        do throws(ActionError) {
            let disk = try context.service(.appFolders)
            let info = try await owner.run(tr("核对应用"), work: { disk.read(app.path) }, commit: { $0 })
            if let info, info.bundleID == app.info.bundleID { return nil }
        } catch { return tr("现在核对不了") }
        // 面板自己把这一行变灰；下一次查询不再列它。
        catalog?.apps.removeAll { $0.path == app.path }
        checked = nil
        return lost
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
    /// 与应用列表无关，不重读目录。
    private func changeOpens(_ change: (inout OpenCounts) -> Void) {
        let wasEmpty = settings.opens.isEmpty
        guard let new = (try? context.service(.preferences))?.editOpens(of: AppsSettings.self, change) else { return }
        settings = new
        // 设置页开着时，「清除」能不能按要跟着变。
        if new.opens.isEmpty != wasEmpty { try? context.service(.handoff).changes.send() }
    }

    @discardableResult private func startReading(for session: UUID?) -> Task<ActionError?, Never> {
        let previous = last, folders = settings.folders, old = session == nil ? nil : catalog
        previous?.cancel()
        round += 1
        let task = Task { [weak self, owner, context, round] () -> ActionError? in
            _ = await previous?.value
            do throws(ActionError) {
                let disk = try context.service(.appFolders)
                try await owner.run(tr("读应用列表"), work: { try AppCatalog.read(adding: folders, from: disk, reusing: old) }) { self?.accept($0) }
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

/// 每一行都要写的字。空着时列出全部应用，只取一次。
private enum RowWords {
    static let origin = tr("应用"), running = tr("正在运行"), pinned = tr("已固定"), lost = tr("不在了"), moved = tr("应用不在原处了")
    static let open = tr("打开"), notOpened = tr("没有打开"), reveal = tr("在访达中显示"), contents = tr("显示包内容"), info = tr("显示简介"), setAlias = tr("设置别名…")
    static let copyPath = tr("复制路径"), copyName = tr("复制名称"), notCopied = tr("没有复制")
    static let hide = tr("隐藏"), notHidden = tr("没有隐藏"), quit = tr("退出"), forceQuit = tr("强制退出…"), notQuit = tr("没有退出"), losesChanges = tr("没保存的内容会丢失。")
    static let pin = tr(key: .init("pin.add", defaultValue: "固定", comment: "动作：把这个文件、文件夹或应用固定在搜索面板里"))
    static let unpin = tr("取消固定"), pinning = tr("正在固定"), notPinned = tr("没有固定")
}
