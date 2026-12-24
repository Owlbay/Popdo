import CoreGraphics
import Foundation

/// 组件的执行部分。首次调用时才创建，停用后丢弃。
@MainActor public protocol Component: AnyObject {
    nonisolated static var manifest: ComponentManifest { get }
    /// 只保存依赖，不做重活、不开监听、不请求权限。
    init(context: ComponentContext) throws(ActionError)

    /// 返回或抛出即唯一终态。持续动作（含等待用户框选）的 perform 在整个会话期间不返回；
    /// 打开窗口类动作（编辑、贴图）窗口就绪即返回。必须响应 Task 取消。
    func perform(_ call: Invocation) async throws(ActionError) -> Content
    /// 实例存在时的额外条件，如「没有隐藏的贴图」。须立即返回、无副作用。
    func availability(of action: ActionID) -> ActionError?
    /// 同一个条件，按从哪个入口来分开答；宿主只问这一个，不写就等于上面那个。只想放开全局键、留着菜单与搜索里的入口时，对 `.hotkey` 返回 `.notAccepted`。
    /// 答案变了照旧调 `handoff.changes.send()`。
    func availability(of action: ActionID, from entry: EntryID) -> ActionError?
    /// 同步送达，保证暂停、继续、结束的先后；耗时收尾留在 perform 里做。
    func control(_ control: SessionControl, session: InvocationID)
    /// 还没开始、或正在收尾的会话，此刻收到 `.reveal` 能不能把界面带回来，如停在准备条上。须立即返回、无副作用。
    func canReveal(_ session: InvocationID) -> Bool
    /// 路由记着在收尾的会话，其实已经从头再来、还没报出新的计时或 `isRestart`，此刻的「结束」仍要送达。真在收尾时须为假，否则会重复收尾。须立即返回、无副作用。
    func canFinish(_ session: InvocationID) -> Bool
    /// 停用、退出前由宿主汇总数量，一次问用户。
    var unsaved: [UnsavedItem] { get }
    /// 正在保持、要让用户知道的状态，如「隐藏着 3 张贴图」。须立即返回、无副作用；没有就不报，不报数量为 0 的。
    var holdings: [Holding] { get }
    /// 正在做的后台的事。须立即返回、无副作用；变了照 `holdings` 的做法调 `handoff.changes.send()`。
    var activities: [Activity] { get }
    /// 清单写了 `resume` 时，宿主在发起它之前先问。只读偏好与目录，不创建实例；为假就不恢复。
    static func wantsResume(_ probe: ResumeProbe) -> Bool
    /// 此时用户已全部确认、入口已撤销、在途调用已取消（不响应取消的可能仍未返回）。关窗、撤监听、
    /// 取消并等待自己的 Task、显式释放全部引用。返回后本组件在账本上必须为零。
    /// 超过宽限、抛错或账上有余都显示「释放失败」，重试时会在同一实例上再次调用，因此必须可重入；
    /// 宿主保证不会同时有两次在跑。
    func shutdown() async throws(ActionError)
}
extension Component {
    public func availability(of action: ActionID) -> ActionError? { nil }
    public func availability(of action: ActionID, from entry: EntryID) -> ActionError? { availability(of: action) }
    public func control(_ control: SessionControl, session: InvocationID) {}
    public func canReveal(_ session: InvocationID) -> Bool { false }
    public func canFinish(_ session: InvocationID) -> Bool { false }
    public var unsaved: [UnsavedItem] { [] }
    public var holdings: [Holding] { [] }
    public var activities: [Activity] { [] }
    public static func wantsResume(_ probe: ResumeProbe) -> Bool { true }
}

/// `wantsResume` 能看到的东西。
@MainActor public struct ResumeProbe {
    public let preferences: any Preferences
    /// 这一类的数据目录；不存在返回 nil，不创建。
    public let folder: (DataClass) -> URL?
    public init(preferences: any Preferences, folder: @escaping (DataClass) -> URL?) { self.preferences = preferences; self.folder = folder }
}

/// 组件正在保持的一种状态，菜单栏一行一个，点了就执行 `action`。
public struct Holding: Equatable, Sendable {
    public var title: String, symbol: String
    public var count: Int
    /// 本组件自己的动作，须能从菜单发起。
    public var action: ActionID
    /// 状态文字，如「正在记录」「1 张隐藏」。有它时 `count` 可以传 0，0 不画徽章。
    public var detail: String?
    /// 排在 `action` 之后的其他动作，同样是本组件自己的。
    public var more: [ActionID]
    /// 菜单栏另有写法时给：菜单改列这几行，空数组即不列；nil 即菜单也用这一条。「正在运行」页不看它。
    public var menu: [Holding]?
    public init(title: String, symbol: String, count: Int, action: ActionID, detail: String? = nil, more: [ActionID] = [], menu: [Holding]? = nil) {
        self.title = title; self.symbol = symbol; self.count = count; self.action = action
        self.detail = detail; self.more = more; self.menu = menu
    }
}

public struct UnsavedItem: Identifiable, Sendable {
    /// 以内容版本为标识：询问期间又有修改就是新的一项，会重新询问。
    public let id: ContentVersion
    public let title: String
    /// 只标记为已保存，**不得关闭窗口或释放内容**：同批后面一项可能失败，那时整个插件要保持原状（PLG-06）。
    /// 成功后该项从 `unsaved` 消失；用户取消保存面板抛 `.cancelled`，失败时内容保持原样。
    public let save: @MainActor @Sendable () async throws(ActionError) -> Void
    /// 一句现状，如「编辑中」。
    public let detail: String?
    public let thumbnail: CGImage?
    /// 保存到了哪里。做成闭包，因为 `save` 不返回结果、这个值自己也不会变：`save` 成功之后再调用才有。
    public let savedLocation: @MainActor @Sendable () -> URL?
    /// 把这一份调到用户眼前，「正在运行」页的「打开」用。它已经关了就什么都不做。
    public let reveal: @MainActor @Sendable () -> Void
    public init(id: ContentVersion, title: String,
                save: @escaping @MainActor @Sendable () async throws(ActionError) -> Void,
                detail: String? = nil, thumbnail: CGImage? = nil,
                savedLocation: @escaping @MainActor @Sendable () -> URL? = { nil },
                reveal: @escaping @MainActor @Sendable () -> Void = {}) {
        self.id = id; self.title = title; self.save = save
        self.detail = detail; self.thumbnail = thumbnail; self.savedLocation = savedLocation; self.reveal = reveal
    }
}

/// 带类型的能力钥匙。协议和钥匙由能力所在目标定义，新增服务不改 Contracts。
public struct Capability<Service>: Sendable {
    public let id: CapabilityID
    public init(_ id: CapabilityID) { self.id = id }
}

/// 组件能接触到的全部外界。
@MainActor public struct ComponentContext {
    public let owner: Owner
    private let resolve: (CapabilityID) -> Any?

    /// 由 CapabilityAccess 构造并过滤未声明的能力；组件测试可直接传替身。
    public init(owner: Owner, resolve: @escaping (CapabilityID) -> Any?) {
        self.owner = owner; self.resolve = resolve
    }
    /// 清单没声明、或宿主没登记，都抛 `.missing`；停用后抛 `.disabled`。
    public func service<S>(_ key: Capability<S>) throws(ActionError) -> S {
        try owner.checkActive()
        guard let service = resolve(key.id) as? S else { throw .missing(key.id) }
        return service
    }
}
