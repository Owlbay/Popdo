import AppKit
import Contracts
import TranslateCommon

/// 按脚本吐事件的引擎。事件由测试一条条送，因此能停在任何一步，也能在取消、关闭之后继续送。
@MainActor public final class FakeTranslationEngine: TranslationEngine {
    public var routes: [RouteInfo] { didSet { changes.send() } }
    public let changes = ChangeSignal()
    /// 每次 `start` 当场执行；不设就停在那里等测试来送。
    public var onStart: (FakeRun) -> Void = { _ in }
    public private(set) var runs: [FakeRun] = []
    public var from: [LanguageOption] = [], to: [LanguageOption] = []
    /// 被问过几次支持的语言。
    public private(set) var languageQueries = 0
    public init(_ routes: [RouteInfo]) { self.routes = routes }

    public var last: FakeRun? { runs.last }
    public var requests: [TranslationRequest] { runs.map(\.request) }
    public func languages(for route: TranslationRoute) async -> (from: [LanguageOption], to: [LanguageOption]) { languageQueries += 1; return (from, to) }
    public func start(_ request: TranslationRequest, on stage: any TranslationStage) -> any TranslationRun {
        let run = FakeRun(request, stage)
        runs.append(run)
        onStart(run)
        return run
    }
    /// 一开始就译好：每段前面加「译」。
    public func answersAtOnce(from language: LanguageID = "en") {
        onStart = { $0.finish(from: language) }
    }
    /// 像外接引擎那样先停在待发送，`proceed` 之后开始发送；真正确认过几次看 `FakeRun.proceeds`。
    public func waitsForConfirm() {
        onStart = { run in
            run.onProceed = { [unowned run] in run.send(.working(.sending)) }
            run.send(.waiting(.confirm))
        }
    }
}
/// 一次翻译。默认不理会取消，只记数：面板不能指望引擎自觉停下。
@MainActor public final class FakeRun: TranslationRun {
    public let request: TranslationRequest, events: AsyncStream<TranslationEvent>
    public private(set) weak var stage: (any TranslationStage)?
    public var onProceed: () -> Void = {}
    public private(set) var proceeds = 0, cancels = 0
    /// 放行里许不许弹确认框，按先后。
    public private(set) var asks: [Bool] = []
    private let out: AsyncStream<TranslationEvent>.Continuation
    init(_ request: TranslationRequest, _ stage: any TranslationStage) {
        self.request = request; self.stage = stage
        (events, out) = AsyncStream.makeStream()
    }
    public func proceed(mayAsk: Bool) { proceeds += 1; asks.append(mayAsk); onProceed() }
    public func proceed() { proceed(mayAsk: true) }
    public func cancel() { cancels += 1 }
    public func send(_ events: TranslationEvent...) { events.forEach { out.yield($0) } }
    /// 流自己断了，没有终态。
    public func drop() { out.finish() }
    public func finish(from language: LanguageID = "en") {
        let parts = request.segments.map { "译\($0)" }
        send(.finished(TranslationOutput(text: parts.joined(separator: "\n"), segments: parts, from: language)))
    }
}

/// 不显示的窗口位。
@MainActor public final class FakeStage: TranslationStage {
    public init() {}
    public var window: NSWindow? { nil }
    public func mount(_ view: NSView) -> @MainActor () -> Void { {} }
    public func stepAside() -> @MainActor () -> Void { {} }
}
