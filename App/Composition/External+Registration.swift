import Contracts
import ExternalRequests
import Providers
import RequestReview

extension Registration {
    /// 外接请求的唯一出口与服务配置。全应用各一份，出口按 Owner 各发一份门面。
    /// 哪种服务能添加，由提供适配器的组件在自己的登记里 `app.providers.add(…)`。
    static let external = Registration(services: { app in
        let reviewer = RequestReviewSheet { [focus = app.focus] in let hold = focus.hold(); return { hold.end() } }
        let center = ExternalCenter(directory: app.serviceRelay, transport: app.transport, reviewer: reviewer)
        app.serviceDirectory = app.providers.source
        app.providers.connect(center, as: app.ledger.host)
        app.capabilities.register(.external) { center.client(for: $0) }
        app.capabilities.register(.providers) { [providers = app.providers] _ in providers }
    })
}
