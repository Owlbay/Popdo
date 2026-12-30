import Contracts
import Foundation
import Observation
import SearchCommon
import Words

/// 文件组件的两块设置共用的读写。组件关着时照样能改，下次开启时生效。
@MainActor @Observable final class FilesSettingsModel {
    struct Terminal: Equatable { var url: URL, title: String }
    /// 别名表单里的一行。还没填别名的只在表单里，不存。
    struct AliasRow: Identifiable, Equatable {
        var id: String { place.id }
        var place: SavedPlace
        /// 输入框里的字。
        var text: String
        var state: AliasedFolder.State
    }

    private(set) var settings = FilesSettings()
    /// 「在终端打开」用的应用，nil 是系统「终端」。选的那个不在了也是 nil，偏好仍留着：它可能在没接上的磁盘里。
    private(set) var terminal: Terminal?
    /// 索引里记着的，内置规则各组略过了多少个文件夹。没有索引可读时是 nil。
    private var skipped: [CacheRule.Group: Int]?
    /// 目录全都看完了。没看完时的 0 个不是真的 0。
    private var isSettled = true
    private(set) var isChecking = false
    /// 核对被系统暂缓的原因。
    private(set) var deferral: DeferralReason?
    var showsAliases = false
    var rows: [AliasRow] = []
    /// 光标所在或刚添加的那一行。
    var focus: String?
    @ObservationIgnored private var aliasWork: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let context: SettingsContext
    @ObservationIgnored private var watching: Subscription?
    @ObservationIgnored private var following: (index: any FileIndex, token: Subscription)?
    @ObservationIgnored private(set) var work: Task<Void, Never>?
    /// 「恢复默认」问着的时候不另问一次。
    @ObservationIgnored private var isRestoring = false
    @ObservationIgnored private let lane = DiskLane()
    @ObservationIgnored private var looking: Task<Void, Never>?
    init(context: SettingsContext) { self.context = context; settings = .load(context.preferences); lookForTerminal() }

    /// 页面看得见时才订阅：面板上的「正文」、另一块设置改的都要跟上。
    func start() {
        watching = context.changes.observe { [weak self] in self?.load(); self?.follow() }
        load()
        follow()
        lookForTerminal()   // 上次打开页面之后，它可能删了，也可能回来了
    }
    func stop() { watching = nil; following = nil; aliasWork.values.forEach { $0.cancel() }; aliasWork = [:] }

    private func load() {
        let latest = FilesSettings.load(context.preferences)
        if latest != settings { accept(latest) }
    }
    private func accept(_ new: FilesSettings) {
        let old = settings
        settings = new
        if new.terminal != old.terminal { lookForTerminal() }
        if showsAliases, new.aliases != old.aliases { followAliases(from: old.aliases) }
    }

    var source: FilesSettings.Source {
        get { settings.source }
        set { change(reconciles: false) { $0.source = newValue } }
    }
    var hidesGenerated: Bool {
        get { settings.hidesGenerated }
        set { change(reconciles: false) { $0.hidesGenerated = newValue } }
    }
    var searchesContent: Bool {
        get { settings.source != .indexOnly && settings.searchesContent }
        set { change { $0.searchesContent = newValue } }
    }
    var excludes: [ExcludeRule] {
        get { settings.excludes }
        set { change { $0.excludes = newValue } }
    }
    var putsFrequentFirst: Bool { get { settings.opens.isOn } set { change(reconciles: false) { $0.opens.isOn = newValue } } }
    func clearOpens() { change(reconciles: false) { $0.opens.clear() } }
    /// - Parameter reconciles: 与索引有关，要它照新的对账。
    private func change(reconciles: Bool = true, _ edit: (inout FilesSettings) -> Void) {
        do throws(ActionError) { accept(try FilesSettings.edit(context.preferences, edit)) } catch {
            work = Task { [context] in _ = await context.prompts.ask(Question(title: tr("没有保存"), buttons: [.init(id: "close", title: tr("关闭"), role: .cancel)])) }
            return
        }
        // 没有实例时不为改一条规则去建：下次用到会照新的来。有目录却没有实例只会是组件关着。
        let live = context.liveInstance() as? FilesComponent
        if reconciles { live?.reload() } else { live?.reloadSearchSettings() }
    }

    // MARK: 恢复默认

