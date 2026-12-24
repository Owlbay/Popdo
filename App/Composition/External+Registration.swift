import Contracts
import ExternalRequests
import RequestReview

extension Registration {
    /// 外接请求的唯一出口。全应用一个中心，按 Owner 各发一份门面。
    static let external = Registration(services: { app in
        let reviewer = RequestReviewSheet { let hold = FocusKeeper.shared.hold(); return { hold.end() } }
        let center = ExternalCenter(directory: NoServices(), transport: SystemTransport(), reviewer: reviewer)
        app.capabilities.register(.external) { center.client(for: $0) }
    })
}

/// 还没有服务配置时什么都不许发。T14 把它换成真正的服务目录。
@MainActor private final class NoServices: ServiceDirectory {
    let isSystemOnly = true, changes = ChangeSignal()
    func configuration(of id: ServiceID) -> ServiceConfiguration? { nil }
    func secret(for credential: CredentialReference) async throws(ExternalError) -> Secret { throw .unauthorized }
}
