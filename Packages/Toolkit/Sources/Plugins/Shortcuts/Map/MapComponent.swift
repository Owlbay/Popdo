import AppKit
import CommandHold
import Contracts
import KeyDirectory
import Words

/// 查快捷键：把快捷键目录给的条目铺成一张临时的整表。自己不读系统、不注册任何键，面板收起后什么都不留。
/// 开着「长按 ⌘ 显示」时一直订阅着 `CommandHoldSource`；关着就没有它的事。
public final class MapComponent: Component {
    /// 用途说明写在清单与功能页两处，是同一句。
    nonisolated static let purpose = tr("列出当前应用的快捷键")
    nonisolated static let sync: ActionID = "shortcuts.map.sync"
    public nonisolated static let manifest = ComponentManifest(
        id: "shortcuts.map", title: name("查快捷键"), enabledByDefault: true,
        actions: [ActionDescriptor(id: "shortcuts.map.show", title: name("全部快捷键"), aliases: synonyms("查快捷键、键位、按键、冲突、热键、shortcut、hotkey"),
                                   symbol: "command", triggers: [.press, .hold], requires: [Capability.keyDirectory.id], controls: [.finish]),
                  // 启动后、开启后、改了开关后由宿主或设置区发起，不出现在任何界面上。
                  ActionDescriptor(id: "shortcuts.map.sync", title: name("查快捷键"), symbol: "command", entries: [.resume, .settings]),
                  .fixedKey("shortcuts.map.key.retry", tr("重试"), in: "shortcuts.map.panel", retryKey, isListed: false)],
        optional: [Capability.reveal.id, Capability.permissions.id, Capability.preferences.id, Capability.shortcuts.id, Capability.commandHold.id],
        permissions: [.accessibility: purpose], background: tr("开着「长按 ⌘ 显示」时，留意 ⌘ 键的按下和松开，不看别的键。"),
        storedData: [tr("长按 ⌘ 的开关")], symbol: "command", resume: "shortcuts.map.sync",
        scopeTitles: ["shortcuts.map.panel": tr("全部快捷键")], optionalPermissions: [.accessibility])
    nonisolated static let retryKey = KeyCombo(15, .command)   // ⌘R

    /// 面板打开期间才有，收起就放掉。
    private(set) var panel: MapPanel?
    var makePanel: (MapModel) -> MapPanel = { MapPanel(model: $0) }
    var front: () -> FrontApp? = { FrontApp.current }
    /// 按住快捷键的那次会话，松开才算完。
    private var session: (id: InvocationID, shown: Subscription, end: AsyncStream<Void>.Continuation)?
    private let directory: any KeyDirectoryService, reveal: (any Revealing)?, gate: (any PermissionGate)?, shortcuts: (any Shortcuts)?
    private let preferences: (any Preferences)?, commandHold: (any CommandHoldSource)?
    /// 开着「长按 ⌘ 显示」才有。放掉就不再留意 ⌘，正按着的当场收到结束。
    private var watching: Subscription?
    /// 长按 ⌘ 打开的那一张。
    private var commandShown: Subscription?
    /// 归组件而不归面板：面板随即收起，不能把说明窗一起带走。
    private var asking: Task<Void, Never>?
    /// 各次打开留下的读取，已取消，只等它们退出。
    private var leaving: Task<Void, Never>?

    public init(context: ComponentContext) throws(ActionError) {
        directory = try context.service(.keyDirectory)
        reveal = try? context.service(.reveal); gate = try? context.service(.permissions)
        shortcuts = try? context.service(.shortcuts)
        preferences = try? context.service(.preferences); commandHold = try? context.service(.commandHold)
    }

