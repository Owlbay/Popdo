import AppKit
import Contracts
import Look
import SwiftUI
import Words

/// 设置区的状态与规则。数据全部经 `HistoryDesk`，不创建实例。
@MainActor @Observable final class HistorySettingsModel {
    /// 询问期间先显示用户选的，取消了再退回。
    private(set) var settings = HistorySettings()
    private(set) var usage: Usage?
    var summary: HistorySummary? { usage?.summary }
    var state: HistoryComponent.State? {
        // 这时去开启会直接说打不开、不问，能清的地方只有这里。
        guard isUnasked else { return reported }
        return usage?.isUnreadable == true ? .unreadable : isFull ? .diskFull : reported
    }
    private var reported: HistoryComponent.State?
    /// 开关开着却没有同意：重置过设置。实例还没有，或有了也没开过库，库好不好它不知道。
    private var isUnasked: Bool { isEnabled && settings.consentedAt == nil && (reported == nil || reported == .needsConsent) }
    private(set) var isEnabled = false
    private(set) var running: [ExcludedApp] = []
    /// 没做成的一句话。
    private(set) var problem: String?
    /// 正在进行的那次删除。不归设置页所有，只是照着显示。
    struct Progress: Equatable { var done: Int, total: Int, canStop: Bool }
    private(set) var progress: Progress?
    /// 上一次清理没做完的原因。
    private(set) var failure: ActionError?
    /// 磁盘已满，要清的有哪些都没数出来。
    private var missed: ActionError?
    /// 关着或没有同意时，因磁盘已满数不出来。
    private var isFull = false
    /// 开着的清理面板。
    private(set) var cleaner: CleanupModel?
    /// 没有清理完，或一条也没清。条数数不出来时照样要说：磁盘满着时按条件一条都删不掉，只有直接删文件的「清除…」有用。
    var stuck: (text: String, isFull: Bool)? {
        guard progress == nil, usage.map({ $0.count > 0 && !$0.isUnreadable }) ?? true, let error = missed ?? failure,
              let text = Self.sentence(error, missed == nil ? .cleaningUp : .cleanup) else { return nil }
        return (text, error.isDiskFull)
    }
    /// 「历史」一行只剩「清除…」：条数不知道，别处又没有给「清除…」。
    var isOnlyClearable: Bool { isFull && usage == nil && progress == nil && stuck?.isFull != true }
    /// 四种一样时，用户点了「按类型」才展开。
    private var isSplit = false
    var isByKind: Bool { isSplit || Set(HistoryKind.allCases.map { settings.policy[$0] }).count > 1 }
    /// 能清的地方在状态行，不在「占用空间」。
    var clearsInStatus: Bool { state == .unreadable || state == .notOpened(isFull: true) || state == .diskFull }

    @ObservationIgnored private let context: SettingsContext
    @ObservationIgnored private var outer: Subscription?
    @ObservationIgnored private var inner: Subscription?
    @ObservationIgnored private var cleaning: Subscription?
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var isBusy = false
    @ObservationIgnored let environment: HistoryEnvironment?
    /// 状态行不显示条数，平时不为它开库。
    @ObservationIgnored private let counts: Bool

