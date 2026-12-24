import AppKit
import Contracts
import Providers
import SwiftUI
import TranslateCommon
import TranslatePanel

extension Registration {
    static let translatePanel = Registration(plugin: "translate", components: [TranslatePanelComponent.self], services: { app in
        // 两个都在这里造好再交进闭包：能力表归装配所有，闭包里再引用装配就成了环。
        let directory = LiveEngineDirectory(catalog: app.center.catalog, host: app.runtime), preference = ProviderPreference(app.providers)
        app.capabilities.register(.translationDirectory) { _ in directory }
        app.capabilities.register(.routePreference) { _ in preference }
    }, settings: [
        SettingsSection(component: "translate.panel", slot: .page(order: 0)) { AnyView(TranslateDefaultsCard($0)) },
    ], launch: { app in
        NSApp.servicesProvider = SelectedTextService(center: app.center) { [weak center = app.center] in center?.onFailure($0, $1) }
    })
}

/// 「服务 › 首选 › 翻译」给面板看的样子。
@MainActor final class ProviderPreference: RoutePreference {
    private let providers: any ProviderDirectory
    init(_ providers: any ProviderDirectory) { self.providers = providers }
    var changes: ChangeSignal { providers.changes }
    var preferred: PreferredRoute { providers.preferred(for: .translate).map { .service($0.rawValue) } ?? .builtIn }
    var title: String {
        let id = providers.preferred(for: .translate)
        return providers.choices(for: .translate).first { $0.id == id }?.title ?? "系统翻译"
    }
}
