import AppWords
import Contracts

extension Registration {
    /// 设置里的「服务」页。没有交付任何外接服务时不列出。
    static let hostServices = Registration(pages: { app in
        guard !app.providers.kinds.isEmpty else { return [] }
        let dialogs = app.dialogs, focus = app.focus
        let page = name("服务")
        return [SidebarEntry("services", page.text, symbol: "server.rack", section: .general,
                             searchNames: SearchNames(page).adding(aliasesOf: [SearchNames(aliases: app.providers.kinds.flatMap(\.searchNames))])) {
            ServicesPage(directory: app.providers, center: app.pluginCenter, ask: { alert, window in
                if let window { await Prompt.show(alert, on: window, focus: focus) } else { await dialogs.show(alert) }
            }, window: { dialogs.window() })
        }]
    })
}
