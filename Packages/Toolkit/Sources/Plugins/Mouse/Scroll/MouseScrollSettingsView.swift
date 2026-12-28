import Contracts
import Look
import SwiftUI
import Words

/// 「鼠标」页组件卡以下的内容。页头的开关由宿主画。
public struct MouseScrollSettingsView: View {
    @State private var model: MouseScrollSettingsModel
    @Environment(\.revealAnchor) private var anchor
    public init(context: SettingsContext) { _model = State(initialValue: MouseScrollSettingsModel(context: context)) }

    public var body: some View {
        VStack(spacing: cardGroupSpacing) {
            if let notice = model.notice { line(notice) }
            CardGroup {
                SettingsRow(.item, tr("反转方向")) {
                    Toggle(tr("反转方向"), isOn: Binding { model.settings.flips } set: { isOn in model.update { $0.flips = isOn } })
                        .toggleStyle(.switch).controlSize(.small).labelsHidden().accessibilityIdentifier("mouse.flip")
                } detail: { Text(tr("触控板不变")) }
                SettingsRow(.item, tr("平滑")) {
                    Toggle(tr("平滑"), isOn: Binding { model.settings.smooths } set: { isOn in model.update { $0.smooths = isOn } })
                        .toggleStyle(.switch).controlSize(.small).labelsHidden().accessibilityIdentifier("mouse.smooth")
                }
            }
            CardGroup {
                SettingsRow(.item, tr("调整鼠标滚动"), symbol: "computermouse") { ShortcutCap(action: toggle) }
                    .overlay { if anchor == toggle { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2) } }.id(toggle)
            }
        }
    }
    private var toggle: String { MouseScrollComponent.toggle.rawValue }

    @ViewBuilder private func line(_ notice: MouseScrollSettingsModel.Notice) -> some View {
        switch notice {
        case .permission:
            WarningBar(tr("鼠标需要「\(Permission.accessibility.shortName)」权限")) { Button(tr("去允许")) { model.allow() }.buttonStyle(.borderedProminent).accessibilityIdentifier("mouse.allow") }
        case .trouble(let trouble):
            WarningBar(trouble.line) { Button(trouble.button) { model.perform(trouble.remedy) }.buttonStyle(.borderedProminent).accessibilityIdentifier("mouse.remedy") }
        case .paused:
            CardGroup {
                SettingsRow(.component, tr("已暂停"), symbol: "pause") {
                    Button(tr("继续")) { model.perform(MouseScrollComponent.toggle) }.buttonStyle(.borderedProminent).controlSize(.large).accessibilityIdentifier("mouse.resume")
                }
            }
        case .idle: CardGroup { SettingsRow(.item, tr("反转和平滑都关着，滚轮保持原样")) {} }
        }
    }
}
