import AppKit
import Contracts
import Darwin
import Foundation
import Observation
import SearchCommon
import Words

/// 「添加目录」菜单里有哪些现成的位置，从这里问。可能停住不答，只在各自的线程上调用。
protocol PlacesDisk: Sendable {
    /// 跟着链接到底是不是文件夹。
    func leadsToFolder(_ path: String) -> Bool
    /// 只列一层的名称，不看每一项的属性；列不出是 nil。
    func names(in folder: String) -> [String]?
    /// 已连接的磁盘各挂在哪里，不含启动磁盘。
    func volumes() -> [String]
}

struct SystemPlacesDisk: PlacesDisk {
    func leadsToFolder(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
    func names(in folder: String) -> [String]? { try? FileManager.default.contentsOfDirectory(atPath: folder) }
    func volumes() -> [String] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []).map(\.path).filter { $0.hasPrefix("/Volumes/") }
    }
}

/// 「目录」一组的读写。目录清单在偏好里，改完发一次 `search.files.sync`；数量与状态来自活着的实例，没有实例时只读一眼索引库。
@MainActor @Observable final class FoldersModel {
    /// 正在填的「添加目录」面板。
    struct Draft {
        var folder: RootRecord?
        /// 从菜单里选的是哪一个现成的位置；从选文件夹的窗口选的是 nil。
        var place: String?
        var excludes: [ExcludeRule]
        /// 哪一张面板。
        let id = UUID()
        /// 最后一次选的是哪一回。认目录是异步的，对不上的晚到了就丢掉。
        var latest: UUID?
    }

    private(set) var rows: [RootStatus] = []
    /// 组件在运行，刷新、重建这些才有用。
    private(set) var isLive = false
    /// 有个人文件夹以外的目录，能恢复默认。
    private(set) var isRestorable = false
    var draft: Draft?
    /// 现成的位置。打开「添加目录」时才问，没答的先空着。
    private var places = ReadyPlaces()
    /// 问了还没答的。停住的那一问不再另开线程。
    @ObservationIgnored private var asking: Set<String> = []

    private let context: SettingsContext, volumes: any Volumes, disk: any PlacesDisk, openSettings: (URL) -> Bool
    @ObservationIgnored private var settings = FilesSettings()
    @ObservationIgnored private var watching: Subscription?
    @ObservationIgnored private var following: (index: any FileIndex, token: Subscription)?
    /// 没有实例时的数量，开着页面只读一次。
    @ObservationIgnored private var summary: [UUID: RootFacts]?
    @ObservationIgnored private(set) var work: Task<Void, Never>?
    /// 个人文件夹认出来的样子。还没认、认不出时是 nil，先照路径比。
    @ObservationIgnored private var home: RootRecord?
    /// 手上那次「恢复默认」走到哪。没走完不另开一次。
    private enum Restoring: Equatable { case looking(UUID), asking }
    @ObservationIgnored private var restoring: Restoring?

    init(context: SettingsContext, volumes: any Volumes = SystemVolumes(), disk: any PlacesDisk = SystemPlacesDisk(), openSettings: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.context = context; self.volumes = volumes; self.disk = disk; self.openSettings = openSettings
        load()
    }
    /// 只在页面看得见时订阅。
    func start() {
        watching = context.changes.observe { [weak self] in self?.load(); self?.open() }
        summary = nil
        load()
        open()
        review()
        Task { [weak self, volumes] in
            guard let home = await RootRecord.locate(ReadyPlaces.home, volumes), let self else { return }
            self.home = home
            judge()
        }
    }
    /// 移走又移回、权限给回来，都没有通知，接上磁盘的通知也可能漏掉：打开页面、从别的应用回来时再看一次。
    func review() {
        if watching != nil, isLive, rows.contains(where: { $0.display.hidesResults || $0.display == .unreadable }) { perform("search.files.sync") }
    }
    /// 还在认个人文件夹的那次「恢复默认」作废。已经问出来的照答的做。
    func stop() {
        watching = nil; following = nil; summary = nil
        if case .looking = restoring { restoring = nil }
    }
    /// 从搜索面板的「添加目录…」跳过来的。
    private func open() { if context.takeArgument() == FilesReveal.add { add() } }

    private func load() {
        settings = .load(context.preferences)
        let index = (context.liveInstance() as? any FileIndexHolder)?.fileIndex
        if let index, watching != nil, following?.index !== index { following = (index, index.changes.observe { [weak self] in self?.load() }) }
        if index == nil { following = nil; if summary == nil { summary = IndexSummary.read(in: context.folder(.cache)) } } else { summary = nil }
        let known = Dictionary(index?.roots.map { ($0.id, $0) } ?? [], uniquingKeysWith: { first, _ in first })
        let rows = settings.roots.map { root -> RootStatus in
            if let status = known[root.id] { return status }
            let facts = summary?[root.id]
            return RootStatus(id: root.id, title: root.shownTitle, symbol: root.symbol, path: root.path, display: root.isPaused ? .paused : .current, count: facts?.count ?? 0,
                              bytes: facts?.bytes ?? 0, checkedAt: facts?.checkedAt)
        }
        if rows != self.rows { self.rows = rows }
        if isLive != (index != nil) { isLive = index != nil }
        judge()
    }

