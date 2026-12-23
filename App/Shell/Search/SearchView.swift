import Contracts
import Look
import SwiftUI

/// 面板各部分的尺寸。视图照它画，面板照它算高度，两边必须一致。
@MainActor enum SearchLayout {
    static let width: CGFloat = 680, input: CGFloat = 60, footer: CGFloat = 38, preview: CGFloat = 250
    static let padding: CGFloat = 8, failure: CGFloat = 44, failureGap: CGFloat = 4, empty: CGFloat = 150
    static let actionsWidth: CGFloat = 236, action: CGFloat = 28, actionsPadding: CGFloat = 6
    /// 内容区上限，正好 8 个单行。
    static let maxContent: CGFloat = 368
    static let maxHeight = input + maxContent + footer

    static func row(_ item: SearchItem) -> CGFloat { item.subtitle == nil ? 44 : 50 }
    static func hasFooter(_ model: SearchModel) -> Bool { model.status != nil || model.hasMoreActions }
    static func height(of model: SearchModel) -> CGFloat { input + content(of: model) + (hasFooter(model) ? footer : 0) }

    static func content(of model: SearchModel) -> CGFloat {
        if model.isEmptyResult { return empty }
        var blocks = model.rows.map { row($0.item) }
        if !model.failures.isEmpty { blocks.append(CGFloat(model.failures.count) * (failure + failureGap) - (model.rows.isEmpty ? failureGap : 0)) }
        guard !blocks.isEmpty else { return 0 }
        var height = blocks.reduce(padding * 2, +)
        if model.isActionsOpen, let selected = model.selected, let first = model.rows.first {
            // 浮层整个放得下，并从第一行下面开始，免得盖住最常选中的那一行。
            let actions = CGFloat(selected.item.actions.count) * action + actionsPadding * 2
            height = max(height, padding + row(first.item) + 13 + actions + padding)
        }
        if model.selected?.item.hasPreview == true { height = max(height, 300) }
        return min(height, maxContent)
    }
}

struct SearchView: View {
    let model: SearchModel
    let field: NSTextField
    let execute: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // 输入框始终在这一处：移出再放回会丢焦点，也会丢输入法正在组的词。
            HStack(spacing: 13) {
                Image(systemName: "magnifyingglass").font(.system(size: 18)).frame(width: 22).foregroundStyle(.secondary).accessibilityHidden(true)
                FieldHost(field: field).frame(height: 28)
                if model.isLoading { ProgressView().controlSize(.small).frame(width: 18, height: 18).accessibilityLabel("正在查找") }
            }
            .padding(.horizontal, 20).frame(height: SearchLayout.input)
            content.frame(maxWidth: .infinity, maxHeight: .infinity).overlay(alignment: .top) { Divider() }
            if SearchLayout.hasFooter(model) { footer }
        }
        .background(PanelBackground())
        .ignoresSafeArea()
    }

    @ViewBuilder private var content: some View {
        if model.isEmptyResult {
            VStack(spacing: 16) {
                Text("没有结果").font(.system(size: 15)).foregroundStyle(.secondary)
                Button("清除输入") { field.stringValue = ""; model.type("") }.buttonStyle(.borderedProminent).controlSize(.large)
            }
        } else {
            HStack(spacing: 0) {
                resultList
                if let row = model.selected, row.item.hasPreview {
                    Divider()
                    preview(row).frame(width: SearchLayout.preview)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if model.isActionsOpen, let row = model.selected { actionList(row).padding(.trailing, 12).padding(.bottom, SearchLayout.padding) }
            }
        }
    }

    private var resultList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        SearchRow(row: row, isSelected: row.id == model.selection) { model.select(row.id) } run: { model.select(row.id); execute() }
                    }
                    if !model.failures.isEmpty { failureList.padding(.top, model.rows.isEmpty ? 0 : SearchLayout.failureGap) }
                }
                .padding(.horizontal, SearchLayout.padding)
                // 撑满内容区，点空白处也收起浮层。
                .frame(minHeight: max(0, SearchLayout.content(of: model) - SearchLayout.padding * 2), alignment: .top).contentShape(Rectangle())
                .onTapGesture { _ = model.back() }
            }
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.vertical, SearchLayout.padding, for: .scrollContent)   // 滚到首行、末行时留白也在
            .onChange(of: model.selection) { reveal(proxy) }
            // 结果到的时候面板可能还是矮的，那时滚动会滚过头，长高后要再滚一次。
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in reveal(proxy) }
        }
        .accessibilityLabel("搜索结果")
    }
    private func reveal(_ proxy: ScrollViewProxy) { if let id = model.selection { proxy.scrollTo(id) } }
    private var failureList: some View {
        VStack(spacing: SearchLayout.failureGap) {
            ForEach(model.failures, id: \.id) { failure in
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 14)).frame(width: 17).foregroundStyle(.warning).accessibilityHidden(true)
                    Text("\(failure.title)：\(Self.reason(failure.error))").font(.system(size: 13)).lineLimit(2)
                    Spacer(minLength: 0)
                    Button("重试") { model.retry(failure.id) }.controlSize(.large).accessibilityLabel("重试\(failure.title)")
                }
                .padding(.leading, 14).padding(.trailing, 8).frame(height: SearchLayout.failure)
                .background(.warningFill, in: .rect(cornerRadius: 9))
            }
        }
    }
    private func actionList(_ row: SearchModel.Row) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(row.item.actions.enumerated()), id: \.element.id) { offset, action in
                ActionRow(action: action, isDefault: offset == 0, isSelected: offset == model.actionIndex, isEnabled: row.unavailable == nil) {
                    model.selectAction(action.id)
                } run: { model.selectAction(action.id); execute() }
            }
        }
        .padding(SearchLayout.actionsPadding).frame(width: SearchLayout.actionsWidth)
        .background {
            // 底板略微透明，底下正好压着列表里的字，先垫一层实色。
            RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor))
            Plate()
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("「\(row.item.title)」的动作")
    }
    private func preview(_ row: SearchModel.Row) -> some View {
        VStack(spacing: 7) {
            ForEach(row.item.details, id: \.label) { detail in
                HStack {
                    Text(detail.label).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(detail.value)
                }.accessibilityElement(children: .combine)
            }
        }
        .font(.system(size: 12)).padding(20).frame(maxHeight: .infinity, alignment: .top)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let status = model.status { Text(status).lineLimit(1) }
            Spacer(minLength: 0)
            if model.hasMoreActions {
                HStack(spacing: 8) { KeyCap("⌘K").foregroundStyle(.primary); Text("更多动作") }.accessibilityElement(children: .combine)
            }
        }
        .font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: SearchLayout.footer)
        .overlay(alignment: .top) { Divider() }
    }
    /// 面板里只需要一句话；需要授权、需要配置等有后续操作的失败在执行时由 `FailureNotice` 处理。
    private static func reason(_ error: ActionError) -> String {
        switch error {
        case .failed(_, let message), .needsSetup(let message): message
        case .needsPermission(let permission): "需要「\(permission.title)」权限"
        default: "暂时无法搜索"
        }
    }
}