    /// 只记下来。SwiftUI 每重画一次都会造一个再丢掉，订阅与读取要等 `appear()`。
    init(_ context: SettingsContext, counts: Bool = true) {
        self.context = context; self.counts = counts
        environment = try? context.service(.historyEnvironment)
        // 排版要用的先给对：从提示跳来时页面一出现就滚过去，晚一拍才长高的话会停错地方。
        isEnabled = context.isEnabled; reported = HistoryDesk(context).state
    }
    func appear() {
        if outer == nil {
            outer = context.changes.observe { [weak self] in self?.reload() }
            if counts { cleaning = HistoryDesk.progress.observe { [weak self] in self?.follow() } }
        }
        HistoryDesk(context).recheck()
        reload()
    }
    func reload() {
        let desk = HistoryDesk(context)
        inner = desk.changes?.observe { [weak self] in self?.reload() }   // 实例可能刚建好，也可能刚换了一个
        if !isBusy { settings = desk.settings() }
        reported = desk.state; isEnabled = context.isEnabled
        guard counts || isUnasked else { return }
        progress = desk.progress; failure = desk.cleaningFailure
        refreshRunning()
        cleaner?.retry()
        // 关着时每数一次都要清理停下来让一次库。做完了会再来。
        if !isEnabled, progress != nil { return }
        asked += 1
        let number = asked, looksForFull = !isEnabled || isUnasked
        Task { [weak self] in
            let usage = await desk.usage(), isFull = usage == nil && looksForFull ? await desk.isDiskFull() : false
            guard let self, number == asked else { return }
            // 关着时开过库才知道真正的策略。
            let settings = desk.settings()
            if !isBusy, self.settings != settings { self.settings = settings }
            self.isFull = isFull
            // 说不准时留着上一次的数字；清理到一半又数不出来的，那个数字已经不对了。
            if let usage { missed = nil; if self.usage != usage { self.usage = usage } } else if isFull, failure != nil { self.usage = nil }
        }
    }
    /// 删除的进度变了。这是全局的信号，与自己无关的不理。
    private func follow() {
        let desk = HistoryDesk(context), old = (progress, failure)
        progress = desk.progress; failure = desk.cleaningFailure
        if progress == nil, old.0 != nil || old.1 != failure { reload() }
    }
    func refreshRunning() {
        let excluded = Set(settings.excluded.map(\.bundleID)), apps = environment?.frontApps.running.filter { !excluded.contains($0.bundleID) } ?? []
        if apps != running { running = apps }
    }

    func setPaused(_ isPaused: Bool) { attempt(.saving) { desk throws(ActionError) in try await desk.setPaused(isPaused) } }
    func allowAccess() { attempt { desk throws(ActionError) in await desk.allowAccess() } }
    func retry() { attempt { desk throws(ActionError) in try await desk.retry() } }
    /// 展开四行，各自沿用原来的值，什么都不改。
    func split() { isSplit = true }
    /// 换回一个统一的档位，四行收起。
    func keepAll(_ days: Int?) { change(to: days.map(RowText.days) ?? tr("不限"), isSplit: false) { $0.policy.keepAll(days) } }
    func keep(_ kind: HistoryKind, _ days: Int?) { change(to: days.map(RowText.days) ?? tr("不限"), of: kind) { $0.policy[kind] = days } }
    /// 改紧策略会删东西时先问（画板 ClipDialogs）。
    /// - Parameters:
    ///   - limit: 改成什么，写在询问的标题里。
    ///   - isSplit: 改了之后还展不展开，没改成就退回。
    func change(to limit: String, of kind: HistoryKind? = nil, isSplit: Bool? = nil, _ edit: @escaping (inout HistorySettings) -> Void) {
        var new = settings
        edit(&new)
        // 上一次改紧的还没删完时，几个选择器都不可点。
        guard !isBusy, new.policy == settings.policy || progress?.canStop != false else { return }
        let chosen = new, old = settings.policy, wasSplit = self.isSplit
        if let isSplit { self.isSplit = isSplit }
        guard new != settings else { return }
        settings = new
        attempt(.change) { [weak self, context] desk throws(ActionError) in
            var isChanged = false
            defer { if !isChanged { self?.isSplit = wasSplit } }
            if chosen.policy != old {
                // 他看着改的那份可能还没和库里的核对过，不是真的就不算，换成真的让他重新选。
                guard try await desk.policy() == old else { throw .stale }
                if chosen.policy.isTighter(than: old) {
                    let impact = try await desk.impact(of: chosen)
                    if impact.removed > 0, !(await HistoryQuestions.lower(to: limit, of: kind, impact, context.prompts)) { return }
                }
            }
            try await desk.apply(edit)
            isChanged = true
        }
    }
    func clear() {
        attempt(.clearing) { [context] desk throws(ActionError) in
            try desk.checkSettled()   // 清不了就不必问
            guard let scope = await HistoryQuestions.clear(await desk.summary() ?? self.summary, context.prompts) else { return }
            try await desk.clear(scope)
        }
    }

