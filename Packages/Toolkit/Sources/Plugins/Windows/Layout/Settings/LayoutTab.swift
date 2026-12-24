import Contracts
import Look
import SwiftUI

/// 「布局」：每个动作的示意图与键帽，下面是循环与间距。
struct LayoutTab: View {
    let model: LayoutSettingsModel
    @State private var gridWidth: CGFloat = 0
    @Environment(\.revealAnchor) private var anchor

    var body: some View {
        VStack(spacing: cardGroupSpacing) {
            CardGroup {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Text("快捷键").font(.system(size: 13, weight: .medium)).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        Button("应用预设…") { model.context.reveal.reveal(.keyPreset(model.context.component)) }
                            .controlSize(.large).accessibilityIdentifier("windows.preset")
                        Toggle("窗口快捷键", isOn: Binding { model.isKeysOn } set: { model.setKeysOn($0) })
                            .toggleStyle(.switch).controlSize(.small).labelsHidden().accessibilityIdentifier("windows.keys")
                    }.padding(.horizontal, 14).frame(minHeight: 44)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 8) {
                        ForEach(LayoutAction.allCases, id: \.self) { ActionCell(model: model, action: $0, gridWidth: gridWidth) }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
                    .coordinateSpace(.named(ActionCell.grid))
                    .padding(EdgeInsets(top: 4, leading: 8, bottom: 12, trailing: 8))
                }
                if model.isKeysOn { SettingsRow(.item, "布局面板") { ShortcutCap(action: LayoutComponent.panel.rawValue) }.placed(LayoutComponent.panel, anchor) }
            }
            CardGroup {
                SettingsRow(.item, "连按切换大小") {
                    Toggle("连按切换大小", isOn: Binding { model.settings.cycleSizes } set: { isOn in model.update { $0.cycleSizes = isOn } })
                        .toggleStyle(.switch).controlSize(.small).labelsHidden().accessibilityIdentifier("windows.cycle")
                } detail: {
                    HStack(spacing: 5) {
                        ForEach([LayoutAction.leftHalf, .firstTwoThirds, .firstThird], id: \.self) { ZoneGlyph(action: $0, size: CGSize(width: 30, height: 20)) }
                    }
                }
                ForEach(LayoutSettingsModel.Spacing.allCases, id: \.self) { SpacingRow(model: model, spacing: $0) }
            }
        }
    }
}

/// 网格里的一格：分区图、名称、键帽。录入框和没录成的原因比格子宽，用完就收：盖在旁边的键帽上面，不出卡片，也不把这一行撑开。
/// 键没生效会一直留着，不能盖住旁边：键帽照原样，名称前加三角，原因在悬停提示和旁白里。
private struct ActionCell: View {
    static let grid = "windows.grid"
    let model: LayoutSettingsModel, action: LayoutAction, gridWidth: CGFloat
    @State private var cell = CGRect.zero
    @State private var capWidth: CGFloat = 0
    @Environment(\.revealAnchor) private var anchor
    private var conflict: KeyConflict? { model.isKeysOn ? model.conflict(of: action) : nil }
    private var isWide: Bool { model.isKeysOn && conflict == nil && capWidth > cell.width }

    var body: some View {
        VStack(spacing: 6) {
            ZoneGlyph(action: action).foregroundStyle(.quiet)
            HStack(spacing: 3) {
                if conflict != nil { Image(systemName: "exclamationmark.triangle").font(.system(size: 11, weight: .medium)).foregroundStyle(.warning).accessibilityHidden(true) }
                Text(action.title()).font(.system(size: 12)).lineLimit(1).fixedSize()
            }
            if model.isKeysOn {
                Color.clear.frame(height: 22).overlay {
                    if let conflict {
                        // 原因排在键的左边：照键帽的大小裁掉它，点击也只认这一块。
                        KeyCap(conflict.combo.displayText).hidden()
                            .overlay(alignment: .trailing) { ShortcutCap(action: action.id.rawValue).fixedSize() }
                            .clipped().contentShape(.rect)
                    } else {
                        ShortcutCap(action: action.id.rawValue).fixedSize()
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { capWidth = $0 }
                            .background { if isWide { Color.card.padding(.horizontal, -6) } }
                            .offset(x: shift)
                    }
                }
            }
        }
        .help(conflict.map { "快捷键没有生效：\($0.reason)。菜单和搜索照常可用。" } ?? "")
        .padding(.vertical, 6).frame(maxWidth: .infinity).placed(action.id, anchor)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.grid)) } action: { cell = $0 }
        .zIndex(isWide ? 1 : 0)
    }
    /// 靠边的格子往里挪，露出整个录入框。
    private var shift: CGFloat {
        guard isWide else { return 0 }
        let start = min(max(cell.midX - capWidth / 2, 0), max(gridWidth - capWidth, 0))
        return start + capWidth / 2 - cell.midX
    }
}

/// 一行间距：减、数值、加。数值可以直接填；放不下时标红并说明上限，不保存。
private struct SpacingRow: View {
    let model: LayoutSettingsModel, spacing: LayoutSettingsModel.Spacing
    /// 正在填的内容；nil 时显示存着的值。
    @State private var draft: String?
    @State private var most: Int?
    @FocusState private var isEditing: Bool

    var body: some View {
        SettingsRow(.item, spacing.rawValue) {
            HStack(spacing: 10) {
                if let most { Text("最多 \(most) 点").font(.system(size: 12, weight: .medium)).foregroundStyle(.failure).accessibilityIdentifier("windows.\(spacing).limit") }
                HStack(spacing: 0) {
                    step("minus", "减小", by: -1)
                    HStack(spacing: 3) {
                        TextField(spacing.rawValue, text: Binding { draft ?? "\(value)" } set: { type($0.filter { "0"..."9" ~= $0 }) })
                            .textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.trailing).focused($isEditing).fixedSize()
                            .onSubmit { commit() }.accessibilityIdentifier("windows.\(spacing).value")
                        Text("点").accessibilityHidden(true)
                    }.font(.system(size: 13).monospacedDigit()).frame(minWidth: 44)
                    step("plus", "增大", by: 1)
                }
                .background(.control, in: .rect(cornerRadius: 7))
                .overlay { if most != nil { RoundedRectangle(cornerRadius: 8).stroke(.failure, lineWidth: 2).padding(-1) } }
            }
        }
        // 没存成的留着红框与原因，不悄悄跳回原值。
        .onChange(of: isEditing) { if !isEditing { commit() } }
    }
    private var value: Int { model.value(of: spacing) }
    private func type(_ text: String) {
        guard text != draft ?? "\(value)" else { return }   // 离开输入框时系统会原样再写一遍，那不是又改了
        draft = text; most = nil
    }
    private func commit() {
        guard let text = draft else { return }
        guard !text.isEmpty else { draft = nil; return }
        most = model.set(spacing, to: Int(text) ?? .max)   // 位数多到装不下的也是超限
        if most == nil { draft = nil }
    }
    private func step(_ symbol: String, _ name: String, by delta: Int) -> some View {
        Button {
            draft = nil
            most = model.set(spacing, to: max(0, value + delta))
        } label: { Image(systemName: symbol).font(.system(size: 11)).frame(width: 26, height: 24).contentShape(.rect) }
            .buttonStyle(.plain).buttonRepeatBehavior(.enabled).help(name + spacing.rawValue).accessibilityLabel(name + spacing.rawValue).accessibilityIdentifier("windows.\(spacing).\(symbol)")
    }
}
