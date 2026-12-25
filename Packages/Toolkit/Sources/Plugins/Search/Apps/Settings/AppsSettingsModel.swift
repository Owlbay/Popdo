import Contracts
import Foundation
import Observation
import SearchCommon

/// 应用设置区与它的两扇面板。组件关着时照样能用，所以自己读目录，不借组件的实例。
@MainActor @Observable final class AppsSettingsModel {
    enum Sheet: String, Identifiable { case folders, aliases; var id: Self { self } }
    /// 别名面板里的一行。还没填别名的只在面板里，不存。
    struct AliasRow: Identifiable, Equatable {
        enum State { case here, /* 在原处，但不在任何应用文件夹里，搜不到 */ outside, moved }
        var id: String { path }
        var path, name: String
        var bundleID: String?
        /// 输入框里的字。
        var text: String
        var place: String?
        var state = State.here
    }
    struct FolderRow: Identifiable, Equatable {
        var id, title: String
        var isFixed: Bool
        /// nil：还没数完。
        var count: Int?
    }

    private(set) var settings = AppsSettings()
    var sheet: Sheet?
    var rows: [AliasRow] = []
    private(set) var folders: [FolderRow] = []
    /// 光标所在或刚添加的那一行。
    var focus: String?

    @ObservationIgnored private let context: SettingsContext
    @ObservationIgnored private var watching: Subscription?
    @ObservationIgnored private var work: [UUID: Task<Void, Never>] = [:]
    init(context: SettingsContext) { self.context = context }

    // MARK: 页面

    func start() {
        guard watching == nil else { return }
        watching = context.changes.observe { [weak self] in self?.refreshPage() }
        refreshPage()
    }
    /// 页面看不见了：退订，停下在数的、在选的。
    func stop() { watching = nil; work.values.forEach { $0.cancel() }; work = [:] }
    private func refreshPage() {
        settings = .load(context.preferences)
        guard let argument = context.takeArgument(), argument.hasPrefix(AppsReveal.aliases) else { return }
        openAliases()
        if argument.count > AppsReveal.aliases.count + 1 { add(String(argument.dropFirst(AppsReveal.aliases.count + 1))) }
    }
    private func run(_ body: @escaping @MainActor () async -> Void) {
        let id = UUID()
        work[id] = Task { await body(); work[id] = nil }
    }
    /// 先读最新的，改一个字段，当场存，再让活着的实例重读。
    private func change(_ edit: (inout AppsSettings) -> Void) {
        let old = AppsSettings.load(context.preferences)
        var new = old
        edit(&new)
        if new != old { do throws(ActionError) { try context.preferences.save(new) } catch { return explain("没有保存", error) } }
        settings = new
        (context.liveInstance() as? AppsComponent)?.reload()
    }
    var putsFrequentFirst: Bool { get { settings.opens.isOn } set { change { $0.opens.isOn = newValue } } }
    func clearOpens() { change { $0.opens.clear() } }
    private func pick(_ kind: FilePick.Kind, _ use: @escaping @MainActor (String) -> Void) {
        run { [self] in
            do throws(ActionError) {
                let file = try await context.service(.files).pick(FilePick(kind: kind))
                if !Task.isCancelled { use(file.url.path) }
            } catch { explain("没有添加", error) }
        }
    }
    private func explain(_ title: String, _ error: ActionError) {
        if error == .cancelled { return }
        let detail: String? = if case .failed(_, let text) = error { text } else { nil }
        run { [context] in _ = await context.prompts.ask(Question(title: title, detail: detail, buttons: [.init(id: "close", title: "关闭", role: .cancel)])) }
    }
    private var disk: (any AppFolders)? { try? context.service(.appFolders) }

    // MARK: 应用文件夹

    func openFolders() { sheet = .folders; count() }
    private func count() {
        guard let disk else { return }
        let all = AppFolder.all(adding: settings.folders, disk: disk), old = Dictionary(folders.map { ($0.id, $0.count) }, uniquingKeysWith: { first, _ in first })
        folders = all.map { FolderRow(id: $0.id, title: $0.title, isFixed: $0.isFixed, count: old[$0.id] ?? nil) }
        run { [self] in
            for folder in all {
                let count = await Self.count(folder, disk)
                if Task.isCancelled { return }
                if let index = folders.firstIndex(where: { $0.id == folder.id }) { folders[index].count = count }
            }
        }
    }
    @concurrent private static func count(_ folder: AppFolder, _ disk: any AppFolders) async -> Int { folder.roots.reduce(0) { $0 + disk.list($1).count } }

    func addFolder() {
        pick(.folder) { [self] path in
            guard let disk, !AppFolder.all(adding: settings.folders, disk: disk).contains(where: { $0.roots.contains(path) }) else { return }
            change { $0.folders.append(path) }
            count()
        }
    }
    func removeFolder(_ id: String) {
        change { $0.folders.removeAll { $0 == id } }
        folders.removeAll { $0.id == id }
    }
    func refresh() {
        (context.liveInstance() as? AppsComponent)?.refresh()
        count()
    }

    // MARK: 别名