    // MARK: 按条件清理

    func openCleanup() {
        guard cleaner == nil, progress == nil else { return }
        problem = nil; missed = nil
        cleaner = CleanupModel { [context] in HistoryDesk(context) } onFailure: { [weak self] in
            self?.closeCleanup()
            if $0.isDiskFull { self?.missed = $0 } else { self?.report($0, .cleanup) }
        }
    }
    func closeCleanup() { cleaner?.close(); cleaner = nil }
    /// 删预览到的那些，收起面板，之后看进度。
    func clean() {
        guard let plan = cleaner?.plan, plan.count > 0 else { return }
        do throws(ActionError) { try HistoryDesk(context).clean(plan) } catch { report(error, .cleanup) }
        closeCleanup()
    }
    /// 每次现取：先来的做完了会换成另一份。
    func stop() { HistoryDesk(context).cleaning?.stop() }

    // MARK: 不记录的应用

    func exclude(_ app: ExcludedApp) {
        guard !settings.excluded.contains(where: { $0.bundleID == app.bundleID }) else { return }
        change(to: "") { $0.excluded.append(app) }
    }
    func include(_ app: ExcludedApp) { change(to: "") { $0.excluded.removeAll { $0.bundleID == app.bundleID } } }
    /// 「其他…」：从访达里挑一个应用。
    func pickApp() {
        Task {
            do throws(ActionError) {
                let file = try await context.service(.files).pick(FilePick(kind: .application, message: tr("选择不记录的应用")))
                if let app = environment?.frontApps.app(at: file.url) { exclude(app) } else { problem = tr("这个应用加不进来") }
            } catch { report(error, .adding) }
        }
    }
    /// - Parameter failed: 没做成时怎么说，后面跟上原因。不给就不说：状态行自己写着。
    private func attempt(_ failed: Undone? = nil, _ work: @escaping @MainActor (HistoryDesk) async throws(ActionError) -> Void) {
        guard !isBusy else { return }
        isBusy = true
        problem = nil
        Task {
            do throws(ActionError) { try await work(HistoryDesk(context)) } catch { if let failed { report(error, failed) } }
            isBusy = false
            reload()
        }
    }
    private func report(_ error: ActionError, _ failed: Undone) { if let text = Self.sentence(error, failed) { problem = text } }
    /// 没做成的是哪件事。后面跟原因时 `title` 是标题；「再试一次」另写整句，英文两种的大小写不同。
    enum Undone: CaseIterable {
        case saving, change, clearing, cleanup, cleaningUp, adding
        var title: String {
            switch self {
            case .saving: tr("没有保存"); case .change: tr("没有更改"); case .clearing: tr("没有清除")
            case .cleanup: tr("没有清理"); case .cleaningUp: tr("没有清理完"); case .adding: tr("没有添加")
            }
        }
        var again: String {
            switch self {
            case .saving: tr("没有保存，再试一次"); case .change: tr("没有更改，再试一次"); case .clearing: tr("没有清除，再试一次")
            case .cleanup: tr("没有清理，再试一次"); case .cleaningUp: tr("没有清理完，再试一次"); case .adding: tr("没有添加，再试一次")
            }
        }
    }
    /// 没做成的一句话，用户自己取消的没有。
    static func sentence(_ error: ActionError, _ failed: Undone) -> String? {
        switch error {
        case .cancelled: nil
        case .disabled: tr("\(failed.title)：历史还没停下来")
        case StoreError.unreadable.shown: tr("\(failed.title)：历史读不出来")
        case .failed(_, let text), .needsSetup(let text): tr("\(failed.title)：\(text)")
        default: failed.again
        }
    }
}
extension HistoryDesk {
    fileprivate var progress: HistorySettingsModel.Progress? { cleaning.map { .init(done: $0.done, total: $0.total, canStop: $0.canStop) } }
    /// `usage()` 数不出来时不说原因；算会删多少走的是同一条路，会说。
    fileprivate func isDiskFull() async -> Bool {
        do throws(ActionError) { _ = try await impact(of: settings()); return false } catch { return error.isDiskFull }
    }
}
extension ActionError {
    fileprivate var isDiskFull: Bool { if case .failed(.diskFull, _) = self { true } else { false } }
}

