import AppWords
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
        // 系统只认一个处理者，八项都在它上面。
        app.serviceMenu(SelectedTextService(center: app.center, search: { [weak shell = app.shell, notices = app.capabilities.service(.notices, for: app.ledger.host)] place, isOnlyFirst in
            shell?.openSearch(in: place)
            if isOnlyFirst { notices?.show(Notice(title: tr("只在「\(place.title)」里搜索"), detail: tr("一次只能选一个文件夹")), onButton: nil) }
        }, open: { [weak shell = app.shell] file, token in
            if let token { shell?.openSearch(on: token) } else { shell?.openIntake(file) }
        }, files: .init(images: { [weak capabilities = app.capabilities, host = app.ledger.host] in capabilities?.service(.imageFiles, for: host) }, isQuitting: { [weak runtime = app.runtime] in
            // 运行时不说自己在退出，但只有那时开着的功能才会全都不让用。
            guard let runtime else { return true }
            let on = runtime.catalog.components.filter { runtime.isOn($0.id) }
            return !runtime.recovering && !on.isEmpty && on.allSatisfy { runtime.admission(of: $0.id) != nil }
        })) { [weak center = app.center] in center?.onFailure($0, $1) })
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
        return providers.choices(for: .translate).first { $0.id == id }?.title ?? tr("系统翻译")
    }
}
