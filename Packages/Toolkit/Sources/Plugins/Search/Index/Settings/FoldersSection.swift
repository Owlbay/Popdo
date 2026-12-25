import AppKit
import Contracts
import Look
import SearchCommon
import SwiftUI

/// 「目录」一组（画板 BaseSettingsSearch、BaseFolderStates）：每个已添加的目录一行，加号弹「添加目录」。
public struct FoldersSection: View {
    @State private var model: FoldersModel
    public init(context: SettingsContext) { self.init(FoldersModel(context: context)) }
    init(_ model: FoldersModel) { _model = State(initialValue: model) }

    public var body: some View {
        CardGroup("目录") {
            if model.rows.isEmpty { SettingsRow(.item, "没有添加目录", isDimmed: true) { EmptyView() } }
            ForEach(model.rows) { FolderRow(row: $0, model: model) }
        } accessory: {
            CardGroupAddButton("添加目录") { model.add() }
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

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: row.symbol).font(.system(size: 13)).frame(width: 17).foregroundStyle(.quiet).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).font(.system(size: 13)).truncationMode(.middle)
                if case let detail = FolderText.detail(row), !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(.quiet) }
            }
            .lineLimit(1).accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            HStack(spacing: 10) { trailing }.fixedSize(horizontal: row.display != .unreadable, vertical: true)   // 写着文件夹名称的可能很长，要让它截短
        }
        .padding(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)).frame(minHeight: 50)
        .contentShape(.rect).contextMenu { menu }
    }

    @ViewBuilder private var trailing: some View {
        switch row.display {
        case .offline: StatusMark(.warning, "磁盘未连接"); more
        case .denied: StatusMark(.warning, "无权访问"); relink
        case .missing: StatusMark(.warning, "目录不见了"); relink
        case .paused:
            Button { model.setPaused(row.id, false) } label: { Label("继续", systemImage: "play") }.controlSize(.large)
            more
        case .deferred(let reason): StatusMark(.normal, reason.text); more
        case .scanning: StatusMark(.busy); pause("暂停扫描"); more
        case .rebuilding: progress; pause("暂停重建"); more
        case .checking: StatusMark(.busy, "正在核对改动"); more
        case .unreadable:
            let places = FolderText.places(row.unreadable)
            StatusMark(.failure, FolderText.unreadable(row.unreadable)).truncationMode(.middle).accessibilityHint(places)
                .overlay { Color.clear.contentShape(.rect).help(places) }   // 标记自己的提示只有那一句，盖住它
            unreadableButton.fixedSize()
            more
        case .full: StatusMark(.failure, "磁盘已满，索引停了"); retry
        case .failed: StatusMark(.failure, "索引写不进去"); retry
        case .newer:
            StatusMark(.failure, "索引来自新版本")
            Button("重建…") { model.rebuild(row) }.controlSize(.large)
        case .current:
            if let date = row.checkedAt { StatusMark(.normal, FolderText.time(date)).help("上次检查") }
            more
        }
    }
    private var progress: some View {
        let fraction = row.total.map { $0 > 0 ? min(1, Double(row.count) / Double($0)) : 0 } ?? 0
        return Capsule().fill(.quaternary).frame(width: 100, height: 5).overlay(alignment: .leading) { Capsule().fill(.quiet).frame(width: 100 * fraction) }
            .accessibilityElement().accessibilityLabel("正在重建").accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
    }
    private var relink: some View { Button("重新选择…") { model.relink(row.id) }.controlSize(.large) }
    private var retry: some View { Button("重试") { model.refresh(row.id) }.controlSize(.large) }
    /// 几种原因都有时，一个按钮管不全，只能再试。
    @ViewBuilder private var unreadableButton: some View {
        let folders = row.unreadable?.folders ?? [], reasons = Set(folders.map(\.reason))
        if reasons == [.unauthorized] { Button("去允许") { model.allow() }.controlSize(.large) }
        else if reasons == [.forbidden] { Button("在访达中显示") { model.reveal(folders) }.controlSize(.large) }
        else { retry }
    }
    private func pause(_ name: String) -> some View {
        Button { model.setPaused(row.id, true) } label: { icon("pause") }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
    private var more: some View {
        Menu { menu } label: { icon("ellipsis") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .help("更多").accessibilityLabel("「\(row.title)」更多")
    }
    private func icon(_ name: String) -> some View { Image(systemName: name).font(.system(size: 13)).frame(width: 28, height: 28).contentShape(.rect) }

    /// 没有「更多」按钮的几行也能用右键打开它，否则读不了的目录就移除不掉。
    @ViewBuilder private var menu: some View {
        // 暂停着的、看不到的，点了也不会动。
        let isStill = !model.isLive || row.display == .paused
        Group {
            Button("刷新", systemImage: "arrow.clockwise") { model.refresh(row.id) }.disabled(isStill)
            Button("在访达中显示", systemImage: "folder") { model.reveal(row) }.disabled(row.path == nil || row.display == .missing)
            Button("重建…", systemImage: "arrow.uturn.backward") { model.rebuild(row) }.disabled(isStill || row.display.hidesResults)
            Divider()
            Button("移除…", systemImage: "trash", role: .destructive) { model.remove(row) }
        }.labelStyle(.titleAndIcon)   // 写在里面：写在 Menu 外面时 macOS 27 仍把图标藏起来
    }
}

enum FolderText {
    static func detail(_ row: RootStatus) -> String {
        let count = "\(row.count.formatted()) 项"
        return switch row.display {
        case .denied, .missing: "结果已隐藏"
        // 库读不了，不知道有多少，不能写成 0 项。
        case .newer: ""
        case .full, .failed: row.count > 0 ? count : ""
        case .paused: count + "，可能过期"
        case .rebuilding: row.total.map { "\(row.count.formatted()) / \($0.formatted()) 项" } ?? count
        case .current: row.bytes > 0 ? count + "，" + size(row.bytes) : count
        default: count
        }
    }
    static func unreadable(_ found: RootStatus.Unreadable?) -> String {
        guard let found, let first = found.folders.first else { return "有文件夹读不了" }
        return found.count > 1 ? "\(found.count.formatted()) 个文件夹读不了" : "「\(FolderNames.steps(first.path).last?.title ?? first.path)」读不了"
    }
    /// 悬停时列出来的，一行一个。
    static func places(_ found: RootStatus.Unreadable?) -> String {
        (found?.folders ?? []).map { folder in
            let place = FolderNames.text(folder.path)
            return switch folder.reason {
            case .unauthorized: "\(place)：系统没允许"
            case .forbidden: "\(place)：没有权限"
            case .failed: "\(place)：磁盘出错"
            }
        }.joined(separator: "\n")
    }
    /// 不到 1 MB 也写成「0.4 MB」，各行因此好比。
    static func size(_ bytes: Int64) -> String {
        bytes < 1_000_000 ? "\(max(0.1, (Double(bytes) / 100_000).rounded() / 10)) MB" : bytes.formatted(.byteCount(style: .file).locale(Locale(identifier: "zh-Hans")))
    }
    /// 「今天 9:20」「昨天 21:05」「12月20日」，不是今年的带年份。
    static func time(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date), minute = parts.minute!
        let time = "\(parts.hour!):\(minute < 10 ? "0" : "")\(minute)"
        if calendar.isDate(date, inSameDayAs: now) { return "今天 \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "昨天 \(time)" }
        return (parts.year == calendar.component(.year, from: now) ? "" : "\(parts.year!)年") + "\(parts.month!)月\(parts.day!)日"
    }
}