    // MARK: 添加

    /// 内置规则没有全关掉。
    var skipsCaches: Bool { settings.offCacheGroups.count < CacheRule.Group.allCases.count }
    func add() {
        guard draft == nil else { return }
        draft = Draft(excludes: settings.excludes)
        places = ReadyPlaces()
        ask("cloud", { $0.leadsToFolder(FolderNames.cloud) }) { $0.places.hasCloud = $1 }
        ask("drives", { $0.names(in: ReadyPlaces.cloudStorage) }) { $0.places.setCloudDrives($1) }
        ask("volumes", { $0.volumes() }) { $0.places.volumes = $1 }
    }
    /// 菜单里列的位置，加过的不列。
    var choices: [String] {
        let added = Set(rows.compactMap(\.path))
        return places.paths.filter { !added.contains($0) }
    }
    /// 从选文件夹的窗口选。窗口里没选，之前从菜单点的那个照样算数。
    func choose() {
        guard let panel = draft?.id else { return }
        work = Task { [context, weak self] in
            guard let file = try? await context.service(.files).pick(FilePick(kind: .folder)), self?.draft?.id == panel else { return }
            await self?.take(file.url.path)
        }
    }
    /// 从菜单里选一个现成的位置。
    func choose(_ place: String) {
        work = Task { [weak self, token = begin(place)] in await self?.finish(token, place, place: place) }
    }
    private func take(_ path: String) async { await finish(begin(nil), path, place: nil) }
    /// 认出来以前：菜单上显示刚选的（窗口里选的不在菜单里，先空着），「添加并扫描」不能点，免得写下的是上一个。
    private func begin(_ place: String?) -> UUID {
        let token = UUID()
        draft?.latest = token; draft?.folder = nil; draft?.place = place
        return token
    }
    private func finish(_ token: UUID, _ path: String, place: String?) async {
        var folder = await RootRecord.locate(path, volumes)
        // 面板关了，或者又选了别的。
        guard draft?.latest == token else { return }
        // 与选目录卡加的存同样的名称：个人文件夹里的不能写成用户名，盘照盘名。
        if let place, place == ReadyPlaces.home || place.hasPrefix(ReadyPlaces.home + "/") { folder?.title = FolderNames.savedTitle(of: place) }
        draft?.folder = folder
        if folder == nil { draft?.place = nil; tell(tr("这个目录读不了")) }
    }
    /// 一处一条线程：不答复的不挡别的，也不占主线程。
    private func ask<T: Sendable>(_ key: String, _ work: @escaping @Sendable (any PlacesDisk) -> T, _ take: @escaping @MainActor (FoldersModel, T) -> Void) {
        guard asking.insert(key).inserted else { return }
        let thread = Thread { [disk, weak self] in
            // 上级也可能还在云端：这条线程上碰到要下载的一律报错，不去下载。
            setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
            let found = work(disk)
            Task { @MainActor [weak self] in
                guard let self else { return }
                asking.remove(key)
                take(self, found)
            }
        }
        thread.name = "添加目录看磁盘"; thread.qualityOfService = .userInitiated   // 不译：内部
        thread.start()
    }
    func commit() {
        guard let draft, let folder = draft.folder else { return }
        self.draft = nil
        change { settings in
            settings.excludes = draft.excludes
            // 已经有了的不再加一条。
            if settings.roots.contains(where: { self.isSame($0, folder) }) { return }
            settings.roots.append(folder)
        }
    }

    private func isSame(_ root: RootRecord, _ folder: RootRecord) -> Bool { root.isSame(as: folder, at: rows.first { $0.id == root.id }?.path) }

    // MARK: 一行的动作

