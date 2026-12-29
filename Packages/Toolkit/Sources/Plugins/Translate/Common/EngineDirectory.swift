import AppKit
import Contracts

/// 面板找引擎的唯一途径。
@MainActor public protocol EngineDirectory: AnyObject {
    /// 装着的引擎组件，按清单里的次序。不创建实例。
    var engines: [EngineInfo] { get }
    /// 已开启的引擎给出的全部路线，次序同上。会创建已开启引擎的实例，关着的不碰。
    var routes: [RouteInfo] { get }
    /// 引擎组件关着时抛原因。
    func engine(for route: TranslationRoute) throws(ActionError) -> any TranslationEngine
    /// 引擎开关、路线变了。凭据结束即撤掉全部监听，没有窗口时因此什么也不听。
    func observe(_ body: @escaping @MainActor () -> Void) -> Subscription
}
public struct EngineInfo: Sendable, Equatable {
    public var id: ComponentID, title: String, isOn: Bool
    public init(id: ComponentID, title: String, isOn: Bool) { self.id = id; self.title = title; self.isOn = isOn }
}
extension Capability where Service == any EngineDirectory { public static var translationDirectory: Self { Self("translate.directory") } }

public final class LiveEngineDirectory: EngineDirectory {
    private let manifests: [ComponentManifest]
    /// 运行时持有组件，组件持有目录，所以这里不能再强引用回去。
    private weak var host: (any ComponentHost)?
    public init(catalog: Catalog, host: any ComponentHost) {
        manifests = catalog.components.filter { $0.provides.contains(.translateEngine) }
        self.host = host
    }
    public var engines: [EngineInfo] { manifests.map { EngineInfo(id: $0.id, title: $0.title, isOn: isOn($0.id)) } }
    private func isOn(_ id: ComponentID) -> Bool { if let host { host.admission(of: id) == nil } else { false } }
    public var routes: [RouteInfo] { live.flatMap(\.engine.routes) }
    private var live: [any TranslationEngineSource] { manifests.compactMap { manifest in (try? host?.activate(manifest.id))?.0 as? any TranslationEngineSource } }

    public func engine(for route: TranslationRoute) throws(ActionError) -> any TranslationEngine {
        guard let host else { throw .disabled(route.engine) }
        let (instance, owner) = try host.activate(route.engine)
        guard let source = instance as? any TranslationEngineSource else { throw .missing(.translateEngine) }
        return GuardedEngine(source.engine, owner)
    }
    public func observe(_ body: @escaping @MainActor () -> Void) -> Subscription {
        let watch = Watch(self, body)
        return Subscription { watch.end() }
    }

    /// 引擎关了再开是新的实例，所以开关一变就重新接一遍各引擎的变化。
    @MainActor private final class Watch {
        private let directory: LiveEngineDirectory, body: @MainActor () -> Void
        private var host: Subscription?, engines: [(engine: any TranslationEngine, token: Subscription)] = []
        private var isBusy = false
        init(_ directory: LiveEngineDirectory, _ body: @escaping @MainActor () -> Void) {
            self.directory = directory; self.body = body
            host = directory.host?.changes.observe { [weak self] in self?.hostChanged() }
            follow()
        }
        private func hostChanged() {
            if isBusy { return }   // 下面创建实例也会让宿主发一次变化
            follow()
            body()
        }
        private func follow() {
            isBusy = true; defer { isBusy = false }
            let now = directory.live.map(\.engine)
            engines.removeAll { old in !now.contains { $0 === old.engine } }
            for engine in now where !engines.contains(where: { $0.engine === engine }) {
                engines.append((engine, engine.changes.observe { [weak self] in self?.body() }))
            }
        }
        func end() { host = nil; engines = [] }
    }
}

/// 引擎的边界：它的 Owner 一作废，就不再转发任何事件。迟到的片段在这里挡住，不靠每个引擎自觉。
@MainActor private final class GuardedEngine: TranslationEngine {
    private let engine: any TranslationEngine, owner: Owner
    init(_ engine: any TranslationEngine, _ owner: Owner) { self.engine = engine; self.owner = owner }
    var routes: [RouteInfo] { engine.routes }
    var changes: ChangeSignal { engine.changes }
    func languages(for route: TranslationRoute) async -> (from: [LanguageOption], to: [LanguageOption]) { await engine.languages(for: route) }
    func start(_ request: TranslationRequest, on stage: any TranslationStage) -> any TranslationRun { GuardedRun(engine.start(request, on: stage), owner) }
}
/// 不论引擎怎样，出去的都是「若干事件加恰好一个终态」。
@MainActor private final class GuardedRun: TranslationRun {
    let events: AsyncStream<TranslationEvent>
    private let out: AsyncStream<TranslationEvent>.Continuation, run: any TranslationRun
    private var isOver = false, isWaiting = false, pump: Task<Void, Never>?, revoked: Subscription?

    init(_ run: any TranslationRun, _ owner: Owner) {
        self.run = run
        (events, out) = AsyncStream.makeStream()
        pump = Task { [weak self, events = run.events] in
            for await event in events { self?.pass(event) }
            self?.end(.interrupted)   // 引擎没给终态就停了
        }
        revoked = owner.onRevoke { [weak self] in self?.end(.engineClosed) }
    }
    private func pass(_ event: TranslationEvent) {
        if isOver { return }
        switch event {
        case .finished, .failed: finish(event)
        case .waiting: isWaiting = true; out.yield(event)
        default: out.yield(event)
        }
    }
    private func end(_ failure: TranslationFailure) {
        if isOver { return }
        finish(.failed(failure))
        run.cancel()
    }
    private func finish(_ event: TranslationEvent) {
        isOver = true
        out.yield(event); out.finish()
        pump?.cancel(); revoked = nil
    }
    /// 确认框弹出来之前面板还停在待发送，连按两下不能变成两次确认（SVC-05）。
    func proceed(mayAsk: Bool) {
        guard !isOver, isWaiting else { return }
        isWaiting = false
        run.proceed(mayAsk: mayAsk)
    }
    func proceed() { proceed(mayAsk: true) }
    /// 不等引擎：它卡住时界面也要当场回来。
    func cancel() { end(.cancelled) }
}
