import Foundation

/// 路由看到的插件运行时。PluginRuntime 实现，测试可替换。
@MainActor public protocol ComponentHost: AnyObject {
    var changes: ChangeSignal { get }
    /// 能否接受新调用；停用、正在停止、被隔离时返回原因。宿主组件永远返回 nil。
    func admission(of component: ComponentID) -> ActionError?
    /// 仅返回已存在的实例，不创建。
    func liveInstance(of component: ComponentID) -> (any Component)?
    /// 取得实例与本次启用的身份，必要时创建。同步执行，不会并发创建两份。
    func activate(_ component: ComponentID) throws(ActionError) -> (any Component, Owner)
    /// 组件的类型，供路由调用静态方法（`wantsResume`、`lift`）；不创建实例。
    func type(of component: ComponentID) -> (any Component.Type)?
}
extension ComponentHost {
    public func type(of component: ComponentID) -> (any Component.Type)? { nil }
}

/// 所有入口（菜单、搜索、快捷键、拖入、选词）看到的命令中心。CommandRouter 实现。
@MainActor public protocol CommandCenter: AnyObject {
    var catalog: Catalog { get }
    /// 可用性或会话可能变了，入口收到后重新读取。
    var changes: ChangeSignal { get }
    /// 唯一的可用性判断。只读，不创建实例、不请求权限。nil 表示可用。
    /// - Parameter kind: nil 表示只问「这个入口现在能不能用」，不核对输入。
    func availability(of action: ActionID, kind: Content.Kind?, from entry: EntryID) -> ActionError?
    func actions(for kind: Content.Kind, target: ScreenTarget?, from entry: EntryID) -> [ActionDescriptor]
    /// 尚未返回的调用。`action.controls` 非空的才显示在「活动任务」。
    var sessions: [Session] { get }
    /// 同步完成全部判断并登记会话，返回可等待的终态。
    /// 相同编号重复到达只执行一次：在途的共享同一终态，已结束的得到 `.stale`。
    @discardableResult
    func start(_ call: Invocation) throws(ActionError) -> Task<Result<Content, ActionError>, Never>
    /// 编号不匹配、会话已结束或动作不支持该控制时什么也不做。
    func control(_ control: SessionControl, session: InvocationID)
    /// 此刻发 `.reveal` 有没有界面可回。已经开始、不在收尾的只看声明了没有；其余问组件。
    func canReveal(_ session: InvocationID) -> Bool
    func cancel(_ session: InvocationID)
    /// 各组件正在保持的状态，按目录次序。只问已存在的实例，不创建。
    var holdings: [Holding] { get }
    /// 各组件正在做的后台的事，按目录次序。只问已存在的实例，不创建。
    var activities: [(component: ComponentID, activity: Activity)] { get }
    /// 已开启组件的搜索来源，只读清单。
    var searchSources: [(component: ComponentID, source: SearchSourceDescriptor)] { get }
    /// 向一个来源查询，首次查询才创建实例。组件停用后到达的批次不会送到 `update`。来源不存在或组件不可用返回 nil。
    func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>?
    /// 转给这个来源的 `SearchProviding.lift`，不创建实例。
    func liftSearch(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)?
    /// 同上，带上现在的位置标签，转给带位置的那个 `lift`。默认调用不带位置的。
    func liftSearch(_ source: String, _ text: String, at place: SearchToken?) -> (tokens: [SearchToken], rest: String)?
    /// 转给这个来源的 `SearchProviding.token`，不创建实例。来源没开启、答不了，都是 nil（也是默认实现）。
    func searchToken(_ source: String, for file: URL) -> SearchToken?
    /// 面板收起。只通知已有实例的来源。
    func searchEnded(_ session: UUID)
}
extension CommandCenter {
    public func canReveal(_ session: InvocationID) -> Bool { false }
    public var holdings: [Holding] { [] }
    public var activities: [(component: ComponentID, activity: Activity)] { [] }
    public var searchSources: [(component: ComponentID, source: SearchSourceDescriptor)] { [] }
    public func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? { nil }
    public func liftSearch(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)? { nil }
    public func liftSearch(_ source: String, _ text: String, at place: SearchToken?) -> (tokens: [SearchToken], rest: String)? { liftSearch(source, text) }
    public func searchToken(_ source: String, for file: URL) -> SearchToken? { nil }
    public func searchEnded(_ session: UUID) {}
}
