import AppKit
import Contracts
import Look
import SwiftUI
import Words

/// 「常用短语」功能页的「短语」卡片。
public struct PhrasesSection: View {
    @State private var model: PhrasesSettingsModel
    @FocusState private var isListFocused: Bool
    public init(context: SettingsContext) { _model = State(initialValue: PhrasesSettingsModel(context: context)) }
    init(model: PhrasesSettingsModel) { _model = State(initialValue: model) }

    public var body: some View {
        Group {
            if let problem = model.problem { bar(problem) } else { card }
        }
        .id(PhrasesReveal.anchor)   // 从搜索面板跳来时页面滚到这里
        .sheet(item: $model.draft) { PhraseSheet(model: model, draft: $0) }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    private func bar(_ problem: PhrasesSettingsModel.Problem) -> some View {
        WarningBar(problem == .tooNew ? tr("这些短语是新版 Popdo 存的") : tr("短语读不出来")) {
            Button(tr("在访达中显示")) { model.showInFinder() }
            if problem == .unreadable { Button(tr("重新开始…")) { Task { await model.startOver() } }.disabled(!model.isEnabled) }
        }
    }
    private var card: some View {
        CardGroup(tr("短语")) {
            if !model.rows.isEmpty {
                list
            } else if model.isLoaded {
                SettingsRow(.item, tr("还没有短语"), isDimmed: !model.isEnabled) {
                    Button(tr("新建…")) { model.openNew() }.controlSize(.large).disabled(!model.canEdit)
                }
            } else {
                Color.clear.frame(height: 44)
            }
        } accessory: {
            CardGroupAddButton(tr("新建短语")) { model.openNew() }.disabled(!model.canEdit)
        }
    }
    private var list: some View {
        VStack(spacing: 0) {
            ForEach(model.rows) { row in
                if row.id != model.rows.first?.id { Divider().padding(.horizontal, 14) }
                line(row)
            }
        }
        .focusable(model.isEnabled).focusEffectDisabled().focused($isListFocused)
        .onKeyPress(phases: [.down, .repeat]) { press in
            guard model.isEnabled else { return .ignored }
            switch press.key {
            case .upArrow: model.move(-1)
            case .downArrow: model.move(1)
            case .return, .space:
                guard press.phase == .down, model.selection != nil else { return .ignored }
                model.openSelected()
            default: return .ignored
            }
            return .handled
        }
        .accessibilityElement(children: .contain).accessibilityLabel(tr("短语"))
    }
    private func line(_ row: PhrasesSettingsModel.Row) -> some View {
        let isSelected = isListFocused && model.selection == row.id
        return HStack(spacing: 10) {
            Button { isListFocused = true; model.edit(row.id) } label: {
                HStack(spacing: 12) {
                    Text(row.name).font(.system(size: 13)).lineLimit(1).layoutPriority(1)
                        .foregroundStyle(model.isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet))
                    if let preview = row.preview { Text(preview).font(.system(size: 12)).foregroundStyle(.quiet).lineLimit(1) }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 38).contentShape(.rect)
            }
            .buttonStyle(.plain).focusable(false)
            Button { Task { await model.delete(row.id) } } label: {
                Image(systemName: "trash").font(.system(size: 12)).frame(width: 28, height: 28).contentShape(.rect(cornerRadius: 8))
            }
            .buttonStyle(.plain).help(tr("删除「\(row.name)」")).accessibilityLabel(tr("删除「\(row.name)」"))
        }
        .padding(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 8))
        .background { if isSelected { SelectedRowFill(isFocused: true).padding(2) } }
        .background { if isSelected { KeepVisible() } }
        .disabled(!model.isEnabled)
    }
}

/// 垫在键盘停着的那一行后面，让页面滚到看得见它。
private struct KeepVisible: NSViewRepresentable {
    final class View: NSView {
        override func layout() { super.layout(); if !bounds.isEmpty { scrollToVisible(bounds) } }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> View { View() }
    func updateNSView(_ view: View, context: Context) { view.needsLayout = true }
}