/// 组件行下方的状态行：正在记录、已暂停、无权读取、读不出。
public struct HistoryStatusRow: View {
    @State private var model: HistorySettingsModel
    public init(_ context: SettingsContext) { _model = State(initialValue: HistorySettingsModel(context, counts: false)) }
    init(model: HistorySettingsModel) { _model = State(initialValue: model) }

    public var body: some View {
        // 空着的时候也要有个视图，`onAppear` 才会来。
        VStack(spacing: 0) {
            content
            if let problem = model.problem { StateRow("exclamationmark.triangle", problem, isWarning: true) {} }
        }.onAppear { model.appear() }
    }
    @ViewBuilder private var content: some View {
        if model.isEnabled, let state = model.state {
            switch state {
            case .recording, .locked: StateRow("clipboard", tr("正在记录")) { Button { model.setPaused(true) } label: { Label(tr("暂停"), systemImage: "pause") } }
            case .paused: StateRow("pause", tr("已暂停记录"), isWarning: true) { Button { model.setPaused(false) } label: { Label(tr("继续"), systemImage: "play") }.buttonStyle(.borderedProminent) }
            case .noAccess: StateRow("exclamationmark.triangle", tr("没有读取剪贴板的权限"), isWarning: true) { Button(tr("去允许")) { model.allowAccess() }.buttonStyle(.borderedProminent) }
            case .unreadable: StateRow("exclamationmark.triangle", tr("历史读不出来"), isWarning: true) { clearButton }.landing()
            case .notOpened(let isFull):
                StateRow("exclamationmark.triangle", isFull ? tr("没有在记录：磁盘已满") : tr("没有在记录：历史打不开"), isWarning: true) {
                    Button(tr("重试")) { model.retry() }.buttonStyle(.borderedProminent)
                    if isFull { clearButton }
                }.landing(isFull)
            case .diskFull: StateRow("exclamationmark.triangle", tr("没有在记录：磁盘已满"), isWarning: true) { clearButton }.landing()
            case .diskLow: StateRow("exclamationmark.triangle", tr("没有在记录：磁盘剩余不到 1 GB"), isWarning: true) {}
            case .needsConsent, .closed: EmptyView()
            }
        }
    }
    private var clearButton: some View { Button { model.clear() } label: { Text(tr("清除历史…")).foregroundStyle(.failure) } }
}
/// 图标、一句话、右边的按钮。
private struct StateRow<Actions: View>: View {
    private let symbol: String, title: String, isWarning: Bool, actions: Actions
    init(_ symbol: String, _ title: String, isWarning: Bool = false, @ViewBuilder button: () -> Actions) { self.symbol = symbol; self.title = title; self.isWarning = isWarning; actions = button() }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 17).foregroundStyle(isWarning ? AnyShapeStyle(.warning) : AnyShapeStyle(.primary)).accessibilityHidden(true)
            Text(title).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
            actions.controlSize(.large)
        }.padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 44)
    }
}
/// 提示里的「清除历史…」「清理历史…」停在这一行，标出来。同一时刻只有一行是。
private struct Landing<Row: View>: View {
    let isHere: Bool, row: Row
    @Environment(\.revealAnchor) private var anchor
    var body: some View {
        row.overlay { if isHere, anchor == "clear" { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2) } }
            .id(isHere ? "clear" : "")
    }
}
extension View {
    fileprivate func landing(_ isHere: Bool = true) -> some View { Landing(isHere: isHere, row: self) }
}

