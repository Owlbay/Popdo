import AppKit
import Contracts

public struct TranslationRequest: Sendable, Equatable {
    /// 按换行拆好，不含空行；顺序即原文顺序。
    public var segments: [String]
    /// nil 是自动。
    public var from: LanguageID?
    public var to: LanguageID
    public var route: TranslationRoute
    public init(segments: [String], from: LanguageID?, to: LanguageID, route: TranslationRoute) {
        self.segments = segments; self.from = from; self.to = to; self.route = route
    }
}
public struct TranslationOutput: Sendable, Equatable {
    /// 整段译文。
    public var text: String
    /// 与 `request.segments` 逐段对齐时才有；对不上就给 nil，不得凑数。
    public var segments: [String]?
    /// 认不出时为 nil。模型不需要知道源语言也能译，不该为此拦下。
    public var from: LanguageID?
    public init(text: String, segments: [String]? = nil, from: LanguageID?) { self.text = text; self.segments = segments; self.from = from }
}

public enum TranslationEvent: Sendable, Equatable {
    case detected(LanguageID)
    /// 引擎停下，等 `proceed()`。下载或确认被用户取消后再发一次。
    case waiting(Waiting)
    case working(Working)
    /// 到此刻为止的全文，不是增量：丢掉中间几帧也不会错字。
    case partial(String)
    // 下面两个是终态，恰好来一个。
    case finished(TranslationOutput)
    case failed(TranslationFailure)
}
public enum Waiting: Sendable, Equatable { case pack(LanguageID), confirm }
public enum Working: Sendable, Equatable { case downloading(LanguageID), sending, receiving }
public enum TranslationFailure: Error, Sendable, Equatable {
    public enum Unit: Sendable { case characters, segments, kilobytes }
    public enum Quota: Sendable { case monthly, balance }
    /// 说清原因之后给哪个按钮：服务设置…，或换服务。
    public enum Remedy: Sendable { case setUp, changeService }
    case cancelled, unknownLanguage, unsupported(LanguageID), sameLanguage(LanguageID)
    case tooLong(count: Int, limit: Int, unit: Unit)
    case needsSetup, badKey, forbidden, rateLimited, quota(Quota)
    case offline, unreachable, server(Int?), timeout(billed: Bool), interrupted, clockSkew, redirected, badReply
    /// 厂商说得清、上面都装不下的原因。文字是适配器自己写的中文，不照搬回复，面板原样显示。
    case refused(String, Remedy)
    /// 限制生效、引擎关闭：已收到的片段一并丢弃（SVC-06）。
    case systemOnly, engineClosed
}

/// 一次翻译：一串事件加恰好一个终态。
@MainActor public protocol TranslationRun: AnyObject {
    /// 只消费一次；终态之后结束。
    var events: AsyncStream<TranslationEvent> { get }
    /// 回答 `waiting`：开始下载，或弹出确认框。
    /// 经目录拿到的引擎，一次 `waiting` 只会收到一次；连按的、没在等的都挡在外面。
    func proceed()
    /// 同上，但 `mayAsk` 为假时绝不弹框：不能直接往前走，就再发一次同样的 `waiting`。
    /// 给出过 `RouteInfo.skipsConfirm` 的引擎必须自己实现；默认实现在不许问时什么也不做。
    func proceed(mayAsk: Bool)
    /// 随时可调；以 `.failed(.cancelled)` 结束。
    func cancel()
}
extension TranslationRun {
    public func proceed(mayAsk: Bool) { if mayAsk { proceed() } }
}
@MainActor public protocol TranslationEngine: AnyObject {
    /// 立即返回，不探测网络。
    var routes: [RouteInfo] { get }
    var changes: ChangeSignal { get }
    func languages(for route: TranslationRoute) async -> (from: [LanguageOption], to: [LanguageOption])
    func start(_ request: TranslationRequest, on stage: any TranslationStage) -> any TranslationRun
}
/// 引擎要窗口的地方：系统翻译的承载视图、下载框、发送确认框。
@MainActor public protocol TranslationStage: AnyObject {
    var window: NSWindow? { get }
    /// 挂一块不可见视图，返回撤下它的闭包。
    func mount(_ view: NSView) -> @MainActor () -> Void
    /// 弹窗前调用，弹完执行返回的闭包。窗口面板里什么也不做，选区里先让开。
    func stepAside() -> @MainActor () -> Void
}
/// 引擎组件遵守它，目录据此取出引擎。
@MainActor public protocol TranslationEngineSource: Component { var engine: any TranslationEngine { get } }
