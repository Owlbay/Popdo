import Contracts
import TranslateCommon
import Words

/// 系统翻译。没有面向用户的动作，只给文字翻译提供引擎；可单独关闭。
public final class TranslateSystemComponent: TranslationEngineSource {
    public nonisolated static let manifest = ComponentManifest(id: "translate.system", title: name("系统翻译"), enabledByDefault: true, actions: [], provides: [.translateEngine], symbol: "display")
    public var engine: any TranslationEngine { system }
    let system: SystemEngine

    public init(context: ComponentContext) throws(ActionError) { system = SystemEngine(owner: context.owner) }
    public func perform(_ call: Invocation) async throws(ActionError) -> Content { throw .notAccepted }
    public func shutdown() async throws(ActionError) { await system.stop() }
}