    /// 「不查找」与默认的不同，次序不算。
    var isRestorable: Bool { Set(excludes) != Set(ExcludeRule.defaults) || !settings.offCacheGroups.isEmpty }
    /// 「不查找」回到默认：先问，答应了一次写完。别的偏好不动。
    func restore() {
        load()
        guard !isRestoring, isRestorable else { return }
        isRestoring = true
        let own = excludes.filter { !ExcludeRule.defaults.contains($0) }, lost = ExcludeRule.defaults.filter { !excludes.contains($0) }
        let detail = ExcludeText.restoring(removing: own.map(\.title), adding: lost.map(\.title), opensCaches: !settings.offCacheGroups.isEmpty)
        work = Task {
            let answer = await context.prompts.ask(Question(title: tr("「不查找」恢复默认？"), detail: detail, buttons: [.init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "ok", title: tr("恢复默认"), role: .destructive)]))
            isRestoring = false
            guard answer.button == "ok" else { return }
            change { settings in
                // 问的时候别处新加的没说过，留着。
                settings.excludes = ExcludeRule.defaults + settings.excludes.filter { !ExcludeRule.defaults.contains($0) && !own.contains($0) }
                settings.offCacheGroups = []
            }
        }
    }

    // MARK: 开发缓存

    func isOn(_ group: CacheRule.Group) -> Bool { !settings.offCacheGroups.contains(group) }
    func set(_ group: CacheRule.Group, _ isOn: Bool) {
        change { if isOn { $0.offCacheGroups.remove(group) } else { $0.offCacheGroups.insert(group) } }
    }
    /// 关掉的这一组里，有的名称用户自己的「不查找」也写着，所以照样不出现。
    func isStillBlocked(_ group: CacheRule.Group) -> Bool { !isOn(group) && CacheRuleText.isBlocked(group, by: settings.excludes) }

    /// 这一组略过了多少个文件夹，不知道、关掉的是 nil。
    func skipped(by group: CacheRule.Group) -> Int? { isOn(group) ? known(skipped.map { $0[group] ?? 0 }) : nil }
    /// 开着的各组合计，与面板里各行加起来一致：目录暂停时，刚关掉的那组还留在索引里。
    var skippedTotal: Int? { known(skipped.map { $0.reduce(0) { isOn($1.key) ? $0 + $1.value : $0 } }) }
    private func known(_ count: Int?) -> Int? { count == 0 && !isSettled ? nil : count }

    private func follow() {
        guard watching != nil, let index = (context.liveInstance() as? FilesComponent)?.fileIndex else { following = nil; return count(nil) }
        if following?.index !== index { following = (index, index.changes.observe { [weak self, weak index] in self?.count(index) }) }
        count(index)
    }
    private func count(_ index: (any FileIndex)?) {
        let states = index?.roots.map(\.display) ?? []
        let new = states.isEmpty ? nil : index?.skipped, isBusy = states.contains(.checking), isDone = states.allSatisfy { [.current, .unreadable].contains($0) }
        let reason = states.lazy.compactMap { if case .deferred(let reason) = $0 { reason } else { nil } }.first
        if new != skipped { skipped = new }
        if isDone != isSettled { isSettled = isDone }
        if isBusy != isChecking { isChecking = isBusy }
        if reason != deferral { deferral = reason }
    }

    // MARK: 别名

    var isAliasFull: Bool { rows.count >= FilesSettings.aliasLimit }
    func openAliases() {
        if showsAliases { return }
        focus = nil
        rows = settings.aliases.map { AliasRow(place: $0.place, text: $0.alias, state: .here($0.place.path)) }
        showsAliases = true
        rows.map(\.place).forEach(check)
    }
    func closeAliases() {
        rows.map(\.id).forEach(commit)
        showsAliases = false; focus = nil
    }
    /// 表单开着时，面板里也能改、清别名，给文件夹改名、移动：各行照新的来，否则「完成」会把旧的写回去。正在改的那一行留着用户打的字。
    private func followAliases(from old: [FolderAlias]) {
        let before = Dictionary(old.map { ($0.id, $0.alias) }, uniquingKeysWith: { first, _ in first }), now = settings.aliases
        var fresh = now.filter { alias in !rows.contains { $0.id == alias.id } }, moved: [SavedPlace] = []
        rows = rows.compactMap { row in
            let was = before[row.id], isEdited = FolderAlias.trimmed(row.text) != was ?? ""
            var new = now.first { $0.id == row.id }
            // 改名、移动只换位置，别名与先后都不变。
            if new == nil, let was, let index = fresh.firstIndex(where: { $0.alias == was }) { new = fresh.remove(at: index) }
            guard let new else { return was == nil || isEdited ? row : nil }
            var row = row
            if focus == row.id { focus = new.id }
            if row.place != new.place { row.place = new.place; row.state = .here(new.place.path); moved.append(new.place) }
            if !isEdited { row.text = new.alias }
            return row
        }
        rows += fresh.map { AliasRow(place: $0.place, text: $0.alias, state: .here($0.place.path)) }
        (moved + fresh.map(\.place)).forEach(check)
    }
    private func run(_ body: @escaping @MainActor () async -> Void) {
        let id = UUID()
        aliasWork[id] = Task { await body(); aliasWork[id] = nil }
    }
    /// 看一眼还在不在。迟迟不答复的先照存下的写。
    private func check(_ place: SavedPlace) {
        guard let disk = try? context.service(.fileDisk) else { return }
        let places = FilePlaces(settings, (context.liveInstance() as? FilesComponent)?.fileIndex?.roots)
        run { [self, lane] in
            guard let state = await lane.run("alias:\(place.id)", { AliasedFolder.state(place, in: places, disk) }), !Task.isCancelled, let index = rows.firstIndex(where: { $0.id == place.id }) else { return }
            rows[index].state = state
        }
    }
    /// 已经在表单里就把光标放过去，否则加一行空的。
    func addAliasFolder() {
        run { [self, lane] in
            do throws(ActionError) {
                let path = try await context.service(.files).pick(FilePick(kind: .folder)).url.path, disk = try context.service(.fileDisk)
                let spot = await lane.run(nil) { disk.spot(of: path) }
                if Task.isCancelled { return }
                guard let spot = spot ?? nil else { throw .failed(.file, tr("\(QuotedNames.text([(path as NSString).lastPathComponent]))读不了")) }
                let place = SavedPlace(spot, path: path)
                if !rows.contains(where: { $0.id == place.id }) { rows.append(AliasRow(place: place, text: "", state: .here(path))) }
                focus = place.id
            } catch {
                if error == .cancelled { return }
                let detail: String? = if case .failed(_, let text) = error { text } else { nil }
                _ = await context.prompts.ask(Question(title: tr("没有添加"), detail: detail, buttons: [.init(id: "close", title: tr("关闭"), role: .cancel)]))
            }
        }
    }
    /// 输入框失去焦点、按下回车或关闭表单时写。空的等于没有别名，这一行留到表单关掉；不能用的不存，原来的留着。
    func commit(_ id: String) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        let row = rows[index], alias = FolderAlias.trimmed(row.text)
        rows[index].text = alias
        if alias == settings.aliases.first(where: { $0.id == id })?.alias ?? "" || FolderAlias.problem(in: alias) != nil { return }
        change(reconciles: false) { settings in
            let old = settings.aliases.firstIndex { $0.id == id }
            if alias.isEmpty { if let old { settings.aliases.remove(at: old) } }
            else if let old { settings.aliases[old].alias = alias }
            else if settings.aliases.count < FilesSettings.aliasLimit { settings.aliases.append(FolderAlias(place: row.place, alias: alias)) }
        }
    }
    func removeAlias(_ id: String) {
        rows.removeAll { $0.id == id }
        if focus == id { focus = nil }
        change(reconciles: false) { $0.aliases.removeAll { $0.id == id } }
    }
    /// 表单下面的一行字：不能用的说原因；重复的照存，只说明一声。先看光标所在的那一行。
    var aliasNote: String? {
        let order = rows.filter { $0.id == focus } + rows
        if let problem = order.lazy.compactMap({ FolderAlias.problem(in: $0.text) }).first { return problem }
        func counts(_ row: AliasRow) -> Bool { row.state != .gone && !Names.fold(row.text).isEmpty }
        func others(_ row: AliasRow) -> [AliasRow] { rows.filter { $0.id != row.id && counts($0) && Names.fold($0.text) == Names.fold(row.text) } }
        guard let row = order.first(where: { counts($0) && !others($0).isEmpty }) else { return nil }
        return QuotedNames.shared(others(row).map(\.place.title), alias: FolderAlias.trimmed(row.text))
    }

    // MARK: 终端

    /// - Parameter application: nil 是系统「终端」。
    func setTerminal(_ application: URL?) {
        change(reconciles: false) { $0.terminal = application?.path == "/System/Applications/Utilities/Terminal.app" ? nil : application }
        lookForTerminal()   // 选回同一个，路径没变，它却可能刚回来
    }
    func chooseTerminal() {
        work = Task { [weak self, context] in
            guard let file = try? await context.service(.files).pick(FilePick(kind: .application)) else { return }
            self?.setTerminal(file.url)
        }
    }
    /// 应用可能在不答复的盘上：先照路径写出名称，看完再改。
    private func lookForTerminal() {
        looking?.cancel()
        guard let url = settings.terminal else { terminal = nil; return }
        if terminal?.url != url { terminal = Terminal(url: url, title: Self.bare(url.lastPathComponent)) }
        guard let disk = try? context.service(.fileDisk) else { return }
        looking = Task { [weak self, lane] in
            let found = await lane.run(url.path) { disk.look(url.path) == .missing ? "" : FileManager.default.displayName(atPath: url.path) }
            guard let self, let found, !Task.isCancelled else { return }
            terminal = found.isEmpty ? nil : Terminal(url: url, title: Self.bare(found))
        }
    }
    private static func bare(_ name: String) -> String { name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name }
}
