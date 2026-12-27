import Look
import SwiftUI
import Words

/// 「拖动吸附」：什么时候吸附，拖到每个角和边放成什么。
struct SnapTab: View {
    let model: LayoutSettingsModel
    @Environment(\.revealAnchor) private var anchor

    var body: some View {
        let isOn = model.settings.snap != .off
        VStack(spacing: cardGroupSpacing) {
            if isOn, let rival = model.rival {
                WarningBar(tr("「\(rival)」也在吸附")) { Button(tr("关闭吸附")) { model.setSnap(.off) }.accessibilityIdentifier("windows.snap.stop") }
            }
            VStack(alignment: .leading, spacing: 8) {
                CardGroup {
                    snapRow.placed(LayoutComponent.snapToggle, anchor)
                    if model.settings.snap == .modifier {
                        SettingsRow(.item, tr("按住")) {
                            Picker(tr("按住"), selection: Binding { model.settings.snapModifier } set: { key in model.update { $0.snapModifier = key } }) {
                                ForEach(SnapModifier.allCases, id: \.self) { Text($0.title).tag($0) }
                            }.labelsHidden().controlSize(.large).fixedSize().accessibilityIdentifier("windows.snap.key")
                        }
                    }
                    ZoneMap(model: model).padding(EdgeInsets(top: 16, leading: 14, bottom: 18, trailing: 14)).frame(maxWidth: .infinity)
                        .opacity(isOn ? 1 : 0.45).disabled(!isOn)
                }
                if isOn, model.tilesByDragging {
                    Text(tr("系统的「\(systemName("拖移到屏幕边缘来平铺"))」也开着，两边会同时出现落点。")).font(.system(size: 12)).foregroundStyle(.quiet).padding(.horizontal, 2).accessibilityIdentifier("windows.snap.tiling")
                }
            }
            CardGroup {
                SettingsRow(.item, tr("两屏接缝也吸附")) {
                    Toggle(tr("两屏接缝也吸附"), isOn: Binding { model.settings.seamSnap } set: { isOn in model.update { $0.seamSnap = isOn } })
                        .toggleStyle(.switch).controlSize(.small).labelsHidden().accessibilityIdentifier("windows.seam")
                }
            }
        }
        .onAppear { model.lookAround() }
    }

    /// 中文名四个字，挤不下时自己折成两行。更长的（英文、拉长版）一行摆不下就把选项换到下一行。
    @ViewBuilder private var snapRow: some View {
        let title = tr("拖动吸附")
        let cap = Group { if model.isKeysOn { ShortcutCap(action: LayoutComponent.snapToggle.rawValue) } }
        let picker = Picker(title, selection: Binding { model.settings.snap } set: { model.setSnap($0) }) {
            Text(tr(key: .init("state.off", defaultValue: "关闭", comment: "拖动吸附的选项：关着"))).tag(SnapMode.off); Text(tr("直接拖动")).tag(SnapMode.direct); Text(tr("按住按键")).tag(SnapMode.modifier)
        }.pickerStyle(.segmented).labelsHidden().controlSize(.large).fixedSize().accessibilityIdentifier("windows.snap")
        let line = SettingsRow(.component, title) { cap; picker }
        if title.count <= 4 {
            line
        } else {
            ViewThatFits(in: .horizontal) {
                line
                VStack(spacing: 0) {
                    SettingsRow(.component, title) { cap }
                    picker.frame(maxWidth: .infinity, alignment: .trailing).padding(EdgeInsets(top: 0, leading: 14, bottom: 10, trailing: 14))
                }
            }
        }
    }
}

private extension SnapModifier {
    var title: String {
        switch self {
        case .option: "⌥ Option"
        case .control: "⌃ Control"
        case .shift: "⇧ Shift"
        case .command: "⌘ Command"
        }
    }
}
