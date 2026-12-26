import Contracts
import ToolkitTestSupport
import TranslateCommon

extension Capability where Service == FakeTranslationEngine {
    fileprivate static var localEngine: Self { Self("test.engine.local") }
    fileprivate static var remoteEngine: Self { Self("test.engine.remote") }
}
/// 本机引擎，编号与系统翻译相同，所以是默认首选。
public final class FakeLocalEngine: TranslationEngineSource {
    public nonisolated static let manifest = ComponentManifest(id: "translate.system", title: "系统翻译", enabledByDefault: true, actions: [], optional: ["test.engine.local"], provides: [.translateEngine])
    public let engine: any TranslationEngine
    public init(context: ComponentContext) throws(ActionError) { engine = try context.service(.localEngine) }
    public func perform(_ call: Invocation) async throws(ActionError) -> Content { throw .notAccepted }
    public func shutdown() async throws(ActionError) {}
}
/// 外接引擎，两份服务配置：`deepl`、`youdao`。
public final class FakeRemoteEngine: TranslationEngineSource {
    public nonisolated static let manifest = ComponentManifest(id: "translate.remote", title: "翻译接口", enabledByDefault: true, actions: [], optional: ["test.engine.remote"], provides: [.translateEngine])
    public let engine: any TranslationEngine
    public init(context: ComponentContext) throws(ActionError) { engine = try context.service(.remoteEngine) }
    public func perform(_ call: Invocation) async throws(ActionError) -> Content { throw .notAccepted }
    public func shutdown() async throws(ActionError) {}
}

/// 首选替身。
@MainActor public final class FakeRoutePreference: RoutePreference {
    public let changes = ChangeSignal()
    public var preferred = PreferredRoute.builtIn { didSet { changes.send() } }
    public var title = "系统翻译"
    public init() {}
}
/// 记下写了什么字。
@MainActor public final class TextClipboard: Clipboard {
    public private(set) var texts: [String] = []
    public var error: ActionError?
    public init() {}
    public func write(_ content: Content) async throws(ActionError) {
        if let error { throw error }
        guard case .text(let text) = content else { throw .notAccepted }
        texts.append(text)
    }
    public func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content { throw .notAccepted }
}
/// 交接替身：`offers` 决定结果窗里看得到哪些动作。
@MainActor public final class FakeResultHandoff: ActionHandoff {
    public let changes = ChangeSignal()
    public var offers: [ActionDescriptor] { didSet { changes.send() } }
    public var error: ActionError?
    public private(set) var performed: [(action: ActionID, entry: EntryID, input: Content)] = []
    public init(_ offers: [ActionDescriptor] = [FakeResultHandoff.pin]) { self.offers = offers }
    public static let pin = ActionDescriptor(id: "capture.pin.pin", title: "钉住", accepts: [.image, .text, .lines], entries: [.resultPanel])
    public func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor] {
        offers.filter { $0.entries.contains(entry) && $0.accepts.contains(kind) }
    }
    public func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?, target: ScreenTarget?) async throws(ActionError) -> Content {
        if let error { throw error }
        performed.append((action, entry, input))
        return .empty
    }
}

/// 翻译插件的测试台：路由、运行时、引擎目录都是真的；引擎、首选、剪贴板、交接是替身。
@MainActor public final class TranslateBench {
    public static let system = RouteInfo(id: .system, title: "系统翻译", symbol: "display", isExternal: false)
    public static let deepL = RouteInfo(id: TranslationRoute(engine: "translate.remote", service: "deepl"), title: "DeepL", symbol: "server.rack", isExternal: true)
    public static let youdao = RouteInfo(id: TranslationRoute(engine: "translate.remote", service: "youdao"), title: "有道", symbol: "server.rack", isExternal: true)

    public let bench: Bench, local = FakeTranslationEngine([TranslateBench.system]), remote = FakeTranslationEngine([TranslateBench.deepL, TranslateBench.youdao])
    public let preference = FakeRoutePreference(), clipboard = TextClipboard(), handoff = FakeResultHandoff(), directory: LiveEngineDirectory

    /// - Parameters:
    ///   - components: 被测的组件，如面板。
    ///   - others: 别的插件的组件，一个一插件。混在一起的话，它们开着就关不掉翻译的公共部分。
    ///   - engines: 装着哪些引擎；空即一个都没有。
    public init(_ components: [any Component.Type] = [], others: [any Component.Type] = [], engines: [any Component.Type] = [FakeLocalEngine.self, FakeRemoteEngine.self]) {
        let types = components + engines
        bench = Bench([PluginManifest(id: "translate", title: "翻译", components: types.map { $0.manifest })]
            + others.map { PluginManifest(id: PluginID($0.manifest.id.rawValue + ".plugin"), title: $0.manifest.title, components: [$0.manifest]) }, types: types + others, grace: .seconds(3))   // 与正式的一样：同批用例抢着主线程时，200 毫秒收不完
        directory = LiveEngineDirectory(catalog: bench.router.catalog, host: bench.runtime)
        let (local, remote, directory, preference, clipboard, handoff) = (local, remote, directory, preference, clipboard, handoff)
        bench.addHostServices()
        bench.capabilities.register(.localEngine) { _ in local }
        bench.capabilities.register(.remoteEngine) { _ in remote }
        bench.capabilities.register(.translationDirectory) { _ in directory }
        bench.capabilities.register(.routePreference) { _ in preference }
        bench.capabilities.register(.clipboard) { _ in clipboard }
        bench.capabilities.register(.handoff) { _ in handoff }
        local.answersAtOnce()
        remote.waitsForConfirm()
    }
    public func prefer(_ route: RouteInfo) {
        preference.title = route.title
        preference.preferred = route.id.service.map(PreferredRoute.service) ?? .builtIn
    }
}
