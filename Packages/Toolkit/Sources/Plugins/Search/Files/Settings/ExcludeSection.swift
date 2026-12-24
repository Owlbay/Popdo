import AppKit
import Contracts
import Look
import SearchCommon
import SwiftUI

/// 「不查找」一组（画板 BaseSettingsSearch）：每条规则一个可去掉的标签，加号弹出编辑控件。
public struct ExcludeSection: View {
    @State private var model: FilesSettingsModel
    @State private var isEditing = false
    public init(context: SettingsContext) { _model = State(initialValue: FilesSettingsModel(context: context)) }

    public var body: some View {
        CardGroup("不查找") {
            Flow(spacing: 8) { ForEach(model.excludes, id: \.self) { rule in RuleTag(title: rule.title) { model.excludes.removeAll { $0 == rule } } } }
                .padding(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .topLeading)
        } accessory: {
            CardGroupAddButton("添加排除项") { isEditing = true }
                .popover(isPresented: $isEditing, arrowEdge: .bottom) { ExcludeEditor(rules: $model.excludes).padding(16) }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}

private struct RuleTag: View {
    /// 与键帽同一个底色；`Look` 没有公开它。
    private static let fill = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0x39 / 255, green: 0x39 / 255, blue: 0x3C / 255, alpha: 1) : NSColor(srgbRed: 0xEC / 255, green: 0xEC / 255, blue: 0xEA / 255, alpha: 1)
    })
    let title: String, remove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9)).foregroundStyle(.secondary).frame(width: 15, height: 15).contentShape(.rect) }
                .buttonStyle(.plain).help("去掉「\(title)」").accessibilityLabel("去掉「\(title)」")
        }
        .padding(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 6)).frame(height: 26)
        .background(Self.fill, in: .rect(cornerRadius: 7))
    }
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
