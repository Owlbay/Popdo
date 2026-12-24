import Contracts

extension Registration {
    /// 各组件自己的数据目录，与组件关着时的维护。
    static let hostData = Registration(services: { app in
        app.capabilities.register(.dataFolder) { [data = app.data] in SystemDataFolder(vault: data, component: $0.component, owner: $0) }
    }, launch: { app in app.maintenance.start(events: app.systemEvents) })
}
