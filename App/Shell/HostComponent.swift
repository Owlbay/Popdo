import Contracts

/// 宿主动作能触达的外壳。由 AppDelegate 实现。
@MainActor protocol Shell: AnyObject { func openSearch(); func openSettings(); func openPlugins(); func quit() }
extension Capability where Service == any Shell { static var shell: Self { Self("host.shell") } }

/// 宿主自己的动作也走命令中心，因此菜单、搜索、快捷键对它们一视同仁。没有开关，恢复启动时也可用。
/// 顺序写在 placement 里：命令中心按它排，不按清单次序。
final class HostComponent: Component {
    nonisolated static let manifest = ComponentManifest(id: .host, title: "MacToolkit", enabledByDefault: true, actions: [
        ActionDescriptor(id: "host.search", title: "搜索命令", aliases: ["命令面板"], symbol: "magnifyingglass",
                         entries: [.menu, .hotkey], requires: [Capability.shell.id],
                         placement: .init(.more, 900), suggestedKey: KeyCombo(38, [.control, .command])),   // ⌃⌘J
        ActionDescriptor(id: "host.settings", title: "打开设置", aliases: ["设置", "偏好设置"], symbol: "gearshape",
                         requires: [Capability.shell.id], placement: .init(.more, 901)),
        ActionDescriptor(id: "host.plugins", title: "插件中心", symbol: "puzzlepiece",
                         requires: [Capability.shell.id], placement: .init(.more, 902)),
        ActionDescriptor(id: "host.quit", title: "退出 MacToolkit", aliases: ["退出"], symbol: "power",
                         entries: [.menu, .search], requires: [Capability.shell.id], placement: .init(.more, 903)),
    ])
    private let shell: any Shell
    init(context: ComponentContext) throws(ActionError) { shell = try context.service(.shell) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case "host.search": shell.openSearch()
        case "host.settings": shell.openSettings()
        case "host.plugins": shell.openPlugins()
        case "host.quit": shell.quit()
        default: throw .notAccepted
        }
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}
