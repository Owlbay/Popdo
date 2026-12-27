import ActivityLedger
import AppKit
import AppWords
import Contracts
import Look
import SwiftUI

/// 设置里的「正在运行」页（画板 BaseRunning、BaseRunningEmpty）。
struct RunningPage: View {
    /// 归页面所有：换页或关窗后连同订阅一起没了。
    @State private var model: RunningModel
    init(model: RunningModel) { _model = State(initialValue: model) }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(tr("正在运行"))
            if model.rows.isEmpty {
                Text(tr("没有任务")).font(.system(size: 14)).foregroundStyle(.quiet)
                    .frame(maxWidth: .infinity, maxHeight: 380).padding(.top, 4)
            } else {
                ScrollView {
                    VStack(spacing: cardGroupSpacing) {
                        ForEach(ActivityRow.Group.allCases, id: \.self) { group in
                            let rows = model.rows.filter { $0.group == group }
                            if !rows.isEmpty { CardGroup(group.title) { ForEach(rows) { line($0) } } }
                        }
                    }
                    .padding(EdgeInsets(top: 4, leading: 24, bottom: 24, trailing: 24))
                }
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        // 从编辑窗口、贴图回到设置窗。
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in model.read() }
    }

    private func line(_ row: ActivityRow) -> some View {
        let isRecording = row.mark == .recording
        return SettingsRow(.item, row.title, symbol: isRecording ? nil : row.symbol) {
            if row.mark == .spinner { ProgressView().controlSize(.small).accessibilityLabel(tr("进行中")) }
            ForEach(row.buttons, id: \.button) { labeled in
                Button { Task { await model.press(labeled.button, in: row) } } label: {
                    HStack(spacing: 6) {
                        if !labeled.symbol.isEmpty { Image(systemName: labeled.symbol).font(.system(size: 10)).frame(width: 14) }
                        Text(labeled.title)
                    }
                }
                .controlSize(.large).fixedSize()
                .disabled(model.acting.contains(row.id))
                .accessibilityLabel(spokenButton(labeled.title, for: row.title))
            }
        } detail: { detail(row) }
        .lineLimit(1).truncationMode(.middle)
        // 红点占的是图标的位置，名称与别的行对齐。
        .padding(.leading, isRecording ? 27 : 0)
        .overlay(alignment: .leading) {
            if isRecording { Circle().fill(.failure).frame(width: 9, height: 9).frame(width: 17).padding(.leading, 14).accessibilityLabel(tr("录制中")) }
        }
    }
    @ViewBuilder private func detail(_ row: ActivityRow) -> some View {
        // 停不下来的原因先折成两行，还放不下从末尾截：开头才说得出是什么事。
        if case .release = row.id, row.mark == .warning { FaultText(row.detail ?? "", lines: 2).truncationMode(.tail) }
        else if row.mark == .warning { StatusMark(.warning, row.detail ?? "") }
        // 窗口最窄时中间会截掉，悬停看得到。正文旁白已念过，悬停的不再念。
        else if let clock = row.clock { ClockText(clock: clock, detail: row.detail).help(row.detail ?? "").accessibilityHint("") }
        // 文件名再长，也要看得见「没有保存」。
        else if let detail = row.detail { Text(detail).monospacedDigit().fixedSize(horizontal: row.group == .kept, vertical: false) }
    }
}
extension ActivityRow.Group {
    fileprivate var title: String { switch self { case .running: tr("进行中"); case .standing: tr("一直开着"); case .kept: tr("留着的内容") } }
}
/// 行尾按钮的旁白名：同样的字在几行里都有，要带上是哪一行的。
func spokenButton(_ title: String, for name: String) -> String {
    // 这两个英文后面不能直接跟名称，各写一整句。
    if title == tr("重试") { return tr("重试「\(name)」") }
    if title == tr("完成") { return tr("完成「\(name)」") }
    let bare = title.withoutEllipsis
    return bare == title ? tr("\(title)「\(name)」") : tr("\(bare)「\(name)」…")
}

/// 会话的计时。只有正在走的那一段每秒跳一次，页面不显示时随视图一起没有。
struct ClockText: View {
    let clock: SessionClock, detail: String?
    var body: some View {
        if let since = clock.runningSince {
            // 从整秒的地方起跳，晚一点点，免得还差几微秒时算成上一秒。
            let past = clock.elapsed + (.now - since)
            TimelineView(.periodic(from: .now - past / .seconds(1) + 0.02, by: 1)) { _ in text(clock.elapsed + (.now - since)) }
        } else { text(clock.elapsed) }
    }
    private func text(_ elapsed: Duration) -> some View {
        Text(detail.map { tr("\(Self.text(elapsed))，\($0)") } ?? Self.text(elapsed)).monospacedDigit()
    }
    static func text(_ elapsed: Duration) -> String { Words.clock(elapsed) }
}