    /// 换到别处，编号不变：同一个目录只是移走了的话，索引照文件号整棵领回来。
    func relink(_ id: UUID) {
        pick { [weak self] folder in
            guard let self else { return }
            change { settings in
                guard let index = settings.roots.firstIndex(where: { $0.id == id }) else { return }
                if settings.roots.contains(where: { $0.id != id && self.isSame($0, folder) }) { settings.roots.remove(at: index); return }
                settings.roots[index].title = folder.title; settings.roots[index].path = folder.path
                settings.roots[index].volume = folder.volume; settings.roots[index].relative = folder.relative
            }
        }
    }
    func setPaused(_ id: UUID, _ isPaused: Bool) {
        change { settings in if let index = settings.roots.firstIndex(where: { $0.id == id }) { settings.roots[index].isPaused = isPaused } }
    }
    func refresh(_ id: UUID) { perform("search.files.refresh", .text(id.uuidString)) }
    func rebuild(_ row: RootStatus) {
        // 新版本写的库读不出数量，而且分不出单个目录，重建的是全部。
        let detail = row.display == .newer && rows.count > 1 ? tr("重新扫描 \(rows.count) 个目录，期间结果可能不全。")
            : row.display == .newer || row.count == 0 ? tr("重新扫描这个目录，期间结果可能不全。") : tr("重新扫描 \(row.count) 项，期间结果可能不全。")
        ask(tr("重建「\(row.title)」的索引？"), detail, Question.Button(id: "ok", title: tr("重建"), role: .primary)) { [weak self] in
            self?.perform("search.files.rebuild", .text(row.id.uuidString))
        }
    }
    func remove(_ row: RootStatus) {
        var text = tr("删除它的索引，文件不受影响。")
        if let own = settings.roots.first(where: { $0.id == row.id }) {
            let inner = settings.roots.filter { $0.id != own.id && $0.volume == own.volume && Relative.parts($0.relative, below: own.relative) != nil }
            if !inner.isEmpty { text = tr("删除它的索引，文件不受影响。\(QuotedNames.text(inner.map(\.shownTitle)))单独添加过，继续保留。") }
        }
        ask(tr("移除「\(row.title)」？"), text, Question.Button(id: "ok", title: tr("移除"), role: .destructive)) { [weak self] in
            self?.change { $0.roots.removeAll { $0.id == row.id } }
        }
    }
    func reveal(_ row: RootStatus) { if let path = row.path { try? context.service(.files).reveal([URL(filePath: path)]) } }

    func reveal(_ folders: [RootStatus.Unreadable.Folder]) { try? context.service(.files).reveal(folders.map { URL(filePath: $0.path) }) }
    /// 系统设置的「文件与文件夹」；打不开就退到「隐私与安全性」。
    func allow() {
        let page = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        for address in [page + "?Privacy_FilesAndFolders", page] where openSettings(URL(string: address)!) { return }
    }

    // MARK: 恢复默认

    private func judge() {
        let isRestorable = settings.roots.contains { !isHome($0) }
        if isRestorable != self.isRestorable { self.isRestorable = isRestorable }
    }
    private func isHome(_ root: RootRecord) -> Bool { home.map { isSame(root, $0) } ?? (root.path == ReadyPlaces.home) }
    /// 只留整个个人文件夹。先认出它，再问，答应了一次写完。
    func restore() {
        guard restoring == nil else { return }
        let token = UUID()
        restoring = .looking(token)
        work = Task { [volumes] in
            let found = await RootRecord.locate(ReadyPlaces.home, volumes)
            // 等的时候页面关了，就当没点过。
            guard restoring == .looking(token) else { return }
            guard var home = found else { restoring = nil; return tell(tr("这个目录读不了")) }
            home.title = FolderNames.savedTitle(of: ReadyPlaces.home)
            self.home = home
            load()
            let others = settings.roots.filter { !isHome($0) }
            guard !others.isEmpty else { restoring = nil; return }
            restoring = .asking
            let detail = FolderText.restoring(others.map(\.shownTitle), hasHome: others.count < settings.roots.count)
            let answer = await context.prompts.ask(Question(title: tr("目录恢复默认？"), detail: detail, buttons: [.init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "ok", title: tr("恢复默认"), role: .destructive)]))
            restoring = nil
            if answer.button == "ok" { keepOnly(home, dropping: others) }
        }
    }
    /// - Parameter others: 问的时候说过要去掉的。之后才加的、改到别处的没说过，留着。
    private func keepOnly(_ home: RootRecord, dropping others: [RootRecord]) {
        change { settings in
            settings.roots.removeAll { root in others.contains { $0.id == root.id && $0.volume == root.volume && $0.relative == root.relative } }
            if let index = settings.roots.firstIndex(where: { self.isSame($0, home) }) { settings.roots[index].isPaused = false } else { settings.roots.append(home) }
        }
    }

    // MARK: 写与问

    private func change(_ edit: (inout FilesSettings) -> Void) {
        do throws(ActionError) { settings = try FilesSettings.edit(context.preferences, edit) } catch { return tell(tr("没有保存")) }
        load()
        perform("search.files.sync")
    }
    /// 组件关着时动作发不出去：清单已经存好，下次开启会照它对账。
    private func perform(_ action: ActionID, _ input: Content = .empty) {
        work = Task { [context] in _ = try? await context.perform(action, input: input) }
    }
    private func ask(_ title: String, _ detail: String, _ button: Question.Button, _ then: @escaping @MainActor () -> Void) {
        work = Task { [context] in
            if await context.prompts.ask(Question(title: title, detail: detail, buttons: [.init(id: "cancel", title: tr("取消"), role: .cancel), button])).button == button.id { then() }
        }
    }
    private func tell(_ title: String) {
        work = Task { [context] in _ = await context.prompts.ask(Question(title: title, buttons: [.init(id: "close", title: tr("关闭"), role: .cancel)])) }
    }
    private func pick(_ then: @escaping @MainActor (RootRecord) -> Void) {
        work = Task { [context, volumes, weak self] in
            guard let file = try? await context.service(.files).pick(FilePick(kind: .folder)) else { return }
            if let folder = await RootRecord.locate(file.url.path, volumes) { then(folder) } else { self?.tell(tr("这个目录读不了")) }
        }
    }
}
