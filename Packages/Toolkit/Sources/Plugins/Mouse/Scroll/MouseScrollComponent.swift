import Contracts
import ScrollEvents
import Words

/// 鼠标滚动：反转滚轮的方向。自己不碰系统事件，只决定该不该有一次处理、每一格怎么判。
public final class MouseScrollComponent: Component {
    nonisolated static let toggle: ActionID = "mouse.scroll.toggle", sync: ActionID = "mouse.scroll.sync"
    nonisolated static let restart: ActionID = "mouse.scroll.restart", openSettings: ActionID = "mouse.scroll.openSettings"
    private nonisolated static let mouse = "computermouse"
    // 都不写必需权限：写了路由就会在执行前先要授权，连暂停也做不成（规格第 8 节）。
    public nonisolated static let manifest = ComponentManifest(
        id: "mouse.scroll", title: name("滚动"), summary: tr("反转鼠标滚轮的方向"), enabledByDefault: false,
        actions: [
            ActionDescriptor(id: "mouse.scroll.toggle", title: name("调整鼠标滚动"), aliases: synonyms("滚轮方向、反转滚轮、反向滚动、鼠标滚轮"), symbol: mouse,
                             entries: [.menu, .search, .hotkey, .settings], requires: [Capability.scrollEvents.id], entryTitles: [.settings: tr("暂停")], isToggle: true),
            // 开启后、启动后、设置改动后由宿主发起，不出现在任何界面上。
            ActionDescriptor(id: "mouse.scroll.sync", title: name("鼠标滚动"), symbol: mouse, entries: [.resume, .settings], requires: [Capability.scrollEvents.id]),
            // 后两个只给「正在运行」页与设置区的按钮用。
            ActionDescriptor(id: "mouse.scroll.restart", title: name("重新开始"), symbol: "arrow.clockwise", entries: [.settings], requires: [Capability.scrollEvents.id]),
            ActionDescriptor(id: "mouse.scroll.openSettings", title: name("打开系统设置"), symbol: "gearshape", entries: [.settings]),
        ],
        optional: [Capability.handoff.id, Capability.preferences.id, Capability.permissions.id, Capability.prompts.id, Capability.shortcuts.id, Capability.systemSettings.id],
        permissions: [.accessibility: tr("用来调整鼠标滚轮，不读取屏幕。")],
        background: tr("开着时调整滚轮的每一格，不记录。"),
        storedData: [tr("滚动设置、不调整的应用")], symbol: mouse, resume: "mouse.scroll.sync")

    private(set) var settings: MouseScrollSettings
    /// 界面照它说。出错以后重新开始的那一会儿仍是出错时的样子，免得文字一闪。
    private(set) var state = ScrollState.off
    private let owner: Owner, service: any ScrollEventsService
    private let handoff: (any ActionHandoff)?, preferences: (any Preferences)?, permissions: (any PermissionGate)?, door: SystemSettingsDoor?

    /// 现在的一次处理，与它自己最近报的状态。停在没授权、用不了、出错上的也还占着，要先收尾才能再开一次。
    private var session: (any ScrollSession)?, latest = ScrollState.off, rules: ScrollRules?, round = 0
    /// 停下了、还没收尾完的那一次，和等它的事。同时最多一个。
    private var retiring: (any ScrollSession)?, leaving: Task<Bool, Never>?
    private var permissionWatch: Subscription?, isClosed = false
    private struct Face: Equatable { var state: ScrollState, isPaused: Bool, hasWork: Bool }
    private var told: Face

    public init(context: ComponentContext) throws(ActionError) {
        owner = context.owner
        service = try context.service(.scrollEvents)
        handoff = try? context.service(.handoff); preferences = try? context.service(.preferences)
        permissions = try? context.service(.permissions); door = try? context.service(.systemSettings)
        settings = .load(from: preferences)
        told = Face(state: .off, isPaused: settings.isPaused, hasWork: settings.hasWork)
    }

