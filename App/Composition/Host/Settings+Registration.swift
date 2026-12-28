import Contracts

extension Registration {
    /// 设置区与开启前确认的上下文、设置定位，以及开启、清除要一起照看的维护与后台恢复。
    static let hostSettings = Registration(services: { app in
        let router = SettingsRouter(shell: app.shell, features: app.pluginCenter, shortcuts: app.shortcuts, access: app.permissions) { [weak app] in
            app.flatMap { $0.capabilities.service(.permissionCenter, for: $0.ledger.host) }
        }
        app.capabilities.register(.reveal) { SettingsReveal(owner: $0, router: router) }
        app.settingsContext = { [weak app, data = app.data] id in
            guard let app, let manifest = app.center.catalog.component(id) else { return nil }
            let (owner, end) = app.ledger.hostLease(), capabilities = app.capabilities
            guard let prompts = capabilities.service(.prompts, for: owner), let permissions = capabilities.service(.permissionCenter, for: owner) else { end(); return nil }
            // 按组件分的几样用被设置组件的编号造；Owner 是租约，关掉设置区后凭它领到的都作废。
            return SettingsContext(
                component: id, preferences: app.vault.preferences(id, version: manifest.settingsVersion),
                prompts: prompts, reveal: SettingsReveal(owner: owner, router: router),
                permissions: permissions.gate(for: id, owner: owner), shortcuts: SystemShortcuts(hotkeys: app.hotkeys, component: id, owner: owner),
                center: app.center, host: app.runtime, folder: { data.existingDirectory(for: id, kind: $0) },
                services: capabilities.context(for: owner, manifest: manifest), onClose: end)
        }
        app.pluginCenter.wiring = .init(
            sections: app.registered.flatMap(\.settings) + [app.webSearch.section, app.searchModes.section { [weak app] in app?.pluginCenter.row($0)?.isOn == true }], beforeEnable: app.registered.reduce(into: [:]) { $0.merge($1.beforeEnable) { first, _ in first } },
            context: { [weak app] in app?.settingsContext($0) }, hold: { [weak app] in app?.maintenance.hold($0) ?? Subscription() },
            settle: { [weak app] in await app?.maintenance.settle($0) ?? false }, resume: { [resumer = app.resumer] in resumer.resume($0) })
    })
}
