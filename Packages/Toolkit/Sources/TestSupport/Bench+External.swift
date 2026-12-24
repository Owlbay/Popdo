import ExternalRequests

extension Bench {
    /// 接上真实的发送边界，网络、服务目录与确认框是替身。组件测试据此核对最终发出的请求。
    @discardableResult public func addExternal(_ services: FakeServices, transport: FakeTransport, reviewer: FakeReviewer) -> ExternalCenter {
        let center = ExternalCenter(directory: services, transport: transport, reviewer: reviewer, log: { _ in })
        capabilities.register(.external) { center.client(for: $0) }
        return center
    }
}