    // MARK: 动作

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        let wasOn = isOn   // 用户看到的勾；对齐之后可能已经变了
        if permissionWatch == nil { permissionWatch = permissions?.changes.observe { [weak self] in self?.reconsider() } }
        settings = .load(from: preferences)
        switch call.action {
        case Self.sync: align()
        case Self.toggle: if wasOn { try pause() } else { try await resume() }
        case Self.restart: try await startOver()
        case Self.openSettings:
            guard let door else { throw .notAccepted }
            door.open()
        default: throw .notAccepted
        }
        return .empty
    }
    /// 打着勾时点：停下整个处理，不看授权，也不动「反转方向」。
    private func pause() throws(ActionError) {
        let saved = MouseScrollSettings.update(in: preferences) { $0.isPaused = true }
        settings.isPaused = true   // 没存成也要停：点它的人可能正滚不动
        align()
        if saved == nil { throw Self.unsaved }
    }
    /// 没打勾时点：取消暂停，重新开始；没授权就在这时请求。
    private func resume() async throws(ActionError) {
        guard settings.hasWork else { throw .notAccepted }
        guard let saved = MouseScrollSettings.update(in: preferences, { $0.isPaused = false; $0.crashes = 0 }) else { throw Self.unsaved }
        settings = saved
        align()
        // 没给就到此为止：用户刚答过，不抛「需要权限」，免得再弹一次。已经打开，之后授权了会自己开始。
        if !isGranted { guard try await permissions?.request(.accessibility) == true else { throw .cancelled } }
        if !isOn { try await startOver() }
    }
    /// 停掉现在这一次，等它收尾，再开始。
    private func startOver() async throws(ActionError) {
        stop()
        guard await isSettled() else {
            align()
            throw .failed(.internalError, tr("上一次的处理还没停下，稍后再试"))
        }
        align(again: true)
    }
    private static var unsaved: ActionError { .failed(.internalError, tr("设置没有保存成功")) }

    // MARK: 对齐

    private var isGranted: Bool { permissions?.isGranted(.accessibility) == true }
    /// 正在处理。菜单里的勾就看它。
    private var isOn: Bool {
        switch state {
        case .starting, .running, .passthrough: true
        case .off, .needsPermission, .refused, .failed: false
        }
    }
    /// 该不该有一次处理，只在这里决定：看两个开关、是否暂停、有没有授权。不请求授权。
    /// - Parameter again: 用户叫重新开始的。出错太多停下以后，只有这样才再开。
    private func align(again: Bool = false) {
        defer { tell() }
        guard !isClosed else { return }
        guard settings.hasWork, !settings.isPaused, isGranted else {
            stop()
            state = settings.hasWork && !settings.isPaused ? .needsPermission : .off
            return
        }
        let new = ScrollRules(settings)
        if let session {
            if new != rules { rules = new; session.update(new.policy) }
            return
        }
        if retiring != nil {
            // 正等着的，收尾完会再对齐一次；等过了仍没停下的，如实说停着。
            if leaving == nil { state = .failed }
            return
        }
        if state != .failed || again { begin(new) }
    }
    private func begin(_ new: ScrollRules) {
        round += 1
        do throws(ActionError) {
            session = try service.begin(new.policy, for: owner) { [weak self, round] in self?.follow($0, round) }
            rules = new
            follow(.starting, round)
        } catch { state = .failed }
    }
    private func follow(_ new: ScrollState, _ from: Int) {
        guard from == round, session != nil, new != .off else { return }
        latest = new
        if new == .starting { switch state { case .refused, .failed: return; default: break } }
        state = new
        tell()
    }
    /// 授权变了、请求答完了，或回到前台。宿主的答复在「部分」与「全部」之间看不出变化，所以不比较前后，每次都再试一次。
    /// 出错太多停下的不在此列，等用户点「重新开始」。
    private func reconsider() {
        switch latest {
        case .needsPermission, .refused: stop()
        case .off, .starting, .running, .passthrough, .failed: break
        }
        align()
    }
    /// 当场把滚轮还给系统，收尾在后面做。
    private func stop() {
        guard let session else { return }
        session.cancel()
        self.session = nil; rules = nil; latest = .off
        retiring = session
        retire()
    }
    private func retire() {
        guard let retiring, leaving == nil else { return }
        leaving = Task { [weak self] in
            let isGone = await retiring.finish()
            self?.retired(isGone)
            return isGone
        }
    }
    private func retired(_ isGone: Bool) {
        leaving = nil
        if isGone { retiring = nil }
        align()
    }
    /// 等停下的那一次收尾完。假是到时间还没完，可以再叫。
    private func isSettled() async -> Bool {
        if leaving == nil { retire() }
        while let leaving { guard await leaving.value else { return false } }
        return retiring == nil
    }
    /// 菜单的勾、设置页的那一行、「正在运行」都看这几样，变了才通知。
    private func tell() {
        let face = Face(state: state, isPaused: settings.isPaused, hasWork: settings.hasWork)
        guard face != told, !isClosed else { return }
        told = face
        handoff?.changes.send()
    }

    // MARK: 给界面看的

    /// 要用户处理的事。「正在运行」页与设置区说的是同一件，后者多一句怎么办。
    enum Trouble: CaseIterable {
        case blocked, partial, failed
        var reason: String {
            switch self {
            case .blocked: tr("系统没有放行")
            case .partial: tr("要对全部应用放行")
            case .failed: tr("出错太多，已停止调整")
            }
        }
        var line: String {
            switch self {
            case .blocked: tr("系统没有放行，在系统设置里把 Popdo 关掉再打开")
            case .partial: tr("要对全部应用放行，在系统设置里允许 Popdo 控制全部应用")
            case .failed: reason
            }
        }
        /// 不能指向开关：菜单看到有状态指着它就打勾。
        var remedy: ActionID { self == .failed ? MouseScrollComponent.restart : MouseScrollComponent.openSettings }
        var button: String { self == .failed ? tr("重新开始") : tr("打开系统设置") }
    }
    var trouble: Trouble? {
        switch state {
        case .refused(.blocked): .blocked
        case .refused(.partial): .partial
        case .failed: .failed
        case .off, .starting, .running, .passthrough, .needsPermission: nil
        }
    }
    public var activities: [Activity] {
        let title = tr("调整鼠标滚动")
        if let trouble { return [Activity(id: "trouble", title: title, symbol: Self.mouse, state: .attention(trouble.reason), control: trouble.remedy)] }
        return isOn ? [Activity(id: "scroll", title: title, symbol: Self.mouse, state: .listening, control: Self.toggle)] : []
    }
    /// 不看授权：没给时这一行也要在，点它才能请求，也才能停（规格第 8 节）。
    public func availability(of action: ActionID) -> ActionError? { action == Self.toggle && !settings.hasWork ? .notAccepted : nil }

    // MARK: 收尾

    public func shutdown() async throws(ActionError) {
        isClosed = true
        permissionWatch = nil
        stop()
        guard await isSettled() else { throw .failed(.release, tr("滚动处理还没停下")) }
        state = .off
    }
}

/// 打开系统设置里「辅助功能」那一页，由登记处接到宿主。不走 `.reveal`：它看到已经授权，只会停在我们自己的「权限与数据」页。
public struct SystemSettingsDoor: Sendable {
    let open: @MainActor @Sendable () -> Void
    public init(open: @escaping @MainActor @Sendable () -> Void) { self.open = open }
}
extension Capability where Service == SystemSettingsDoor { public static var systemSettings: Self { Self("mouse.systemSettings") } }
