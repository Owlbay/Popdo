import AppKit
import Contracts
import Foundation
import Observation
import SearchCommon
import Words

/// 「目录」一组的读写。目录清单在偏好里，改完发一次 `search.files.sync`；数量与状态来自活着的实例，没有实例时只读一眼索引库。
@MainActor @Observable final class FoldersModel {
    /// 正在填的「添加目录」面板。
    struct Draft {
        var folder: RootRecord?
        var excludes: [ExcludeRule]
    }

    private(set) var rows: [RootStatus] = []
    /// 组件在运行，刷新、重建这些才有用。
    private(set) var isLive = false
    var draft: Draft?

    private let context: SettingsContext, volumes: any Volumes, openSettings: (URL) -> Bool
    @ObservationIgnored private var settings = FilesSettings()
    @ObservationIgnored private var watching: Subscription?
    @ObservationIgnored private var following: (index: any FileIndex, token: Subscription)?
    /// 没有实例时的数量，开着页面只读一次。
    @ObservationIgnored private var summary: [UUID: RootFacts]?
    @ObservationIgnored private(set) var work: Task<Void, Never>?

    init(context: SettingsContext, volumes: any Volumes = SystemVolumes(), openSettings: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.context = context; self.volumes = volumes; self.openSettings = openSettings
        load()
    }
    /// 只在页面看得见时订阅。
    func start() {
        watching = context.changes.observe { [weak self] in self?.load(); self?.open() }
        summary = nil
        load()
        open()
        review()
    }
    /// 移走又移回、权限给回来，都没有通知，接上磁盘的通知也可能漏掉：打开页面、从别的应用回来时再看一次。
    func review() {
        if watching != nil, isLive, rows.contains(where: { $0.display.hidesResults || $0.display == .unreadable }) { perform("search.files.sync") }
    }
    func stop() { watching = nil; following = nil; summary = nil }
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
    }

    // MARK: 添加

    /// 内置规则没有全关掉。
    var skipsCaches: Bool { settings.offCacheGroups.count < CacheRule.Group.allCases.count }
    func add() { if draft == nil { draft = Draft(excludes: settings.excludes) } }
    func choose() { pick { [weak self] in self?.draft?.folder = $0 } }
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
