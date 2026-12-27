import Contracts
import ExternalRequests
import Providers
import TranslateCommon
import Words

/// 翻译接口：DeepL、有道这类专用服务。没有面向用户的动作，只给文字翻译提供引擎；可单独关闭。
public final class TranslateAPIComponent: TranslationEngineSource {
    public nonisolated static let manifest = ComponentManifest(id: "translate.api", title: name("翻译接口"), enabledByDefault: false, actions: [],
                                                               optional: [Capability.external.id, Capability.providers.id, Capability.translationVendors.id], provides: [.translateEngine], symbol: "server.rack")
    public var engine: any TranslationEngine { api }
    private let api: APIEngine

    public init(context: ComponentContext) throws(ActionError) {
        api = APIEngine(owner: context.owner, external: try context.service(.external), providers: try context.service(.providers), vendors: try context.service(.translationVendors))
    }
    public func perform(_ call: Invocation) async throws(ActionError) -> Content { throw .notAccepted }
    public func shutdown() async throws(ActionError) { await api.stop() }
}
