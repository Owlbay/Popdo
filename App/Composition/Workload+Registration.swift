import Contracts
import ResourcePressure
import WorkBudget

extension Registration {
    /// 后台退让与处理上限。全应用一个中心，按 Owner 各发一份门面。
    static let workload = Registration(services: { app in
        let center = WorkCenter(pressure: SystemPressure())
        app.capabilities.register(.workload) { center.service(for: $0) }
    })
}
