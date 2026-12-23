/// 路由看到的插件运行时。PluginRuntime 实现，测试可替换。
@MainActor public protocol ComponentHost: AnyObject {
    var changes: ChangeSignal { get }
    /// 能否接受新调用；停用、正在停止、被隔离时返回原因。宿主组件永远返回 nil。
    func admission(of component: ComponentID) -> ActionError?
    /// 仅返回已存在的实例，不创建。
    func liveInstance(of component: ComponentID) -> (any Component)?
    /// 取得实例与本次启用的身份，必要时创建。同步执行，不会并发创建两份。
    func activate(_ component: ComponentID) throws(ActionError) -> (any Component, Owner)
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
    func cancel(_ session: InvocationID)
    /// 各组件正在保持的状态，按目录次序。只问已存在的实例，不创建。
    var holdings: [Holding] { get }
}
extension CommandCenter {
    public var holdings: [Holding] { [] }
}
