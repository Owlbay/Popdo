import Contracts
import SwiftUI

struct SearchView: View {
    let model: SearchModel
    let field: NSTextField
    let execute: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 20)).foregroundStyle(.secondary).accessibilityHidden(true)
                FieldHost(field: field).frame(height: 28)
                if model.isLoading { ProgressView().controlSize(.small).accessibilityLabel("正在搜索") }
            }
            .padding(.horizontal, 18).frame(height: 58)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            ForEach(model.failures, id: \.title) { failure in
                Label("\(failure.title)：\(Self.reason(failure.error))", systemImage: "exclamationmark.triangle")
                    .font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 6)
            }
            Divider()
            footer
        }
        .background(PanelBackground())
        .ignoresSafeArea()
    }

    @ViewBuilder private var content: some View {
        if model.isEmptyResult {
            ContentUnavailableView {
                Label("没有匹配「\(model.query)」的\(model.sources.map(\.title).joined(separator: "、"))", systemImage: "magnifyingglass")
            } description: {
                Text("换个说法，或清除后查看全部。")
            } actions: {
                Button("清除输入") { field.stringValue = ""; model.type("") }
            }
        } else {
            HStack(spacing: 0) {
                if model.isActionsOpen, let row = model.selected { actionList(row) } else { resultList }
                if !model.query.isEmpty || model.isActionsOpen, let row = model.selected {
                    Divider()
                    preview(row).frame(width: 230)
                }
            }
        }
    }

    private var resultList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.rows) { row in
                        SearchRow(symbol: row.item.symbol, title: row.item.title, note: row.unavailable ?? row.item.origin,
                                  trailing: row.item.shortcut, isSelected: row.id == model.selection, isEnabled: row.unavailable == nil) {
                            model.select(row.id)
                        } run: { model.select(row.id); execute() }
                    }
                }.padding(8)
            }
            .onChange(of: model.selection) { if let id = model.selection { proxy.scrollTo(id) } }
        }
        .accessibilityLabel("搜索结果")
    }
    private func actionList(_ row: SearchModel.Row) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("「\(row.item.title)」可以").font(.callout).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 6)
                ForEach(Array(row.item.actions.enumerated()), id: \.element.id) { offset, action in
                    SearchRow(symbol: action.symbol, title: action.title, note: "", trailing: offset == 0 ? "默认" : nil,
                              isSelected: offset == model.actionIndex, isEnabled: row.unavailable == nil) {
                        model.selectAction(action.id)
                    } run: { model.selectAction(action.id); execute() }
                }
            }.padding(8)
        }
        .accessibilityLabel("适用动作")
    }
    private func preview(_ row: SearchModel.Row) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: row.item.symbol).font(.system(size: 30)).foregroundStyle(.tint).accessibilityHidden(true)
            Text(row.item.title).font(.headline)
            ForEach(row.item.details, id: \.label) { detail in
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail.label).font(.caption).foregroundStyle(.secondary)
                    Text(detail.value).font(.callout)
                }.accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var footer: some View {
        HStack(spacing: 16) {
            if let row = model.selected {
                if let action = model.pending { hint("↩", action.title) } else { Text(model.unavailable ?? "") }
                Text([row.item.origin, row.item.shortcut ?? "未设快捷键"].joined(separator: " · ")).lineLimit(1)
            }
            Spacer()
            if model.isActionsOpen { hint("esc", "返回") } else {
                if model.pending != nil { hint("⌘K", "动作") }
                hint("esc", "收起")
            }
        }
        .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 18).frame(height: 38)
    }
    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Text(key).fontWeight(.medium).padding(.horizontal, 5).padding(.vertical, 1)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            Text(text)
        }.accessibilityElement(children: .combine)
    }
    /// 面板里只需要一句话；需要授权、需要配置等有后续操作的失败在执行时由 `FailureNotice` 处理。
    private static func reason(_ error: ActionError) -> String {
        switch error {
        case .failed(_, let message), .needsSetup(let message): message
        case .needsPermission(let permission): "需要允许「\(permission.title)」"
        default: "暂时无法搜索"
        }
    }
}

private struct SearchRow: View {
    let symbol: String, title: String, note: String, trailing: String?
    let isSelected: Bool, isEnabled: Bool
    let select: () -> Void, run: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 22).accessibilityHidden(true)
            Text(title).strikethrough(!isEnabled).lineLimit(1)
            Text(note).font(.callout).opacity(0.7).lineLimit(1)
            Spacer(minLength: 8)
            if let trailing { Text(trailing).font(.callout).opacity(0.7) }
        }
        .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 10).frame(height: 36)
        // 选中项除底色外还有描边，提高对比度时仍能一眼认出。
        .background { if isSelected { RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .selectedContentBackgroundColor)).strokeBorder(.white.opacity(0.25)) } }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture(count: 2).onEnded(run))
        .simultaneousGesture(TapGesture().onEnded(select))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, run)
    }
}

/// 输入框由面板持有：聚焦、按键与输入法都直接走 AppKit，不经 SwiftUI 的焦点系统。
private struct FieldHost: NSViewRepresentable {
    let field: NSTextField
    func makeNSView(context: Context) -> NSTextField { field }
    func updateNSView(_ view: NSTextField, context: Context) {}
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
