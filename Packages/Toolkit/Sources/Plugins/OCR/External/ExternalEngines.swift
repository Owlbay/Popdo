import Contracts
import ExternalRequests
import OCRCommon
import Providers

/// 「服务」页里用于 OCR 的配置，每份是一个引擎。OCR 组件领到它，识别服务里才不只有「系统」。
@MainActor public final class ExternalEngines: OcrEngineSource {
    /// 用到的全部外界。登记时凭它造上下文。
    public nonisolated static let needs: Set<CapabilityID> = [Capability.external.id, Capability.providers.id]
    private let owner: Owner, link: (external: ExternalClient, providers: any ProviderDirectory)?
    public let changes: ChangeSignal

    public init(context: ComponentContext) {
        owner = context.owner
        link = if let external = try? context.service(.external), let providers = try? context.service(.providers) { (external, providers) } else { nil }
        changes = link?.providers.changes ?? ChangeSignal()
    }
    /// 「只用系统自带」打开时为空。现在用不了的也列出来并写明原因，免得像是没添加上。
    public var engines: [any OcrEngine] {
        guard let link, !link.providers.isSystemOnly else { return [] }
        return link.providers.entries.filter { $0.service.purpose == .ocr }.map { entry in
            ExternalEngine(info: OcrEngineInfo(id: Self.id(entry.id), title: entry.service.name, symbol: entry.symbol, isOnDevice: false, needsConfirmation: true,
                                               givesLines: entry.service.kind == ProviderKind.paddleOCR.id, problem: link.providers.problem(of: entry.id)),
                           service: entry.id, owner: owner, external: link.external, providers: link.providers, limit: entry.service.imageLimit)
        }
    }
    public var preferred: OcrEngineID? { link?.providers.preferred(for: .ocr).map(Self.id) }
    static func id(_ service: ServiceID) -> OcrEngineID { OcrEngineID("ext.\(service.rawValue)") }
}
