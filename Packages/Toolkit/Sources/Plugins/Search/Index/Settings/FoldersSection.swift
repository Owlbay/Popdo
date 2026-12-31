import AppKit
import Contracts
import Look
import SearchCommon
import SwiftUI
import Words

/// 「目录」一组（画板 BaseSettingsSearch、BaseFolderStates）：每个已添加的目录一行，加号弹「添加目录」。
public struct FoldersSection: View {
    @State private var model: FoldersModel
    public init(context: SettingsContext) { self.init(FoldersModel(context: context)) }
    init(_ model: FoldersModel) { _model = State(initialValue: model) }

    public var body: some View {
        CardGroup(tr("目录")) {
            if model.rows.isEmpty { SettingsRow(.item, tr("没有添加目录"), isDimmed: true) { EmptyView() } }
            ForEach(model.rows) { FolderRow(row: $0, model: model) }
        } accessory: {
            if model.isRestorable { CardGroupRestoreButton { model.restore() } }
            CardGroupAddButton(tr("添加目录")) { model.add() }
        }
        .id(FilesReveal.anchor)   // 从搜索面板跳来时页面滚到这里
        .sheet(isPresented: Binding { model.draft != nil } set: { if !$0 { model.draft = nil } }) { AddFolderSheet(model: model) }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        // 用户去系统设置允许以后再回来，页面一直开着。
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.review() }
    }
}

struct FolderRow: View {
    let row: RootStatus, model: FoldersModel
    /// 英文的状态长，窗口窄时挪到名称下面，数量折行。中文一向排成一行。
    var canStack = Words.language != .zhHans

