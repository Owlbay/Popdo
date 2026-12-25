import Contracts
import Look
import SearchCommon
import SwiftUI

/// 「不查找」里的一行「开发缓存与构建产物」（画板 BaseSettingsSearch、BaseFolderStates）。
struct CachesRow: View {
    let model: FilesSettingsModel, open: () -> Void
    static let title = "开发缓存与构建产物"

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.title).font(.system(size: 13))
                if let detail { Text(detail).font(.system(size: 12)).monospacedDigit().foregroundStyle(.quiet) }
            }.lineLimit(1).accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if model.isChecking { StatusMark(.busy) }
            Button("管理…", action: open).controlSize(.large).accessibilityLabel("管理\(Self.title)")
        }
        .padding(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)).frame(minHeight: 50)
    }
    private var detail: String? {
        model.isChecking ? "正在核对" : model.deferral?.text ?? model.skippedTotal.map { "略过了 \($0.formatted()) 个文件夹" }
    }
}

/// 点「管理…」弹出来的（画板 BaseSettingsCaches）：十组各一个开关，点开看认哪些。
struct CachesSheet: View {
    let model: FilesSettingsModel, close: () -> Void
    @State private var opened: Set<CacheRule.Group> = []
    init(model: FilesSettingsModel, opened: Set<CacheRule.Group> = [], close: @escaping () -> Void) { self.model = model; _opened = State(initialValue: opened); self.close = close }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(CachesRow.title).font(.system(size: 15, weight: .semibold)).frame(minHeight: 21).accessibilityAddTraits(.isHeader)
            // 点开几组就比屏幕还高，只在卡片里滚，「完成」始终按得到。
            ScrollView {
                CardGroup {
                    ForEach(CacheRule.Group.allCases, id: \.self) { group in
                        CacheGroupRow(model: model, group: group, isOpen: Binding { opened.contains(group) } set: { if $0 { opened.insert(group) } else { opened.remove(group) } })
                    }
                }
            }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 520).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(minLength: 0); Button("完成", action: close).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }.controlSize(.large)
        }
        .padding(20).frame(width: 460).background(.page)
        .onExitCommand(perform: close)
    }
}
struct CacheGroupRow: View {
    let model: FilesSettingsModel, group: CacheRule.Group
    @Binding var isOpen: Bool
    private static let blocked = "你自己的规则也在挡它"

    var body: some View {
        let title = CacheRuleText.title(group), isOn = model.isOn(group), isBlocked = model.isStillBlocked(group)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button { isOpen.toggle() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(.quiet).frame(width: 13).frame(width: 16, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title).font(.system(size: 13))
                            if isBlocked { Text(Self.blocked).font(.system(size: 12)).foregroundStyle(.quiet) }
                        }
                        Spacer(minLength: 0)
                    }.frame(minHeight: 28).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityLabel("\(title)的规则").accessibilityValue((isOpen ? "已展开" : "已收起") + (isBlocked ? "，\(Self.blocked)" : ""))
                if let skipped = model.skipped(by: group) { Text("\(skipped.formatted()) 个").font(.system(size: 12)).monospacedDigit().foregroundStyle(.quiet) }
                Toggle(title, isOn: Binding { isOn } set: { model.set(group, $0) }).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }.frame(minHeight: isBlocked ? 50 : 40)
            if isOpen {
                VStack(alignment: .leading, spacing: 6) { ForEach(CacheRuleText.lines(group), id: \.self) { Text(CacheRuleText.wrapping($0)).accessibilityLabel($0) } }
                    .font(.system(size: 12)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                    .padding(EdgeInsets(top: 0, leading: 26, bottom: 12, trailing: 0))
            }
        }
        .padding(.horizontal, 14)
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}
