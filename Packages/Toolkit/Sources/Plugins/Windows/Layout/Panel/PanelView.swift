import Contracts
import Look
import SwiftUI
import Words

/// 画板 WinPanel、WinPanelStates：头部一行，下面 7×3 格。
struct PanelView: View {
    let model: PanelModel

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 9) { header }.frame(height: 32).padding(.leading, 4)
            // 格与格之间的 4 点算在格子自己的范围里，指针扫过时落点框不闪。
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: PanelModel.columns), spacing: 0) {
                ForEach(LayoutAction.allCases, id: \.self) { PanelTile(model: model, action: $0) }
            }.padding(-2)
        }
        .padding(EdgeInsets(top: 10, leading: 14, bottom: 14, trailing: 14)).frame(width: 540)
        .accessibilityElement(children: .contain).accessibilityLabel(tr("窗口布局"))
    }

    @ViewBuilder private var header: some View {
        switch model.state {
        case .noWindow: symbol("macwindow", 17).foregroundStyle(.quiet); title(tr("没有可移动的窗口"))
        case .needsPermission: symbol("exclamationmark.triangle", 16).foregroundStyle(.warning); title(tr("移动窗口需要「\(Permission.accessibility.shortName)」权限"))
        case .ready, .sizeFixed, .excluded:
            if let icon = model.icon { Image(nsImage: icon).resizable().frame(width: 22, height: 22).accessibilityHidden(true) } else { symbol("app.dashed", 17).foregroundStyle(.quiet) }
            title(model.app?.name ?? tr(key: .init("window.one", defaultValue: "窗口", comment: "一扇窗")))
            if model.state != .ready { Text(model.state == .excluded ? tr("已排除") : tr("窗口大小固定")).font(.system(size: 12)).foregroundStyle(.quiet).fixedSize() }
        }
        Spacer(minLength: 0)
        if let chosen = model.chosen { Text(chosen.title(isPortrait: model.isPortrait)).font(.system(size: 13)).foregroundStyle(.quiet).fixedSize().accessibilityHidden(true) }
        button.overlay { if model.focus == .button { RoundedRectangle(cornerRadius: 9).stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3).padding(-2) } }
    }
    private func symbol(_ name: String, _ size: CGFloat) -> some View { Image(systemName: name).font(.system(size: size)).frame(width: 22, height: 22).accessibilityHidden(true) }
    private func title(_ text: String) -> some View { Text(text).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader) }
    @ViewBuilder private var button: some View {
        switch model.state {
        case .needsPermission: Button(model.buttonTitle, action: model.pressButton).buttonStyle(.borderedProminent).controlSize(.large).accessibilityIdentifier("windows.panel.button")
        case .excluded: Button(model.buttonTitle, action: model.pressButton).controlSize(.large).accessibilityIdentifier("windows.panel.button")
        case .ready, .sizeFixed, .noWindow:
            Button(action: model.pressButton) { Image(systemName: "gearshape").font(.system(size: 15)).frame(width: 30, height: 28).contentShape(.rect) }
                .buttonStyle(.plain).help(model.buttonTitle).accessibilityLabel(model.buttonTitle).accessibilityIdentifier("windows.panel.button")
        }
    }
}

private struct PanelTile: View {
    let model: PanelModel, action: LayoutAction

    var body: some View {
        let isEnabled = model.enabled.contains(action), isChosen = model.chosen == action, key = isEnabled ? model.keys[action] : nil
        let title = action.title(isPortrait: model.isPortrait), isTall = model.isPortrait && action.displayStep == nil
        Button { model.run(action) } label: {
            VStack(spacing: 6) {
                ZoneGlyph(action: action, size: isTall ? CGSize(width: 25, height: 32) : CGSize(width: 46, height: 30)).opacity(isEnabled ? 1 : 0.38)
                if !model.keys.isEmpty { Text(key?.displayText ?? "").font(.system(size: 12)).tracking(1).lineLimit(1).fixedSize().frame(height: 16) }
            }
            .foregroundStyle(isChosen ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : AnyShapeStyle(.quiet))
            .frame(maxWidth: .infinity).frame(height: model.keys.isEmpty ? 48 : 66)
            .background(isChosen ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: 9))
            .padding(2).contentShape(.rect)
        }
        .buttonStyle(TileStyle()).disabled(!isEnabled).onHover { model.hover(action, $0) }.help(title)
        .accessibilityLabel(model.spoken(action)).accessibilityAddTraits(isChosen ? .isSelected : []).accessibilityIdentifier("windows.panel.\(action.rawValue)")
    }
}
/// 系统的样式会把不可用的再淡一遍。
private struct TileStyle: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label } }
