import Contracts
import ScrollEvents

extension Registration {
    /// 能改写系统滚动事件的唯一一处。只登记服务，去掉用它的组件时这份不受影响；没有组件用它，就什么也不建。
    static let scrollEvents = Registration(services: { app in
        // 授权变化用宿主那一份信号，开始时才取，不依赖登记的先后。
        let center = ScrollCenter(events: app.systemEvents, trustChanges: { [weak app] in
            app.flatMap { $0.capabilities.service(.permissionCenter, for: $0.ledger.host)?.changes }
        })
        app.capabilities.register(.scrollEvents) { _ in center }
    })
}
