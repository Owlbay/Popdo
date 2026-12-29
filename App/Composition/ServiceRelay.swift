import Contracts
import ExternalRequests

/// 外接请求中心造好时就要有一个目录，真正的服务目录却由另一份登记给出，谁先谁后说不准。
/// 所以给它的是这个中转，每次调用时才看现在换上的是哪一个。
@MainActor final class ServiceRelay: ServiceDirectory {
    let changes = ChangeSignal()
    /// 换掉也算一次变化：按旧目录确认过的请求必须作废。
    var target: any ServiceDirectory = NoServices() { didSet { watch(); changes.send() } }
    private var watching: Subscription?

    init() { watch() }
    private func watch() { watching = target.changes.observe { [weak self] in self?.changes.send() } }

    var isSystemOnly: Bool { target.isSystemOnly }
    func configuration(of id: ServiceID) -> ServiceConfiguration? { target.configuration(of: id) }
    func secret(for credential: CredentialReference) async throws(ExternalError) -> Secret { try await target.secret(for: credential) }
    func reviewConsent(of id: ServiceID) -> ReviewConsent? { target.reviewConsent(of: id) }
    func setReviewConsent(_ consent: ReviewConsent?, of id: ServiceID) { target.setReviewConsent(consent, of: id) }
}

/// 还没有服务配置时什么都不许发。
@MainActor private final class NoServices: ServiceDirectory {
    let isSystemOnly = true, changes = ChangeSignal()
    func configuration(of id: ServiceID) -> ServiceConfiguration? { nil }
    func secret(for credential: CredentialReference) async throws(ExternalError) -> Secret { throw .unauthorized }
    func reviewConsent(of id: ServiceID) -> ReviewConsent? { nil }
    func setReviewConsent(_ consent: ReviewConsent?, of id: ServiceID) {}
}
