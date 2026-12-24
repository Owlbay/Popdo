import Contracts
import Foundation
import Observation
import SearchCommon

/// 「目录」一组的读写。目录清单在偏好里，改完发一次 `search.files.sync`；数量与状态来自活着的实例，没有实例时只读一眼索引库。
@MainActor @Observable final class FoldersModel {
    /// 正在填的「添加目录」面板。
    struct Draft {
        var folder: Folder?
        var excludes: [ExcludeRule]
    }
    struct Folder: Sendable, Equatable { var title: String, path: String, volume: String, relative: String }

    private(set) var rows: [RootStatus] = []
    /// 组件在运行，刷新、重建这些才有用。
    private(set) var isLive = false
    var draft: Draft?

    private let context: SettingsContext, volumes: any Volumes
    @ObservationIgnored private var settings = FilesSettings()
    @ObservationIgnored private var watching: Subscription?
    @ObservationIgnored private var following: (index: any FileIndex, token: Subscription)?
    /// 没有实例时的数量，开着页面只读一次。
    @ObservationIgnored private var summary: [UUID: RootFacts]?
    @ObservationIgnored private(set) var work: Task<Void, Never>?

    init(context: SettingsContext, volumes: any Volumes = SystemVolumes()) {
        self.context = context; self.volumes = volumes
        load()
    }
    /// 只在页面看得见时订阅。
    func start() {
        watching = context.changes.observe { [weak self] in self?.load(); self?.open() }
        summary = nil
        load()
        open()
        // 移走又移回、权限给回来，都没有通知：打开页面时再看一次。
        if isLive, rows.contains(where: { [.missing, .denied].contains($0.display) }) { perform("search.files.sync") }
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
            return RootStatus(id: root.id, title: root.title, symbol: root.symbol, path: root.path, display: root.isPaused ? .paused : .current, count: facts?.count ?? 0,
                              bytes: facts?.bytes ?? 0, checkedAt: facts?.checkedAt)
        }
        if rows != self.rows { self.rows = rows }
        if isLive != (index != nil) { isLive = index != nil }
    }

    // MARK: 添加

    func add() { if draft == nil { draft = Draft(excludes: settings.excludes) } }
    func choose() { pick { [weak self] in self?.draft?.folder = $0 } }
    func commit() {
        guard let draft, let folder = draft.folder else { return }
        self.draft = nil
        change { settings in
            settings.excludes = draft.excludes
            // 已经有了的不再加一条。
            if settings.roots.contains(where: { self.isSame($0, folder) }) { return }
            settings.roots.append(RootRecord(title: folder.title, path: folder.path, volume: folder.volume, relative: folder.relative))
        }
    }

    /// 添加后只改过大小写的，偏好里还是旧写法，凭它现在的位置认。
    private func isSame(_ root: RootRecord, _ folder: Folder) -> Bool {
        root.volume == folder.volume && (root.relative == folder.relative || rows.contains { $0.id == root.id && $0.path == folder.path })
    }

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
        let scope = row.display == .newer && rows.count > 1 ? "\(rows.count) 个目录" : row.display == .newer || row.count == 0 ? "这个目录" : "\(row.count.formatted()) 项"
        ask("重建「\(row.title)」的索引？", "重新扫描\(scope == "这个目录" ? "" : " ")\(scope)，期间结果可能不全。", Question.Button(id: "ok", title: "重建", role: .primary)) { [weak self] in
            self?.perform("search.files.rebuild", .text(row.id.uuidString))
        }
    }
    func remove(_ row: RootStatus) {
        var text = "删除它的索引，文件不受影响。"
        if let own = settings.roots.first(where: { $0.id == row.id }) {
            let inner = settings.roots.filter { $0.id != own.id && $0.volume == own.volume && Relative.parts($0.relative, below: own.relative) != nil }
            if !inner.isEmpty { text += inner.map { "「\($0.title)」" }.joined() + "单独添加过，继续保留。" }
        }
        ask("移除「\(row.title)」？", text, Question.Button(id: "ok", title: "移除", role: .destructive)) { [weak self] in
            self?.change { $0.roots.removeAll { $0.id == row.id } }
        }
    }
    func reveal(_ row: RootStatus) { if let path = row.path { try? context.service(.files).reveal([URL(filePath: path)]) } }

    // MARK: 写与问

    private func change(_ edit: (inout FilesSettings) -> Void) {
        do throws(ActionError) { settings = try FilesSettings.edit(context.preferences, edit) } catch { return tell("没有保存") }
        load()
        perform("search.files.sync")
    }
    /// 组件关着时动作发不出去：清单已经存好，下次开启会照它对账。
    private func perform(_ action: ActionID, _ input: Content = .empty) {
        work = Task { [context] in _ = try? await context.perform(action, input: input) }
    }
    private func ask(_ title: String, _ detail: String, _ button: Question.Button, _ then: @escaping @MainActor () -> Void) {
        work = Task { [context] in
            if await context.prompts.ask(Question(title: title, detail: detail, buttons: [.init(id: "cancel", title: "取消", role: .cancel), button])).button == button.id { then() }
        }
    }
    private func tell(_ title: String) {
        work = Task { [context] in _ = await context.prompts.ask(Question(title: title, buttons: [.init(id: "close", title: "关闭", role: .cancel)])) }
    }
    private func pick(_ then: @escaping @MainActor (Folder) -> Void) {
        work = Task { [context, volumes, weak self] in
            guard let file = try? await context.service(.files).pick(FilePick(kind: .folder)) else { return }
            if let folder = await Self.locate(file.url.path, volumes) { then(folder) } else { self?.tell("这个目录读不了") }
        }
    }
    @concurrent private nonisolated static func locate(_ path: String, _ volumes: any Volumes) async -> Folder? {
        guard let (volume, relative) = volumes.locate(path) else { return nil }
        let real = volume.path(of: relative)
        let title = relative.isEmpty ? (try? URL(filePath: real).resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? volume.path : (real as NSString).lastPathComponent
        return Folder(title: title, path: real, volume: volume.key, relative: relative)
    }
}
