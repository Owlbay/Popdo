import Contracts
import Look
import SwiftUI
import UniformTypeIdentifiers
import Words

/// 「鼠标」页组件卡以下的内容。页头的开关由宿主画。
public struct MouseScrollSettingsView: View {
    @State private var model: MouseScrollSettingsModel
    @Environment(\.revealAnchor) private var anchor
    @State private var isPicking = false
    public init(context: SettingsContext) { self.init(context: context, apps: .system) }
    init(context: SettingsContext, apps: MouseScrollApps) { _model = State(initialValue: MouseScrollSettingsModel(context: context, apps: apps)) }

    public var body: some View {
        VStack(spacing: cardGroupSpacing) {
            if let notice = model.notice { line(notice) }
            if let rivals = model.rivals { WarningBar(rivals) {} }
            CardGroup {
                SettingsRow(.item, tr("反转方向")) {
                    Toggle(tr("反转方向"), isOn: Binding { model.settings.flips } set: { isOn in model.update { $0.flips = isOn } })
                        .toggleStyle(.switch).controlSize(.small).labelsHidden().accessibilityIdentifier("mouse.flip")
                } detail: { Text(tr("触控板不变")) }
                SettingsRow(.item, tr("平滑")) {
                    Toggle(tr("平滑"), isOn: Binding { model.settings.smooths } set: { isOn in model.update { $0.smooths = isOn } })
                        .toggleStyle(.switch).controlSize(.small).labelsHidden().accessibilityIdentifier("mouse.smooth")
                }
                ForEach(ScrollDial.allCases, id: \.self, content: slider)
            }
            CardGroup {
                SettingsRow(.item, tr("调整鼠标滚动"), symbol: "computermouse") { ShortcutCap(action: toggle) }
                    .overlay { if anchor == toggle { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2) } }.id(toggle)
            }
            excluded
            footer
        }
    }
    private var toggle: String { MouseScrollComponent.toggle.rawValue }

    /// 平滑关着时两根都不起作用，整行淡下去。
    private func slider(_ dial: ScrollDial) -> some View {
        SettingsRow(.item, dial.title) {
            HStack(spacing: 10) {
                end(dial.low, .trailing)
                DialControl(dial: dial, value: model.settings[keyPath: dial.path], drag: { model.drag(dial, to: $0) }, settle: { model.settle() }, step: { model.step(dial, by: $0) })
                end(dial.high, .leading)
            }
        }
        .disabled(!model.settings.smooths).opacity(model.settings.smooths ? 1 : 0.45)
    }
    private func end(_ text: String, _ side: Alignment) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.quiet).fixedSize().frame(minWidth: 26, alignment: side).accessibilityHidden(true)
    }

    /// 「添加应用」总是最后一行，名单空着时也在。
    private var excluded: some View {
        CardGroup(tr("不调整的应用")) {
            ForEach(model.settings.excluded, id: \.key, content: row)
            Button { isPicking = true } label: {
                HStack(spacing: 11) {
                    Image(systemName: "plus").font(.system(size: 13)).frame(width: 15).accessibilityHidden(true)
                    Text(tr("添加应用")).font(.system(size: 13))
                    Spacer(minLength: 0)
                }.padding(.horizontal, 14).frame(height: 44).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityIdentifier("mouse.exclude.add")
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.applicationBundle]) { if case .success(let url) = $0 { model.exclude(url) } }
        .fileDialogDefaultDirectory(.applicationDirectory)
    }
    private func row(_ app: ExcludedApp) -> some View {
        // 以装着的应用为准；删掉了就用当时记下的名称和通用图标。
        let installed = model.apps.installed(app), name = installed?.name ?? app.name
        return HStack(spacing: 10) {
            Image(nsImage: installed?.icon ?? NSWorkspace.shared.icon(for: .applicationBundle)).resizable().frame(width: 26, height: 26).accessibilityHidden(true)
            Text(name).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 0)
            Button { model.include(app) } label: {
                Image(systemName: "minus").font(.system(size: 13)).frame(width: 30, height: 26).contentShape(.rect)
            }.buttonStyle(.plain).help(tr("移除「\(name)」")).accessibilityLabel(tr("移除「\(name)」")).accessibilityIdentifier("mouse.exclude.remove.\(app.key)")
        }.padding(.horizontal, 14).frame(height: 44)
    }
    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tr("触控板、妙控鼠标和自带平滑的鼠标保持原样。"))
            Text(tr("滚不动时，从菜单栏关掉「调整鼠标滚动」，或退出 Popdo；还不行，按住 Shift 重新打开它。"))
        }
        .font(.system(size: 12)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 2).frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func line(_ notice: MouseScrollSettingsModel.Notice) -> some View {
        switch notice {
        case .permission:
            WarningBar(tr("鼠标需要「\(Permission.accessibility.shortName)」权限")) { Button(tr("去允许")) { model.allow() }.buttonStyle(.borderedProminent).accessibilityIdentifier("mouse.allow") }
        case .trouble(let trouble):
            WarningBar(trouble.line) { Button(trouble.button) { model.perform(trouble.remedy) }.buttonStyle(.borderedProminent).accessibilityIdentifier("mouse.remedy") }
        case .paused:
            CardGroup {
                HStack(spacing: 10) {
                    Image(systemName: "pause").font(.system(size: 13)).frame(width: 18).foregroundStyle(.warning).accessibilityHidden(true)
                    Text(tr("已暂停")).font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 0)
                    Button(tr("继续")) { model.perform(MouseScrollComponent.toggle) }.buttonStyle(.borderedProminent).controlSize(.large).accessibilityIdentifier("mouse.resume")
                }.padding(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 8)).frame(minHeight: 44)
            }
        case .idle: CardGroup { SettingsRow(.item, tr("反转和平滑都关着，滚轮保持原样")) {} }
        }
    }
}
