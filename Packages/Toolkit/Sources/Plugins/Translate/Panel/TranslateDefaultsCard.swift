import Contracts
import Look
import SwiftUI
import TranslateCommon
import Words

/// 设置里「翻译」页末尾的一组：译成什么语言、首选哪个服务、哪些事自动做。
public struct TranslateDefaultsCard: View {
    private let context: SettingsContext, preference: (any RoutePreference)?
    @State private var target: LanguageID?
    @State private var fills: Bool
    @State private var translates: Bool
    /// 有辅助功能权限。
    @State private var isGranted: Bool
    @State private var service = ""
    @State private var watches: [Subscription] = []

    public init(_ context: SettingsContext) {
        self.context = context
        preference = try? context.service(.routePreference)
        let saved = PanelPreferences.load(context.preferences)
        _target = State(initialValue: saved.target)
        _fills = State(initialValue: saved.fillsSelection ?? true)
        _translates = State(initialValue: saved.autoTranslates ?? true)
        _isGranted = State(initialValue: context.permissions.isGranted(.accessibility))
        _service = State(initialValue: preference?.title ?? "")
    }
    public var body: some View {
        CardGroup {
            SettingsRow(.item, tr("译成")) {
                Picker(tr("译成"), selection: $target) {
                    Text(tr("跟随系统")).tag(LanguageID?.none)
                    Divider()
                    ForEach(Languages.sorted(Languages.all), id: \.self) { Text(Languages.name($0)).tag(LanguageID?.some($0)) }
                }.labelsHidden().fixedSize()
            }
            Button { context.reveal.reveal(.services(purpose: "translate")) } label: {
                SettingsRow(.item, tr(key: .init("service.one", defaultValue: "服务", comment: "翻译用哪一家服务，右边写着它的名字"))) {
                    HStack(spacing: 8) {
                        Text(service)
                        Image(systemName: "chevron.right").font(.system(size: 11)).accessibilityHidden(true)
                    }.foregroundStyle(.quiet)
                }.contentShape(.rect)
            }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 0) {
                SettingsRow(.item, tr("打开时带上选中的文字")) {
                    HStack(spacing: 10) {
                        if fills, !isGranted {
                            let name = Permission.accessibility.shortName
                            StatusMark(.warning, tr("需要「\(name)」权限"))
                            Button(tr("开启…")) { Task { _ = try? await context.permissions.request(.accessibility) } }
                                .accessibilityLabel(tr("开启「\(name)」"))
                        }
                        toggle(tr("打开时带上选中的文字"), $fills)
                    }.controlSize(.large)
                }
                Text(tr("有些应用要模拟一次复制才读得到，读完还原剪贴板。第三方剪贴板工具可能会记下这段文字。"))
                    .font(.system(size: 12)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                    .padding(EdgeInsets(top: 0, leading: 14, bottom: 10, trailing: 14))
            }
            SettingsRow(.item, tr("停止输入后自动翻译")) { toggle(tr("停止输入后自动翻译"), $translates) }
        }
        .onChange(of: target) { _, new in PanelPreferences.update(context.preferences) { $0.target = new } }
        .onChange(of: fills) { _, new in PanelPreferences.update(context.preferences) { $0.fillsSelection = new } }
        .onChange(of: translates) { _, new in PanelPreferences.update(context.preferences) { $0.autoTranslates = new } }
        .onAppear {
            watches = [preference?.changes.observe { service = preference?.title ?? "" },
                       context.changes.observe {
                           let saved = PanelPreferences.load(context.preferences)
                           target = saved.target; fills = saved.fillsSelection ?? true; translates = saved.autoTranslates ?? true
                       },
                       context.permissions.changes.observe { isGranted = context.permissions.isGranted(.accessibility) }].compactMap(\.self)
            isGranted = context.permissions.isGranted(.accessibility)
        }
        .onDisappear { watches = [] }
    }
    private func toggle(_ name: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(name, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
    }
}