    var body: some View {
        Group { if canStack { ViewThatFits(in: .horizontal) { line; stacked } } else { line } }
            .padding(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)).frame(minHeight: 50)
            .contentShape(.rect).contextMenu { menu }
    }
    private var line: some View {
        HStack(spacing: 10) {
            symbol
            names(lines: 1)
            Spacer(minLength: 0)
            HStack(spacing: 10) { status; controls }.fixedSize(horizontal: !canShorten, vertical: true)
        }
    }
    private var stacked: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                symbol
                names(lines: 2)
                Spacer(minLength: 0)
                HStack(spacing: 10) { controls }.fixedSize()
            }
            status.padding(.leading, 27)   // 与名称对齐
        }
    }
    private var symbol: some View { Image(systemName: row.symbol).font(.system(size: 13)).frame(width: 17).foregroundStyle(.quiet).accessibilityHidden(true) }
    private func names(lines: Int) -> some View {
        let detail = FolderText.detail(row)
        return VStack(alignment: .leading, spacing: 1) {
            Text(row.title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
            if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(.quiet).lineLimit(lines) }
        }
        .accessibilityElement(children: .combine)
        .overlay { Color.clear.contentShape(.rect).help(detail.isEmpty ? row.title : "\(row.title)\n\(detail)").accessibilityHidden(true) }   // 窗口最小时两行都可能截断
    }

    /// 说明可能很长的几种：截短说明，不能把目录名挤没。
    private var canShorten: Bool { switch row.display { case .unreadable, .full, .failed, .newer: true; default: false } }
    @ViewBuilder private var status: some View {
        switch row.display {
        case .offline: StatusMark(.warning, tr("磁盘未连接"))
        case .denied: StatusMark(.warning, tr("无权访问"))
        case .missing: StatusMark(.warning, tr("目录不见了"))
        case .paused: EmptyView()
        case .deferred(let reason): StatusMark(.normal, reason.text)
        case .scanning: StatusMark(.busy)
        case .rebuilding: progress
        case .checking: StatusMark(.busy, tr("正在核对改动"))
        case .unreadable:
            // 截中间，留住末尾的文件夹名。
            StatusMark(.failure, FolderText.unreadable(row.unreadable)).truncationMode(.middle).accessibilityHint(FolderText.places(row.unreadable))
                .overlay { Color.clear.contentShape(.rect).help(FolderText.hover(row.unreadable)) }   // 标记自己的提示只有那一句，盖住它
        case .full: StatusMark(.failure, tr("磁盘已满，索引停了"))
        case .failed: StatusMark(.failure, tr("索引写不进去"))
        case .newer: StatusMark(.failure, tr("索引来自新版本"))
        case .current: if let date = row.checkedAt { StatusMark(.normal, FolderText.time(date)).help(tr("上次检查")) }
        }
    }
    @ViewBuilder private var controls: some View {
        switch row.display {
        case .offline, .deferred, .checking, .current: more
        case .denied, .missing: relink
        case .paused:
            Button { model.setPaused(row.id, false) } label: { Label(tr("继续"), systemImage: "play") }.controlSize(.large)
            more
        case .scanning: pause(tr("暂停扫描")); more
        case .rebuilding: pause(tr("暂停重建")); more
        case .unreadable: unreadableButton.fixedSize(); more
        case .full, .failed: retry.fixedSize()
        case .newer: Button(tr("重建…")) { model.rebuild(row) }.controlSize(.large).fixedSize()
        }
    }
    private var progress: some View {
        let fraction = row.total.map { $0 > 0 ? min(1, Double(row.count) / Double($0)) : 0 } ?? 0
        return Capsule().fill(.quaternary).frame(width: 100, height: 5).overlay(alignment: .leading) { Capsule().fill(.quiet).frame(width: 100 * fraction) }
            .accessibilityElement().accessibilityLabel(tr("正在重建")).accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0)).locale(Words.locale)))
    }
    private var relink: some View { Button(tr("重新选择…")) { model.relink(row.id) }.controlSize(.large) }
    private var retry: some View { Button(tr("重试")) { model.refresh(row.id) }.controlSize(.large) }
    /// 几种原因都有时，一个按钮管不全，只能再试。
    @ViewBuilder private var unreadableButton: some View {
        let folders = row.unreadable?.folders ?? [], reasons = Set(folders.map(\.reason))
        if reasons == [.unauthorized] { Button(tr("去允许")) { model.allow() }.controlSize(.large) }
        else if reasons == [.forbidden] { Button(tr("在访达中显示")) { model.reveal(folders) }.controlSize(.large) }
        else { retry }
    }
    private func pause(_ name: String) -> some View {
        Button { model.setPaused(row.id, true) } label: { icon("pause") }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
    private var more: some View {
        Menu { menu } label: { icon("ellipsis") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .help(tr("更多")).accessibilityLabel(tr("「\(row.title)」更多"))
    }
    private func icon(_ name: String) -> some View { Image(systemName: name).font(.system(size: 13)).frame(width: 28, height: 28).contentShape(.rect) }

    /// 没有「更多」按钮的几行也能用右键打开它，否则读不了的目录就移除不掉。
    @ViewBuilder private var menu: some View {
        // 暂停着的、看不到的，点了也不会动。
        let isStill = !model.isLive || row.display == .paused
        Group {
            Button(tr("刷新"), systemImage: "arrow.clockwise") { model.refresh(row.id) }.disabled(isStill)
            Button(tr("在访达中显示"), systemImage: "folder") { model.reveal(row) }.disabled(row.path == nil || row.display == .missing)
            Button(tr("重建…"), systemImage: "arrow.uturn.backward") { model.rebuild(row) }.disabled(isStill || row.display.hidesResults)
            Divider()
            Button(tr("移除…"), systemImage: "trash", role: .destructive) { model.remove(row) }
        }.labelStyle(.titleAndIcon)   // 写在里面：写在 Menu 外面时 macOS 27 仍把图标藏起来
    }
}

enum FolderText {
    static func detail(_ row: RootStatus) -> String {
        let count = tr("\(row.count) 项")
        return switch row.display {
        case .denied, .missing: tr("结果已隐藏")
        // 库读不了，不知道有多少，不能写成 0 项。
        case .newer: ""
        case .full, .failed: row.count > 0 ? count : ""
        case .paused: tr("\(count)，可能过期")
        case .rebuilding: row.total.map { tr("\(row.count) / \($0) 项") } ?? count
        case .current: row.bytes > 0 ? tr("\(count)，\(size(row.bytes))") : count
        default: count
        }
    }
    static func unreadable(_ found: RootStatus.Unreadable?) -> String {
        guard let found, let first = found.folders.first else { return tr("有文件夹读不了") }
        return found.count > 1 ? tr("\(found.count) 个文件夹读不了") : tr("\(QuotedNames.text([FolderNames.title(of: first.path)]))读不了")
    }
    /// 悬停时先写整句，窗口窄时它会截断，再列出各在哪里。
    static func hover(_ found: RootStatus.Unreadable?) -> String { [unreadable(found), places(found)].filter { !$0.isEmpty }.joined(separator: "\n") }
    /// 各在哪里、为什么，一行一个。
    static func places(_ found: RootStatus.Unreadable?) -> String {
        (found?.folders ?? []).map { folder in
            let place = FolderNames.text(folder.path)
            return switch folder.reason {
            case .unauthorized: tr("\(place)：系统没允许")
            case .forbidden: tr("\(place)：没有权限")
            case .failed: tr("\(place)：磁盘出错")
            }
        }.joined(separator: "\n")
    }
    /// 目录恢复默认前的说明。
    /// - Parameter hasHome: 个人文件夹已经加过，留着原来的索引。
    static func restoring(_ dropped: [String], hasHome: Bool) -> String {
        hasHome ? tr("只留整个个人文件夹。\(few(dropped))的索引会删除，文件不受影响。") : tr("改为只查整个个人文件夹，会重新扫描。\(few(dropped))的索引会删除，文件不受影响。")
    }
    /// 至多列三个，其余写总数。
    private static func few(_ names: [String]) -> String {
        guard names.count > 3 else { return QuotedNames.text(names) }
        let first = names.prefix(3).map { QuotedNames.text([$0]) }.joined(separator: Words.language == .zhHans ? "" : ", ")
        return tr("\(first)等 \(names.count) 个")
    }
    /// 不到 1 MB 也写成「0.4 MB」，各行因此好比。
    static func size(_ bytes: Int64) -> String {
        bytes < 1_000_000 ? "\(max(0.1, (Double(bytes) / 100_000).rounded() / 10)) MB" : Words.size(bytes)
    }
    /// 「今天 9:20」「昨天 21:05」「12月20日」，不是今年的带年份。
    /// `locale` 只有测试才传。
    static func time(_ date: Date, now: Date = .now, calendar: Calendar = .current, locale: Locale = Words.locale) -> String {
        func text(_ style: Date.FormatStyle) -> String {
            var style = style
            style.calendar = calendar; style.timeZone = calendar.timeZone
            return Words.date(date, style, locale: locale)
        }
        var time: String {
            let parts = calendar.dateComponents([.hour, .minute], from: date), minute = parts.minute!
            // 24 小时制照原来的写法不补零，系统的写法是「09:20」。
            return [.zeroToTwentyThree, .oneToTwentyFour].contains(locale.hourCycle) ? "\(parts.hour!):\(minute < 10 ? "0" : "")\(minute)" : text(.dateTime.hour().minute())
        }
        if calendar.isDate(date, inSameDayAs: now) { return tr("今天 \(time)") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return tr("昨天 \(time)") }
        return text(calendar.isDate(date, equalTo: now, toGranularity: .year) ? .dateTime.month().day() : .dateTime.year().month().day())
    }
}
