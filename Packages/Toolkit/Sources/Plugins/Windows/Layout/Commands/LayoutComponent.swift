import Contracts
import CoreGraphics

/// 窗口布局：把别的应用的窗口放到分区里。只认调用带来的目标窗口，自己不找「当前窗口」，所以菜单、搜索、快捷键作用于同一扇（A33）。
public final class LayoutComponent: Component {
    static let sync: ActionID = "windows.sync"
    public nonisolated static let manifest = ComponentManifest(
        id: "windows.layout", title: "窗口布局", summary: "把窗口放到半屏、四角或三分之一", enabledByDefault: false,
        actions: LayoutAction.allCases.map(\.descriptor) + [
            // 开启后、启动后、设置改动后由宿主发起，不出现在任何界面上。
            ActionDescriptor(id: "windows.sync", title: "窗口布局", symbol: "rectangle.split.2x1", entries: [.resume, .settings]),
        ],
        optional: [Capability.handoff.id, Capability.preferences.id, Capability.notices.id, Capability.permissions.id],
        permissions: [.accessibility: "用来移动窗口，不读取屏幕。"],
        storedData: ["间距、排除的应用"], symbol: "rectangle.split.2x1",
        surfaces: [.windowSnap, .windowPanel], resume: "windows.sync")

    private(set) var settings: LayoutSettings
    let engine: LayoutEngine
    /// 拖动吸附松手时先记下，紧接着的那次调用取走。
    var pendingDrop: PendingDrop?
    private let owner: Owner
    /// 测试整份换成替身。
    var environment: LayoutEnvironment { get { engine.environment } set { engine.environment = newValue } }
    private let handoff: (any ActionHandoff)?, preferences: (any Preferences)?, notices: (any Notices)?, permissions: (any PermissionGate)?
    /// 用户正在用的应用，本应用自己不算。只在有排除名单时跟随。
    private var front: AppIdentity?, frontWatch: Subscription?, permissionWatch: Subscription?
    private var isFrontExcluded = false { didSet { if oldValue != isFrontExcluded { handoff?.changes.send() } } }
    /// 提示上的按钮发起的还原。
    private var follow: Task<Void, Never>?

    public init(context: ComponentContext) throws(ActionError) {
        owner = context.owner
        handoff = try? context.service(.handoff); preferences = try? context.service(.preferences)
        notices = try? context.service(.notices); permissions = try? context.service(.permissions)
        engine = LayoutEngine(owner: owner, environment: .system)
        settings = .load(from: preferences)
    }

    // MARK: 动作

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        align()
        if call.action == Self.sync { return .empty }
        guard let action = LayoutAction(call.action), action.isDelivered else { throw .notAccepted }
        let drop = takeDrop(for: call)
        // 自己的窗口不排：动它要绕回本进程，也没有意义（WIN-04）。
        guard case .window(let window) = call.target, window.processID != environment.ownProcess else { throw tell(.noWindow) }
        let app = environment.apps.identity(of: window.processID)
        if settings.excludes(app) { throw .notAccepted }
        let report = try await engine.apply(action, to: window, drop: drop) { self.settings }
        guard let notice = LayoutNotice(report.ending, app: app, canRestore: engine.book[window] != nil) else {
            notices?.dismiss(key: LayoutNotice.key)   // 上一次的「不能移动」不该留在做成了的这一次旁边
            return .empty
        }
        let error = tell(notice, near: report.frame) { [weak self] in self?.follow(notice.remedy, app: app, window: window) }
        if notice.isFailure { throw error }
        return .empty
    }
    private func takeDrop(for call: Invocation) -> PendingDrop? {
        guard call.source == .windowSnap else { return nil }
        defer { pendingDrop = nil }
        return pendingDrop.flatMap { call.target == .window($0.window) ? $0 : nil }
    }
    /// 显示提示，返回相应的失败：已经说清楚了，宿主只记录、不再弹窗。
    private func tell(_ notice: LayoutNotice, near frame: CGRect? = nil, onButton: (@MainActor () -> Void)? = nil) -> ActionError {
        notices?.show(notice.notice(near: frame), onButton: notice.remedy == nil ? nil : onButton)
        return .failed(.told, notice.title)
    }
    private func follow(_ remedy: LayoutNotice.Remedy?, app: AppIdentity?, window: ScreenTarget.Window) {
        notices?.dismiss(key: LayoutNotice.key)
        guard owner.isActive else { return }
        switch remedy {
        case .exclude:
            guard let app else { return }
            settings = LayoutSettings.update(in: preferences) { $0.exclude(app) }
            watchFront()
            handoff?.changes.send()   // 设置页开着时跟着多出这一行
        case .restore, .retry:
            follow?.cancel()
            follow = Task { [weak self, handoff] in
                do throws(ActionError) {
                    try await handoff?.perform(LayoutAction.restore.id, at: .windowPanel, input: .empty, version: nil, target: .window(window))
                } catch { if error == .stale { _ = self?.tell(.noWindow) } }   // 其余的要么已在提示里说过，要么用户刚在授权窗里答过
            }
        case nil: break
        }
    }

    // MARK: 可用性

    public func availability(of action: ActionID) -> ActionError? {
        guard let layout = LayoutAction(action) else { return nil }
        // 返回不接受，宿主就放开全局键、收起菜单行。
        if !layout.isDelivered || isFrontExcluded { return .notAccepted }
        if let permissions, permissions.wasAsked(.accessibility), !permissions.isGranted(.accessibility) { return .notAccepted }   // 拒绝之后键不占着（WIN-02）
        return nil
    }
    /// 重读设置并跟上它。没有常驻的东西时什么也不听。
    private func align() {
        settings = .load(from: preferences)
        if permissionWatch == nil { permissionWatch = permissions?.changes.observe { [weak self] in self?.handoff?.changes.send() } }
        watchFront()
    }
    private func watchFront() {
        if settings.excluded.isEmpty { frontWatch = nil; front = nil } else if frontWatch == nil {
            front = environment.apps.front
            frontWatch = environment.apps.onFrontChange { [weak self] in
                guard let self else { return }
                front = $0
                isFrontExcluded = settings.excludes($0)
            }
        }
        isFrontExcluded = settings.excludes(front)
    }

    public func shutdown() async throws(ActionError) {
        frontWatch = nil; permissionWatch = nil; front = nil; pendingDrop = nil
        follow?.cancel()
        await follow?.value
        follow = nil
        await engine.finish()
    }
}
