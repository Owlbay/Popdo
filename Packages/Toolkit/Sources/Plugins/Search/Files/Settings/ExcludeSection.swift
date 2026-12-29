import Contracts
import Look
import SearchCommon
import SwiftUI
import Words

/// 「不查找」一组（画板 BaseSettingsSearch）：每条规则一个可去掉的标签，加号弹出编辑控件；内置规则收成末尾一行。
public struct ExcludeSection: View {
    @State private var model: FilesSettingsModel
    @State private var isEditing = false
    @State private var showsCaches = false
    public init(context: SettingsContext) { _model = State(initialValue: FilesSettingsModel(context: context)) }

    public var body: some View {
        CardGroup(tr("不查找")) {
            Flow(spacing: 8) { ForEach(model.excludes, id: \.self) { rule in ConditionTag(rule.title) { model.excludes.removeAll { $0 == rule } } } }
                .padding(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .topLeading)
            CachesRow(model: model) { showsCaches = true }
        } accessory: {
            if model.isRestorable { CardGroupRestoreButton { model.restore() } }
            CardGroupAddButton(tr("添加排除项")) { isEditing = true }
                .popover(isPresented: $isEditing, arrowEdge: .bottom) { ExcludePopover(rules: $model.excludes) }
        }
        .sheet(isPresented: $showsCaches) { CachesSheet(model: model) { showsCaches = false } }
        .id(FilesReveal.rulesAnchor)   // 从搜索面板跳来时页面滚到这里
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}

enum ExcludeText {
    /// 「不查找」恢复默认前的说明，只写真的会变的。
    static func restoring(removing own: [String], adding lost: [String], opensCaches: Bool) -> String {
        let parts = (own.isEmpty ? [] : [tr("去掉\(few(own))")]) + (lost.isEmpty ? [] : [tr("加回\(few(lost))")]) + (opensCaches ? [tr("打开全部开发缓存规则")] : [])
        return parts.joined(separator: tr("，")) + tr("。")
    }
    /// 至多列三个，其余写总数。
    private static func few(_ names: [String]) -> String {
        guard names.count > 3 else { return QuotedNames.text(names) }
        let first = names.prefix(3).map { QuotedNames.text([$0]) }.joined(separator: Words.language == .zhHans ? "" : ", ")
        return tr("\(first)等 \(names.count) 个")
    }
}

/// 加号弹出来的内容。
struct ExcludePopover: View {
    @Binding var rules: [ExcludeRule]
    var body: some View { ExcludeEditor(rules: $rules).padding(16).background(.page) }
}

/// 从左往右排，放不下换行；单个太宽时截到一行宽。
private struct Flow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(subviews, in: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(subviews, in: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
    private func frames(_ subviews: Subviews, in width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        return subviews.map { view in
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            defer { x += size.width + spacing; row = max(row, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}
