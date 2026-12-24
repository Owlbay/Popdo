import LiveCapture

extension Bench {
    /// 登记实时采集替身。
    @discardableResult public func addLiveCapture() -> FakeLiveCapture {
        let live = FakeLiveCapture()
        capabilities.register(.liveCapture) { live.service(for: $0) }
        return live
    }
}