private struct SearchRow: View {
    let row: SearchModel.Row, isSelected: Bool
    let select: () -> Void, run: () -> Void

    var body: some View {
        let item = row.item, isDimmed = item.isDimmed || row.unavailable != nil
        HStack(spacing: 12) {
            Image(systemName: item.symbol).font(.system(size: 15)).frame(width: 19)
            if let subtitle = item.subtitle {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.system(size: 14))
                    Text(subtitle).font(.system(size: 12)).selectable(isSelected, .secondary)
                }.lineLimit(1)
            } else {
                Text(item.title).font(.system(size: 15)).lineLimit(1).layoutPriority(1)
                if row.isAmbiguous { Text(item.origin).font(.system(size: 13)).selectable(isSelected, .secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if let shortcut = item.shortcut { Text(shortcut).font(.system(size: 13)).tracking(1).selectable(isSelected, .secondary).fixedSize() }
            ForEach(item.accessories, id: \.self) { accessory in
                switch accessory {
                case .text(let text): Text(text).font(.system(size: 12)).selectable(isSelected, .secondary).fixedSize()
                case .symbol(let symbol, _): Image(systemName: symbol).font(.system(size: 11)).frame(width: 14).selectable(isSelected, .secondary)
                case .button(let title): Button(title, action: run).controlSize(.large).fixedSize()
                }
            }
        }
        .selectable(isSelected, isDimmed ? .secondary : .primary)
        .padding(.horizontal, 12).frame(height: SearchLayout.row(item))
        .selection(isSelected, radius: 9)
        .choosable(select: select, run: run)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(row.spokenDetail)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, run)
    }
}
private struct ActionRow: View {
    let action: SearchItem.Action, isDefault: Bool, isSelected: Bool, isEnabled: Bool
    let select: () -> Void, run: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: action.symbol).font(.system(size: 13)).frame(width: 16)
            Text(action.title).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 0)
            if isDefault { Text("⏎").font(.system(size: 12)).selectable(isSelected, .secondary) }
        }
        .selectable(isSelected, isEnabled ? .primary : .secondary)
        .padding(.horizontal, 10).frame(height: SearchLayout.action)
        .selection(isSelected, radius: 6)
        .choosable(select: select, run: run)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(action.title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, run)
    }
}
extension View {
    /// 选中时一律用系统的选中文字色，否则用给定的颜色。
    fileprivate func selectable(_ isSelected: Bool, _ style: HierarchicalShapeStyle) -> some View {
        foregroundStyle(isSelected ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : AnyShapeStyle(style))
    }
    fileprivate func selection(_ isSelected: Bool, radius: CGFloat) -> some View {
        background(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: radius)).contentShape(Rectangle())
    }
    /// 单击选中，双击执行。
    fileprivate func choosable(select: @escaping () -> Void, run: @escaping () -> Void) -> some View {
        simultaneousGesture(TapGesture(count: 2).onEnded(run)).simultaneousGesture(TapGesture().onEnded(select))
    }
}

/// 输入框由面板持有：聚焦、按键与输入法都直接走 AppKit，不经 SwiftUI 的焦点系统。
private struct FieldHost: NSViewRepresentable {
    let field: NSTextField
    func makeNSView(context: Context) -> NSTextField { field }
    func updateNSView(_ view: NSTextField, context: Context) {}
}
/// ⌘K 浮层的底板。
private struct Plate: NSViewRepresentable {
    func makeNSView(context: Context) -> FloatingPlate { FloatingPlate() }
    func updateNSView(_ view: FloatingPlate, context: Context) {}
}
private struct PanelBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .menu
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
