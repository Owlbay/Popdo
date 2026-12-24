import Contracts
import WorkBudget

extension Bench {
    /// 登记真实的调度，压力由返回的替身决定。
    public func addWorkload() -> (center: WorkCenter, pressure: FakePressure) {
        let pressure = FakePressure(), center = WorkCenter(pressure: pressure)
        capabilities.register(.workload) { center.service(for: $0) }
        return (center, pressure)
    }
}