    public static func wantsResume(_ probe: ResumeProbe) -> Bool { MapSettings.load(from: probe.preferences).holdsCommand }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        if call.action == Self.sync { align(); return .empty }
        guard call.action == "shortcuts.map.show" else { throw .notAccepted }
        if call.trigger == .hold { try await hold(for: call.id) } else if let panel { panel.close() } else { open(isHeld: false) }
        return .empty
    }
    public func control(_ control: SessionControl, session id: InvocationID) {
        if control == .finish, session?.id == id { session?.shown.cancel() }
    }

    // MARK: 长按 ⌘

    /// 照存着的开关订阅或撤掉。没有权限也订阅：服务等到授权才开始留意。不在这里请求权限。
    private func align() {
        guard MapSettings.load(from: preferences).holdsCommand else { return watching = nil }
        if watching == nil { watching = commandHold?.watch { [weak self] in self?.follow($0) } }
    }
    private func follow(_ hold: CommandHold) {
        switch hold {
        case .began: commandShown = showWhileHeld()
        case .ended: commandShown = nil
        }
    }
    /// 「正在运行」页的按钮关的是整个功能，所以写功能的名字，长按写在后面。
    public var activities: [Activity] {
        watching == nil ? [] : [Activity(id: "commandHold", title: Self.manifest.title, symbol: Self.manifest.symbol, detail: tr("长按 ⌘ 显示"), state: .listening)]
    }

    // MARK: 打开与收起

    /// 按住显示：拿着凭据就开着，放掉就收起。按住快捷键与长按 ⌘ 都从这里进。已经开着一张时不叠，返回 nil。
    func showWhileHeld() -> Subscription? {
        guard panel == nil else { return nil }
        let panel = open(isHeld: true)
        return Subscription { [weak panel] in panel?.close() }
    }
    /// 等到收起才返回：提前返回的话会话就没了，松开时找不到它。
    private func hold(for id: InvocationID) async throws(ActionError) {
        guard let shown = showWhileHeld() else { return }
        let (closed, end) = AsyncStream<Void>.makeStream()
        session = (id, shown, end)
        for await _ in closed {}   // 收起了，或会话被取消：改绑、锁屏、停用
        shown.cancel()
        if Task.isCancelled { throw .cancelled }
    }
    @discardableResult private func open(isHeld: Bool) -> MapPanel {
        let model = MapModel(directory: directory, front: front(), gate: gate, shortcuts: shortcuts, canReveal: reveal != nil, isHeld: isHeld)
        model.onGo = { [weak self] in self?.go(to: $0) }
        let panel = makePanel(model)
        panel.onClose = { [weak self] in self?.closed() }
        self.panel = panel
        panel.open()
        return panel
    }
    private func closed() {
        guard let panel else { return }
        self.panel = nil
        session?.end.finish(); session = nil
        if let job = panel.model.close() { leaving = Task { [leaving] in await leaving?.value; await job.value } }
        Task { withExtendedLifetime(panel) {} }   // 正在它自己的方法或按钮里，晚一步才放掉
    }
    private func go(to destination: Destination) {
        switch destination {
        case .bind: reveal?.reveal(.shortcuts)
        case .edit(let action): reveal?.reveal(.shortcut(action))
        case .enable(let component): reveal?.reveal(.component(component))
        case .systemSettings(let entry): directory.openSystemSettings(for: entry)
        case .allow:
            asking?.cancel()
            asking = Task { [gate] in _ = try? await gate?.request(.accessibility) }
        }
        panel?.close()
    }
    public func shutdown() async throws(ActionError) {
        watching = nil
        panel?.close()
        asking?.cancel()
        await asking?.value; await leaving?.value
        asking = nil; leaving = nil
    }
}

/// 面板打开那一刻在前台的应用。
struct FrontApp {
    var pid: pid_t, name: String, icon: NSImage?
    /// 前台是本应用自己时为 nil：不读自己的菜单，也没有「当前应用」一组。
    static var current: FrontApp? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        return FrontApp(pid: app.processIdentifier, name: app.localizedName ?? tr("当前应用"), icon: app.icon)
    }
}
