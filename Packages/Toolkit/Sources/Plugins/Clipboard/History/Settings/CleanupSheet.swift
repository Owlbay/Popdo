import Contracts
import Look
import Observation
import SwiftUI
import Words

/// 清理面板的条件与预览。预览到的那一份就是删除的依据。
@MainActor @Observable final class CleanupModel: Identifiable {
    /// 打开时一个类型都不勾：预先勾好等于一点就删掉几年的文字。
    var cleanup = Cleanup() { didSet { if cleanup != oldValue { preview() } } }
    /// nil 是还没数出来，或一个类型都没勾。
    private(set) var plan: CleanupPlan?

    private let desk: @MainActor () -> HistoryDesk, onFailure: @MainActor (ActionError) -> Void
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var isMissed = false
    @ObservationIgnored private var isClosed = false

    /// - Parameter onFailure: 数不出来，等也没用。
    init(_ desk: @escaping @MainActor () -> HistoryDesk, onFailure: @escaping @MainActor (ActionError) -> Void) { self.desk = desk; self.onFailure = onFailure }
    /// 窗口没说一声就没了的话，关着时留着的库也要关上。
    isolated deinit { close() }

    private func preview() {
        asked += 1
        plan = nil; isMissed = false
        guard !cleanup.kinds.isEmpty, !isClosed else { return }
        let number = asked, cleanup = cleanup, desk = desk
        Task { [weak self] in
            // 还没轮到就换了条件或收起了：收起之后再去开库，就没人关了。
            guard self?.asked == number else { return }
            do throws(ActionError) {
                let plan = try await desk().preview(cleanup)
                if let self, asked == number { self.plan = plan }
            } catch {
                guard let self, asked == number else { return }
                if case .failed = error { onFailure(error) } else { isMissed = true }
            }
        }
    }
    /// 组件正好在开关，那一次没数成；状态变了再数。
    func retry() { if isMissed { preview() } }
    /// 收起。可以重复调。
    func close() {
        guard !isClosed else { return }
        isClosed = true; asked += 1; plan = nil
        desk().endPreview()
    }
}

/// 「清理剪贴板历史」（画板 ClipCleanup、ClipCleanupStates）。它本身就是确认，不再问第二次。
struct CleanupSheet: View {
    @Bindable var model: CleanupModel
    let hasFavorites: Bool, delete: () -> Void, cancel: () -> Void

    var body: some View {
        let count = model.plan?.count ?? 0
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("清理剪贴板历史")).font(.system(size: 15, weight: .semibold)).frame(minHeight: 21).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 12) {
                row(tr("类型")) {
                    HStack(spacing: 16) {
                        ForEach(HistoryKind.allCases, id: \.self) { kind in
                            Toggle(kind.title, isOn: Binding { model.cleanup.kinds.contains(kind) } set: { if $0 { model.cleanup.kinds.insert(kind) } else { model.cleanup.kinds.remove(kind) } })
                        }
                    }
                }
                row(tr("复制于")) { picker(tr("复制于"), $model.cleanup.olderThanDays, Policy.days) { tr("\(RowText.days($0))以前") } }
                row(tr("大小")) { picker(tr("大小"), $model.cleanup.largerThanMegabytes, [1, 10, 50]) { tr("大于 \(RowText.capacity($0))") } }
                if hasFavorites { row(starred) { Toggle(tr("也删除"), isOn: $model.cleanup.includesFavorites).accessibilityLabel(tr("收藏的也删除")) } }
            }.toggleStyle(.checkbox)
            VStack(alignment: .leading, spacing: 3) {
                if let plan = model.plan {
                    if plan.count == 0 { Text(tr("没有符合的记录")).foregroundStyle(.quiet) } else {
                        Text(tr("腾出 \(RowText.size(plan.bytes))，删除后无法找回")).fontWeight(.medium).monospacedDigit()
                        if model.cleanup.kinds.contains(.files) { Text(tr("文件只删记录，不删原件")).font(.system(size: 12)).foregroundStyle(.quiet) }
                    }
                }
            }.frame(minHeight: 40)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button(tr("取消"), action: cancel).keyboardShortcut(.cancelAction)
                // 不配回车：清掉的找不回来。⌫ 实际送来的是 U+007F，写 `.delete`（U+0008）时真键盘按了没反应。
                Button(action: delete) { Text(count > 0 ? tr("删除 \(count) 条") : tr("删除")).monospacedDigit().foregroundStyle(.failure).opacity(count > 0 ? 1 : 0.45) }
                    .keyboardShortcut("\u{7F}", modifiers: .command).disabled(count == 0).help("⌘⌫")
            }.controlSize(.large)
        }
        .font(.system(size: 13)).padding(20).frame(width: 440).background(.page)
    }
    private var starred: String { tr(key: .init("clip.starred", defaultValue: "收藏", comment: "这一条已收藏")) }
    private func row(_ name: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 12) {
            widest(name, among: [tr("类型"), tr("复制于"), tr("大小"), starred], min: 52, alignment: .leading) { Text($0).foregroundStyle(.quiet) }
            control()
        }.frame(minHeight: 28)
    }
    private func picker(_ name: String, _ value: Binding<Int?>, _ steps: [Int], _ title: @escaping (Int) -> String) -> some View {
        Picker(name, selection: value) {
            Text(tr(key: .init("cleanup.any", defaultValue: "不限", comment: "清理的条件：什么时间、多大都算"))).tag(Int?.none)
            ForEach(steps, id: \.self) { Text(title($0)).tag(Int?.some($0)) }
        }.popUp(width: 150)
    }
}
extension View {
    /// 一样宽的弹出按钮。新系统默认只有字那么宽，几个排在一起左边对不齐。
    @ViewBuilder func popUp(width: CGFloat) -> some View {
        let button = labelsHidden().pickerStyle(.menu)
        if #available(macOS 26, *) { button.buttonSizing(.flexible).frame(width: width) } else { button.frame(width: width) }
    }
}
