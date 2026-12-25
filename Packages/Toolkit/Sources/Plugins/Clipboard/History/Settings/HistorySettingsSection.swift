import AppKit
import Contracts
import Look
import SwiftUI

/// 设置区的状态与规则。数据全部经 `HistoryDesk`，不创建实例。
@MainActor @Observable final class HistorySettingsModel {
    /// 询问期间先显示用户选的，取消了再退回。
    private(set) var settings = HistorySettings()
    private(set) var summary: HistorySummary?
    private(set) var state: HistoryComponent.State?
    private(set) var isEnabled = false
    private(set) var running: [ExcludedApp] = []
    /// 没做成的一句话。
    private(set) var problem: String?

    @ObservationIgnored private let context: SettingsContext
    @ObservationIgnored private var outer: Subscription?
    @ObservationIgnored private var inner: Subscription?
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var isBusy = false
    @ObservationIgnored let environment: HistoryEnvironment?
    /// 状态行不显示条数，不为它开库。
    @ObservationIgnored private let counts: Bool

    /// 只记下来。SwiftUI 每重画一次都会造一个再丢掉，订阅与读取要等 `appear()`。
    init(_ context: SettingsContext, counts: Bool = true) {
        self.context = context; self.counts = counts
        environment = try? context.service(.historyEnvironment)
        // 排版要用的先给对：从提示跳来时页面一出现就滚过去，晚一拍才长高的话会停错地方。
        isEnabled = context.isEnabled; state = HistoryDesk(context).state
    }
    func appear() {
        if outer == nil { outer = context.changes.observe { [weak self] in self?.reload() } }
        HistoryDesk(context).recheck()
        reload()
    }
    func reload() {
        let desk = HistoryDesk(context)
        inner = desk.changes?.observe { [weak self] in self?.reload() }   // 实例可能刚建好，也可能刚换了一个
        if !isBusy { settings = desk.settings() }
        state = desk.state; isEnabled = context.isEnabled
        guard counts else { return }
        refreshRunning()
        asked += 1
        let number = asked
        Task { [weak self] in
            let summary = await desk.summary()
            guard let self, number == asked else { return }
            // 关着时开过库才知道真正的策略。
            let settings = desk.settings()
            if !isBusy, self.settings != settings { self.settings = settings }
            // 说不准时留着上一次的数字。
            if let summary, self.summary != summary { self.summary = summary }
        }
    }
    func refreshRunning() {
        let excluded = Set(settings.excluded.map(\.bundleID)), apps = environment?.frontApps.running.filter { !excluded.contains($0.bundleID) } ?? []
        if apps != running { running = apps }
    }

    func setPaused(_ isPaused: Bool) { attempt("没有保存") { desk throws(ActionError) in try await desk.setPaused(isPaused) } }
    func allowAccess() { attempt { desk throws(ActionError) in await desk.allowAccess() } }
    func retry() { attempt { desk throws(ActionError) in try await desk.retry() } }
    /// 调低上限会删东西时先问（画板 ClipDialogs）。
    func change(to limit: String, _ edit: @escaping (inout HistorySettings) -> Void) {
        var new = settings
        edit(&new)
        guard new != settings, !isBusy else { return }
        let chosen = new, old = settings.policy
        settings = new
        attempt("没有更改") { [context] desk throws(ActionError) in
            if chosen.policy != old {
                // 他看着改的那份可能还没和库里的核对过，不是真的就不算，换成真的让他重新选。
                guard try await desk.policy() == old else { throw .stale }
                let impact = try await desk.impact(of: chosen)
                if impact.removed > 0, !(await HistoryQuestions.lower(to: limit, impact, context.prompts)) { return }
            }
            try await desk.apply(edit)
        }
    }
    func clear() {
        attempt("没有清除") { [context] desk throws(ActionError) in
            try desk.checkSettled()   // 清不了就不必问
            guard let scope = await HistoryQuestions.clear(await desk.summary() ?? self.summary ?? HistorySummary(isUnreadable: true), context.prompts) else { return }
            try await desk.clear(scope)
        }
    }
    func exclude(_ app: ExcludedApp) {
        guard !settings.excluded.contains(where: { $0.bundleID == app.bundleID }) else { return }
        change(to: "") { $0.excluded.append(app) }
    }
    func include(_ app: ExcludedApp) { change(to: "") { $0.excluded.removeAll { $0.bundleID == app.bundleID } } }
    /// 「其他…」：从访达里挑一个应用。
    func pickApp() {
        Task {
            do throws(ActionError) {
                let file = try await context.service(.files).pick(FilePick(kind: .application, message: "选择不记录的应用"))
                if let app = environment?.frontApps.app(at: file.url) { exclude(app) } else { problem = "这个应用加不进来" }
            } catch { report(error, "没有添加") }
        }
    }
    /// - Parameter failed: 没做成时怎么说，后面跟上原因。不给就不说：状态行自己写着。
    private func attempt(_ failed: String? = nil, _ work: @escaping @MainActor (HistoryDesk) async throws(ActionError) -> Void) {
        guard !isBusy else { return }
        isBusy = true
        problem = nil
        Task {
            do throws(ActionError) { try await work(HistoryDesk(context)) } catch { if let failed { report(error, failed) } }
            isBusy = false
            reload()
        }
    }
    private func report(_ error: ActionError, _ failed: String) {
        switch error {
        case .cancelled: break
        case .disabled: problem = "\(failed)：历史还没停下来"
        case StoreError.unreadable.shown: problem = "\(failed)：历史读不出来"
        case .failed(_, let text), .needsSetup(let text): problem = "\(failed)：\(text)"
        default: problem = "\(failed)，再试一次"
        }
    }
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
            if let problem = model.problem { row("exclamationmark.triangle", problem, isWarning: true) {} }
        }.onAppear { model.appear() }
    }
    @ViewBuilder private var content: some View {
        if model.isEnabled, let state = model.state {
            switch state {
            case .recording, .locked: row("clipboard", "正在记录") { Button { model.setPaused(true) } label: { Label("暂停", systemImage: "pause") } }
            case .paused: row("pause", "已暂停记录", isWarning: true) { Button { model.setPaused(false) } label: { Label("继续", systemImage: "play") }.buttonStyle(.borderedProminent) }
            case .noAccess: row("exclamationmark.triangle", "没有读取剪贴板的权限", isWarning: true) { Button("去允许") { model.allowAccess() }.buttonStyle(.borderedProminent) }
            case .unreadable: row("exclamationmark.triangle", "历史读不出来", isWarning: true) { Button { model.clear() } label: { Text("清除历史…").foregroundStyle(.failure) } }
            case .notOpened(let isFull): row("exclamationmark.triangle", isFull ? "没有在记录：磁盘已满" : "没有在记录：历史打不开", isWarning: true) { Button("重试") { model.retry() }.buttonStyle(.borderedProminent) }
            case .needsConsent, .closed: EmptyView()
            }
        }
    }
    private func row(_ symbol: String, _ title: String, isWarning: Bool = false, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 17).foregroundStyle(isWarning ? AnyShapeStyle(.warning) : AnyShapeStyle(.primary)).accessibilityHidden(true)
            Text(title).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
            button().controlSize(.large)
        }.padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 44)
    }
}

