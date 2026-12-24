import Contracts
import Look
import SwiftUI

/// 「布局」：每个动作的示意图与键帽，下面是循环与间距。
struct LayoutTab: View {
    let model: LayoutSettingsModel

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
                        ForEach(LayoutAction.allCases.filter(\.isDelivered), id: \.self) { action in
                            VStack(spacing: 6) {
                                ZoneGlyph(action: action).foregroundStyle(.secondary)
                                Text(action.title()).font(.system(size: 12)).lineLimit(1).fixedSize()
                                if model.isKeysOn { ShortcutCap(action: action.id.rawValue) }
                            }.padding(.vertical, 6)
                        }
                    }.padding(EdgeInsets(top: 4, leading: 8, bottom: 12, trailing: 8))
                }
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
                .background(Color(nsColor: .control), in: .rect(cornerRadius: 7))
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
            .buttonStyle(.plain).buttonRepeatBehavior(.enabled).accessibilityLabel(name + spacing.rawValue).accessibilityIdentifier("windows.\(spacing).\(symbol)")
    }
}

private extension NSColor {
    /// 与键帽同一种底色；`Look` 没有公开它。
    static let control = NSColor(name: nil) {
        let isDark = $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark ? NSColor(srgbRed: 0x39 / 255, green: 0x39 / 255, blue: 0x3C / 255, alpha: 1) : NSColor(srgbRed: 0xEC / 255, green: 0xEC / 255, blue: 0xEA / 255, alpha: 1)
    }
}
