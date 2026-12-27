import Contracts
import Look
import SwiftUI
import TranslateCommon
import Words

/// 设置里「翻译」页末尾的一组：译成什么语言、首选哪个服务。
public struct TranslateDefaultsCard: View {
    private let context: SettingsContext, preference: (any RoutePreference)?
    @State private var target: LanguageID?
    @State private var service = ""
    @State private var watches: [Subscription] = []

    public init(_ context: SettingsContext) {
        self.context = context
        preference = try? context.service(.routePreference)
        _target = State(initialValue: PanelPreferences.load(context.preferences).target)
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
        }
        .onChange(of: target) { _, new in PanelPreferences.update(context.preferences) { $0.target = new } }
        .onAppear {
            watches = [preference?.changes.observe { service = preference?.title ?? "" },
                       context.changes.observe { target = PanelPreferences.load(context.preferences).target }].compactMap(\.self)
        }
        .onDisappear { watches = [] }
    }
}
