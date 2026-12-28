import Contracts
import ScrollEvents

extension Registration {
    /// 能改写系统滚动事件的唯一一处。只登记服务，去掉用它的组件时这份不受影响；没有组件用它，就什么也不建。
    static let scrollEvents = Registration(services: { app in
        let center = ScrollCenter(events: app.systemEvents)
        app.capabilities.register(.scrollEvents) { _ in center }
    })
}
