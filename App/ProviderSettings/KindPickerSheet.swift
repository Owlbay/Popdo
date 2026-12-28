import AppWords
import ExternalRequests
import Look
import Providers
import SwiftUI

/// 挂在设置窗上的那张：先选类型，再填。
struct ProviderSheet: View {
    let model: ProviderSettingsModel, sheet: ProviderSettingsModel.Sheet
    var body: some View {
        Group { if let form = sheet.form { ProviderFormSheet(form: form) } else { KindPickerSheet(model: model, sheet: sheet) } }.background(.page)
    }
}

/// 「添加服务」：选一种类型（画板 LangAddForms「选择类型」）。
struct KindPickerSheet: View {
    let model: ProviderSettingsModel
    @Bindable var sheet: ProviderSettingsModel.Sheet
    @FocusState private var isFocused: Bool

    var body: some View {
        FormSheet(tr("添加服务")) {
            VStack(spacing: 2) { ForEach(sheet.kinds, content: row) }
                .padding(.horizontal, -8)
                .focusable().focusEffectDisabled().focused($isFocused)
                .onKeyPress(.upArrow) { move(-1) }.onKeyPress(.downArrow) { move(1) }
                .accessibilityElement(children: .contain).accessibilityLabel(tr("类型"))
        } footer: {
            Spacer(minLength: 0)
            Button(tr("取消"), action: model.close).keyboardShortcut(.cancelAction)
            Button(tr(key: .init("step.continue", defaultValue: "继续", comment: "进入下一步")), action: model.proceed).keyboardShortcut(.defaultAction).disabled(sheet.kind == nil)
        }
        .onAppear { isFocused = true }
    }
    private func row(_ kind: ProviderKind) -> some View {
        let isSelected = sheet.kind == kind.id
        return HStack(spacing: 10) {
            Image(systemName: kind.symbol).font(.system(size: 14)).frame(width: 18).accessibilityHidden(true)
            Text(kind.title).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
            HStack(spacing: 7) { ForEach(kind.uses, id: \.self) { Image(systemName: $0.symbol).font(.system(size: 12)).frame(width: 15) } }
                .foregroundStyle(isSelected ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : AnyShapeStyle(.quiet))
        }
        .foregroundStyle(isSelected ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : AnyShapeStyle(.primary))
        .padding(.horizontal, 12).frame(height: 40)
        .background { if isSelected { RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .selectedContentBackgroundColor)) } }
        .contentShape(.rect)
        .onTapGesture(count: 2) { sheet.kind = kind.id; model.proceed() }
        .simultaneousGesture(TapGesture().onEnded { sheet.kind = kind.id; isFocused = true })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("\(kind.title)，用于\(Words.list(kind.uses.map(\.title)).spacedBefore)"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { sheet.kind = kind.id }
    }
    private func move(_ step: Int) -> KeyPress.Result {
        let ids = sheet.kinds.map(\.id), index = ids.firstIndex { $0 == sheet.kind } ?? 0
        sheet.kind = ids.isEmpty ? nil : ids[min(max(index + step, 0), ids.count - 1)]
        return .handled
    }
}
