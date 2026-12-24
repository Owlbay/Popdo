import Look
import SwiftUI

/// 「拖动吸附」：什么时候吸附，拖到每个角和边放成什么。
struct SnapTab: View {
    let model: LayoutSettingsModel
    @Environment(\.revealAnchor) private var anchor

    var body: some View {
        let isOn = model.settings.snap != .off
        VStack(spacing: cardGroupSpacing) {
            if isOn, let rival = model.rival {
                WarningBar("「\(rival)」也在吸附") { Button("关闭吸附") { model.setSnap(.off) }.accessibilityIdentifier("windows.snap.stop") }
            }
            VStack(alignment: .leading, spacing: 8) {
                CardGroup {
                    SettingsRow(.component, "拖动吸附") {
                        if model.isKeysOn { ShortcutCap(action: LayoutComponent.snapToggle.rawValue) }
                        Picker("拖动吸附", selection: Binding { model.settings.snap } set: { model.setSnap($0) }) {
                            Text("关闭").tag(SnapMode.off); Text("直接拖动").tag(SnapMode.direct); Text("按住按键").tag(SnapMode.modifier)
                        }.pickerStyle(.segmented).labelsHidden().controlSize(.large).fixedSize().accessibilityIdentifier("windows.snap")
                    }.placed(LayoutComponent.snapToggle, anchor)
                    if model.settings.snap == .modifier {
                        SettingsRow(.item, "按住") {
                            Picker("按住", selection: Binding { model.settings.snapModifier } set: { key in model.update { $0.snapModifier = key } }) {
                                ForEach(SnapModifier.allCases, id: \.self) { Text($0.title).tag($0) }
                            }.labelsHidden().controlSize(.large).fixedSize().accessibilityIdentifier("windows.snap.key")
                        }
                    }
                    ZoneMap(model: model).padding(EdgeInsets(top: 16, leading: 14, bottom: 18, trailing: 14)).frame(maxWidth: .infinity)
                        .opacity(isOn ? 1 : 0.45).disabled(!isOn)
                }
                if isOn, model.tilesByDragging {
                    Text("系统的「拖移到屏幕边缘来平铺」也开着，两边会同时出现落点。").font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 2).accessibilityIdentifier("windows.snap.tiling")
                }
            }
            CardGroup {
                SettingsRow(.item, "两屏接缝也吸附") {
                    Toggle("两屏接缝也吸附", isOn: Binding { model.settings.seamSnap } set: { isOn in model.update { $0.seamSnap = isOn } })
                        .toggleStyle(.switch).controlSize(.small).labelsHidden().accessibilityIdentifier("windows.seam")
                }
            }
        }
        .onAppear { model.lookAround() }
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