/// 组件卡之后的一块：保存、占用空间、不记录；关着时只剩「历史」一行。
public struct HistorySettingsSection: View {
    @State private var model: HistorySettingsModel
    @Environment(\.revealAnchor) private var anchor
    public init(_ context: SettingsContext) { _model = State(initialValue: HistorySettingsModel(context)) }
    init(model: HistorySettingsModel) { _model = State(initialValue: model) }

    public var body: some View {
        VStack(alignment: .leading, spacing: cardGroupSpacing) {
            if let problem = model.problem { WarningBar(problem) {} }
            if model.isEnabled {
                CardGroup(tr(key: .init("history.limits", defaultValue: "保存", comment: "分组标题：下面是保存时间、最多条数、最大容量"))) {
                    VStack(spacing: 0) {
                        SettingsRow(.item, tr("保存时间"), minHeight: 42) { keeping } detail: { if isExpiring { Text(tr("收藏除外")) } }
                        if model.isByKind {
                            ForEach(HistoryKind.allCases, id: \.self) { kind in
                                HStack(spacing: 10) {
                                    Text(kind.title).font(.system(size: 13)).foregroundStyle(.quiet)
                                    Spacer(minLength: 0)
                                    picker(tr("\(kind.title)保存时间"), model.settings.policy[kind], Policy.days, RowText.days) { model.keep(kind, $0) }
                                }.padding(EdgeInsets(top: 6, leading: 28, bottom: 6, trailing: 14)).frame(minHeight: 36)
                            }
                            Color.clear.frame(height: 4)
                        }
                    }
                    SettingsRow(.item, tr("最多条数"), minHeight: 42) {
                        picker(tr("最多条数"), model.settings.policy.count, Policy.counts, RowText.countStep) { count in model.change(to: count.map(RowText.count) ?? tr("不限")) { $0.policy.count = count } }
                    }
                    SettingsRow(.item, tr("最大容量"), minHeight: 42) {
                        picker(tr("最大容量"), model.settings.policy.megabytes, Policy.megabytes, RowText.capacity) { size in model.change(to: size.map(RowText.capacity) ?? tr("不限")) { $0.policy.megabytes = size } }
                    }
                }.disabled(model.progress?.canStop == false)
                if showsUsage {
                    CardGroup(tr("占用空间")) {
                        total
                        stuck
                        ForEach(HistoryKind.allCases.filter { model.usage?.kinds[$0] != nil }, id: \.self) { kind in part(kind, model.usage?.kinds[kind] ?? Quota.Sum()) }
                    }
                }
                CardGroup(tr("不记录")) {
                    ForEach(model.settings.excluded) { app in excluded(app) }
                    adding
                }
            } else { CardGroup { closed; stuck } }
        }
        .sheet(item: Binding { model.cleaner } set: { if $0 == nil { model.closeCleanup() } }) { cleaner in
            CleanupSheet(model: cleaner, hasFavorites: (model.usage?.favorites ?? 0) > 0, delete: model.clean, cancel: model.closeCleanup)
        }
        .onAppear { model.appear() }
        .onDisappear { model.closeCleanup() }
    }

    // MARK: 保存