    func openAliases() {
        if sheet == .aliases { return }
        focus = nil
        rows = settings.aliases.map { AliasRow(path: $0.path, name: $0.name, bundleID: $0.bundleID, text: $0.alias, place: " ") }
        sheet = .aliases
        for row in rows { check(row.path) }
    }
    /// 看一眼这一行的应用还在不在，只读这一个包；它不在应用文件夹里时才列目录。
    private func check(_ path: String) {
        guard let disk else { return }
        let folders = settings.folders
        run { [self] in
            let (info, place) = await Self.look(path, folders, disk)
            guard !Task.isCancelled, let index = rows.firstIndex(where: { $0.path == path }) else { return }
            rows[index].place = place
            guard let info, rows[index].bundleID == nil || rows[index].bundleID == info.bundleID else { rows[index].state = .moved; return }
            rows[index].name = info.name; rows[index].bundleID = info.bundleID
            rows[index].state = place == nil ? .outside : .here
        }
    }
    @concurrent private static func look(_ path: String, _ folders: [String], _ disk: any AppFolders) async -> (AppInfo?, String?) {
        func place(_ path: String) -> String? { AppFolder.all(adding: folders, disk: disk).lazy.compactMap { $0.place(of: path, disk: disk) }.first }
        let info = disk.read(path)
        if let place = place(path) { return (info, place) }
        // 记的是本体、应用文件夹里放的是它的链接：搜索照样按别名找得到，位置写链接那里。
        guard info != nil, disk.real(path) == path else { return (info, nil) }
        return (info, place(await listed(path, folders, disk)))
    }
    /// 这份应用在搜索里列的是哪条路径。`/Applications/Safari.app` 是链接，选到的可能是它的本体。不在任何应用文件夹里就是它自己。
    @concurrent private static func listed(_ path: String, _ folders: [String], _ disk: any AppFolders) async -> String {
        let real = disk.real(path)
        for root in AppFolder.all(adding: folders, disk: disk).flatMap(\.roots) {
            if let found = disk.list(root).first(where: { $0.real == real }) { return found.path }
        }
        return path
    }
    @concurrent private static func picked(_ path: String, _ folders: [String], _ disk: any AppFolders) async -> (String, AppInfo?) {
        let path = await listed(path, folders, disk)
        return (path, disk.read(path))
    }
    private func pickApp(_ use: @escaping @MainActor (String, AppInfo?) -> Void) {
        pick(.application) { [self] path in
            guard let disk else { return }
            let folders = settings.folders
            run {
                let (path, info) = await Self.picked(path, folders, disk)
                if !Task.isCancelled { use(path, info) }
            }
        }
    }
    /// 列表里同一份应用的那一行，按真实路径认。
    private func row(like path: String, except: String? = nil) -> AliasRow? {
        let rows = rows.filter { $0.path != except }
        guard let disk else { return rows.first { $0.path == path } }
        let real = disk.real(path)
        return rows.first { $0.path == path } ?? rows.first { disk.real($0.path) == real }
    }

    func addApp() { pickApp { [self] path, _ in add(path) } }
    /// 已经在列表里就把光标放过去，否则加一行空的。
    func add(_ path: String) {
        if let same = row(like: path) { return focus = same.path }
        rows.append(AliasRow(path: path, name: Self.name(path), text: "", place: " "))
        check(path)
        focus = path
    }
    private static func name(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

    /// 输入框失去焦点、按下回车或关闭面板时写。空的等于没有别名，这一行留到面板关掉。
    func commit(_ path: String) {
        guard let index = rows.firstIndex(where: { $0.path == path }) else { return }
        let row = rows[index], alias = String(row.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(AppsSettings.aliasLimit))
        rows[index].text = alias
        if alias == settings.aliases.first(where: { $0.path == path })?.alias ?? "" { return }
        change { settings in
            let old = settings.aliases.firstIndex { $0.path == path }
            if alias.isEmpty { if let old { settings.aliases.remove(at: old) }; return }
            let record = AliasRecord(alias: alias, path: path, name: row.name, bundleID: row.bundleID)
            if let old { settings.aliases[old] = record } else { settings.aliases.append(record) }
        }
    }
    func remove(_ path: String) {
        rows.removeAll { $0.path == path }
        if focus == path { focus = nil }
        change { $0.aliases.removeAll { $0.path == path } }
    }
    /// 换一个应用接着用这个别名；原处换成了别的应用时，选的可以还是这条路径。选中的已经在另一行就不动，免得盖掉它的别名。
    func relink(_ path: String) {
        pickApp { [self] new, info in
            if let same = row(like: new, except: path) { return focus = same.path }
            guard let info, let index = rows.firstIndex(where: { $0.path == path }) else { return }
            commit(path)
            rows[index].path = new; rows[index].name = info.name; rows[index].bundleID = info.bundleID; rows[index].state = .here
            change { settings in
                guard let old = settings.aliases.firstIndex(where: { $0.path == path }) else { return }
                settings.aliases[old].path = new; settings.aliases[old].name = info.name; settings.aliases[old].bundleID = info.bundleID
            }
            check(new)
        }
    }
    func closeAliases() {
        rows.map(\.path).forEach(commit)
        sheet = nil; focus = nil
    }

    /// 重复的别名照存，只说明一声（APP-02）。先看光标所在的那一行。
    var duplicate: String? {
        let live = rows.filter { $0.state != .moved && !Names.fold($0.text).isEmpty }
        func others(_ row: AliasRow) -> [AliasRow] { live.filter { $0.path != row.path && Names.fold($0.text) == Names.fold(row.text) } }
        let order = live.filter { $0.path == focus } + live
        guard let row = order.first(where: { !others($0).isEmpty }) else { return nil }
        let names = others(row).map { "「\($0.name)」" }
        return "\(names.joined())也用 \(row.text.trimmingCharacters(in: .whitespacesAndNewlines))，搜索时\(names.count == 1 ? "两个都会列出" : "都会列出")"
    }
}
