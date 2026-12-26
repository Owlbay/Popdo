import Contracts
import ExternalRequests
import Providers
import TranslateCommon
import Words

/// 模型翻译：把原文交给用户自己配的本机或远端模型。没有面向用户的动作，只给文字翻译提供引擎；可单独关闭。
public final class TranslateModelComponent: TranslationEngineSource {
    public nonisolated static let manifest = ComponentManifest(id: "translate.model", title: name("模型翻译"), enabledByDefault: false, actions: [],
                                                               optional: [Capability.external.id, Capability.providers.id], provides: [.translateEngine], symbol: "cube")
    public var engine: any TranslationEngine { model }
    private let model: ModelEngine

    public init(context: ComponentContext) throws(ActionError) {
        model = ModelEngine(owner: context.owner, external: try context.service(.external), providers: try context.service(.providers))
    }
    public func perform(_ call: Invocation) async throws(ActionError) -> Content { throw .notAccepted }
    public func shutdown() async throws(ActionError) { await model.stop() }
}