/// 组件卡之后的一块：保存、不记录；关着时只剩「历史」一行。
public struct HistorySettingsSection: View {
    @State private var model: HistorySettingsModel
    @Environment(\.revealAnchor) private var anchor
    public init(_ context: SettingsContext) { _model = State(initialValue: HistorySettingsModel(context)) }
    init(model: HistorySettingsModel) { _model = State(initialValue: model) }

    public var body: some View {
        VStack(alignment: .leading, spacing: cardGroupSpacing) {
            if let problem = model.problem { WarningBar(problem) {} }
            if model.isEnabled {
                CardGroup("保存") {
                    SettingsRow(.item, "保存时间", minHeight: 42) { picker("保存时间", model.settings.policy[.text], Policy.days, "天") { $0.keepAll($1) } } detail: { Text("收藏除外") }
                    SettingsRow(.item, "最多条数", minHeight: 42) { picker("最多条数", model.settings.policy.count, Policy.counts, "条") { $0.count = $1 } }
                    SettingsRow(.item, "最大容量", minHeight: 42) { picker("最大容量", model.settings.policy.megabytes, Policy.megabytes, "MB") { $0.megabytes = $1 } }
                    history("")
                }
                CardGroup("不记录") {
                    ForEach(model.settings.excluded) { app in excluded(app) }
                    adding
                }
            } else { CardGroup { history("，到期删除") } }
        }.onAppear { model.appear() }
    }
    /// 先只列原来的三档。
    private func picker(_ name: String, _ value: Int?, _ steps: [Int], _ unit: String, _ change: @escaping (inout Policy, Int) -> Void) -> some View {
        Picker(name, selection: Binding { value ?? 0 } set: { value in model.change(to: "\(value) \(unit)") { change(&$0.policy, value) } }) {
            ForEach(steps.prefix(3), id: \.self) { Text(verbatim: "\($0) \(unit)").tag($0) }
        }.labelsHidden().pickerStyle(.menu).fixedSize()
    }
    private func history(_ suffix: String) -> some View {
        SettingsRow(.item, "历史") {
            if let summary = model.summary, summary.count > 0 || summary.isUnreadable {
                Button { model.clear() } label: { Text("清除…").foregroundStyle(.failure) }.controlSize(.large)
            }
        } detail: {
            if let summary = model.summary {
                Text(summary.isUnreadable ? "读不出来" : summary.count == 0 ? "没有记录" : RowText.amount(summary) + suffix).monospacedDigit()
            }
        }
        // 提示里的「清除历史…」停在这一行。
        .overlay { if anchor == "clear" { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2) } }
        .id("clear")
    }
    private func excluded(_ app: ExcludedApp) -> some View {
        HStack(spacing: 10) {
            icon(app, 22)
            Text(app.name).font(.system(size: 13))
            Spacer(minLength: 0)
            Button { model.include(app) } label: { Image(systemName: "minus").font(.system(size: 13)).frame(width: 28, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.quiet).help("移除\(app.name)").accessibilityLabel("移除\(app.name)")
        }.padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 40)
    }
    private var adding: some View {
        Menu {
            Group {
                ForEach(model.running) { app in Button { model.exclude(app) } label: { Label { Text(app.name) } icon: { icon(app, 20) } } }
                if !model.running.isEmpty { Divider() }
                Button { model.pickApp() } label: { Label("其他…", systemImage: "ellipsis") }
            }.labelStyle(.titleAndIcon)   // 写在 Menu 外面时 macOS 27 仍把图标藏起来
        } label: {
            HStack(spacing: 10) { Image(systemName: "plus").font(.system(size: 13)).frame(width: 15); Text("添加应用").font(.system(size: 13)) }.contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("添加应用")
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
