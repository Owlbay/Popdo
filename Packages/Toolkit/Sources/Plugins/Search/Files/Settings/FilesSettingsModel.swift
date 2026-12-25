import Contracts
import Foundation
import Observation
import SearchCommon

/// 文件组件的两块设置共用的读写。组件关着时照样能改，下次开启时生效。
@MainActor @Observable final class FilesSettingsModel {
    struct Terminal: Equatable { var url: URL, title: String }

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
    @ObservationIgnored private let context: SettingsContext
    @ObservationIgnored private var watching: Subscription?
    @ObservationIgnored private var following: (index: any FileIndex, token: Subscription)?
    @ObservationIgnored private(set) var work: Task<Void, Never>?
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
    func stop() { watching = nil; following = nil }

    private func load() {
        let latest = FilesSettings.load(context.preferences)
        if latest != settings { accept(latest) }
    }
    private func accept(_ new: FilesSettings) {
        let old = settings
        settings = new
        if new.terminal != old.terminal { lookForTerminal() }
    }

    var searchesContent: Bool {
        get { settings.searchesContent }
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
            work = Task { [context] in _ = await context.prompts.ask(Question(title: "没有保存", buttons: [.init(id: "close", title: "关闭", role: .cancel)])) }
            return
        }
        // 没有实例时不为改一条规则去建：下次用到会照新的来。有目录却没有实例只会是组件关着。
        let live = context.liveInstance() as? FilesComponent
        if reconciles { live?.reload() } else { live?.reloadOpens() }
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