    private enum Keeping: Hashable { case all(Int?), byKind }
    /// 这一列弹出按钮一样宽：最少 100，最长的那一档放不下时放宽。加的是按钮里字以外占的：系统要 48，少了字会往左挤，几个按钮的字对不齐。
    /// 中文照画板的 100，只留到不截断。
    private var pickerWidth: CGFloat {
        let titles = [tr("不限"), tr("按类型")] + Policy.days.map(RowText.days) + Policy.counts.map(RowText.countStep) + Policy.megabytes.map(RowText.capacity)
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize), rest: CGFloat = Words.language == .zhHans ? 36 : 48
        return max(100, titles.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) + rest }.max() ?? 0)
    }
    private var keeping: some View {
        Picker(tr("保存时间"), selection: Binding { model.isByKind ? Keeping.byKind : .all(model.settings.policy[.text]) } set: {
            switch $0 { case .all(let days): model.keepAll(days); case .byKind: model.split() }
        }) {
            ForEach(Policy.days, id: \.self) { Text(RowText.days($0)).tag(Keeping.all($0)) }
            Text(tr("不限")).tag(Keeping.all(nil))
            Divider()
            Text(tr("按类型")).tag(Keeping.byKind)
        }.popUp(width: pickerWidth)
    }
    private func picker(_ name: String, _ value: Int?, _ steps: [Int], _ title: @escaping (Int) -> String, _ change: @escaping (Int?) -> Void) -> some View {
        Picker(name, selection: Binding { value } set: { change($0) }) {
            ForEach(steps, id: \.self) { Text(title($0)).tag(Int?.some($0)) }
            Text(tr("不限")).tag(Int?.none)
        }.popUp(width: pickerWidth)
    }
    /// 有一种类型会到期。
    private var isExpiring: Bool { HistoryKind.allCases.contains { model.settings.policy[$0] != nil } }

    // MARK: 占用空间

    private var showsUsage: Bool {
        // 从提示跳来时页面一出现就滚过去，条数还没数出来：先把第一行摆上，不然没有地方停。
        guard let usage = model.usage else { return anchor == "clear" && !model.clearsInStatus }
        return model.state != .unreadable && !usage.isUnreadable && (usage.count > 0 || model.progress != nil)
    }
    private var total: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                if let usage = model.usage {
                    Text(total(usage)).font(.system(size: 13, weight: .medium)).monospacedDigit()
                    Spacer(minLength: 0)
                    if model.progress == nil { number(RowText.size(usage.bytes), 58) }
                } else { Spacer(minLength: 0) }
            }.contentShape(.rect).accessibilityElement(children: .combine).help(model.usage.map { $0.index > 0 ? tr("含搜索索引 \(RowText.size($0.index))") : "" } ?? "")
            if let progress = model.progress { deleting(progress) } else if model.usage != nil { cleanupButton }
        }
        .padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 44)
        .landing(!model.clearsInStatus)
    }
    private func total(_ usage: Usage) -> String {
        usage.favorites > 0 ? tr("共 \(usage.count) 条，收藏 \(usage.favorites) 条") : tr("共 \(usage.count) 条")
    }
    private func part(_ kind: HistoryKind, _ sum: Quota.Sum) -> some View {
        let all = model.usage?.summary.bytes ?? 0
        return HStack(spacing: 10) {
            // 几行要对齐：各按最长的那个占位。
            widest(kind.title, among: HistoryKind.allCases.map(\.title), min: 44, alignment: .leading) { Text($0).font(.system(size: 13)) }
            GeometryReader { place in
                Capsule().fill(.quiet).frame(width: max(3, place.size.width * (all > 0 ? Double(sum.bytes) / Double(all) : 0)))
            }.frame(height: 5).background(.controlStrong, in: .capsule).accessibilityHidden(true)
            widest(RowText.count(sum.count), among: (model.usage?.kinds.values).map { $0.map { RowText.count($0.count) } } ?? [], min: 64, alignment: .trailing) { number($0, 0) }.foregroundStyle(.quiet)
            number(RowText.size(sum.bytes), 58)
        }
        .padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 34).accessibilityElement(children: .combine)
    }
    private func number(_ text: String, _ width: CGFloat) -> some View { Text(text).font(.system(size: 12)).monospacedDigit().fixedSize().frame(minWidth: width, alignment: .trailing) }
    @ViewBuilder private func deleting(_ progress: HistorySettingsModel.Progress) -> some View {
        number(tr("已删 \(RowText.grouped(progress.done)) / \(RowText.grouped(progress.total))"), 120).foregroundStyle(.quiet)
        StatusMark(.busy)
        if progress.canStop { Button(tr("停止")) { model.stop() }.controlSize(.large) }
    }
    private var cleanupButton: some View { Button { model.openCleanup() } label: { Text(tr("清理…")).foregroundStyle(.failure) }.controlSize(.large) }
    private var clearButton: some View { Button { model.clear() } label: { Text(tr("清除…")).foregroundStyle(.failure) }.controlSize(.large) }
    @ViewBuilder private var stuck: some View {
        if let stuck = model.stuck { StateRow("exclamationmark.triangle", stuck.text, isWarning: true) { if stuck.isFull { clearButton } } }
    }
    /// 关着时的一行。
    private var closed: some View {
        SettingsRow(.item, tr("历史")) {
            if let progress = model.progress { deleting(progress) } else if let usage = model.usage {
                if usage.isUnreadable { clearButton } else if usage.count > 0 { cleanupButton }
            } else if model.isOnlyClearable { clearButton }
        } detail: {
            if model.progress == nil, let usage = model.usage {
                Text(usage.isUnreadable ? tr("读不出来") : usage.count == 0 ? tr("没有记录") : kept(usage)).monospacedDigit()
            } else if model.isOnlyClearable { Text(tr("磁盘已满")) }
        }.landing()
    }

    private func kept(_ usage: Usage) -> String { isExpiring ? tr("\(RowText.amount(usage))，到期删除") : RowText.amount(usage) }

    // MARK: 不记录

    private func excluded(_ app: ExcludedApp) -> some View {
        HStack(spacing: 10) {
            icon(app, 22)
            Text(app.name).font(.system(size: 13))
            Spacer(minLength: 0)
            Button { model.include(app) } label: { Image(systemName: "minus").font(.system(size: 13)).frame(width: 28, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.quiet).help(tr("移除\(app.name)")).accessibilityLabel(tr("移除\(app.name)"))
        }.padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 40)
    }
    private var adding: some View {
        Menu {
            Group {
                ForEach(model.running) { app in Button { model.exclude(app) } label: { Label { Text(app.name) } icon: { icon(app, 20) } } }
                if !model.running.isEmpty { Divider() }
                Button { model.pickApp() } label: { Label(tr("其他…"), systemImage: "ellipsis") }
            }.labelStyle(.titleAndIcon)   // 写在 Menu 外面时 macOS 27 仍把图标藏起来
        } label: {
            HStack(spacing: 10) { Image(systemName: "plus").font(.system(size: 13)).frame(width: 15); Text(tr("添加应用")).font(.system(size: 13)) }.contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel(tr("添加应用"))
        .onHover { if $0 { model.refreshRunning() } }
        .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
    }
    @ViewBuilder private func icon(_ app: ExcludedApp, _ size: CGFloat) -> some View {
        if let image = model.environment?.frontApps.icon(of: app.bundleID) { Image(nsImage: Self.resized(image, size)).accessibilityHidden(true) }
        else { Image(systemName: "app.dashed").font(.system(size: size - 5)).frame(width: size, height: size).foregroundStyle(.quiet).accessibilityHidden(true) }
    }
    /// 菜单按图片自己的尺寸画，不理会外面给的宽高。
    private static func resized(_ image: NSImage, _ size: CGFloat) -> NSImage {
        let copy = image.copy() as! NSImage
        copy.size = NSSize(width: size, height: size)
        return copy
    }
}

/// 一列里的一格：按这一列最长的那句占宽，至少 `min`。
@MainActor func widest<Label: View>(_ text: String, among all: [String], min: CGFloat, alignment: Alignment, @ViewBuilder label: @escaping (String) -> Label) -> some View {
    ZStack(alignment: alignment) {
        ForEach(Array(all.enumerated()), id: \.offset) { label($0.element).hidden() }
        label(text)
    }.frame(minWidth: min, alignment: alignment).fixedSize()
}
