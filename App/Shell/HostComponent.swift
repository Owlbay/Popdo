import Contracts

/// 宿主动作能触达的外壳。由 AppDelegate 实现。
@MainActor protocol Shell: AnyObject {
    func openSearch(); func openSettings(); func openPlugins(); func openWelcome(); func quit()
    /// 打开设置并停在这一页；还没有这一页时只打开设置。
    func openSettings(at page: String)
}
extension Capability where Service == any Shell { static var shell: Self { Self("host.shell") } }

extension Identifier where Tag == ScopeTag {
    static var searchPanel: Self { "searchPanel" }
    /// 本应用的任一普通窗口。
    static var appWindow: Self { "appWindow" }
}

/// 宿主自己的动作也走命令中心，因此菜单、搜索、快捷键对它们一视同仁。没有开关，恢复启动时也可用。
/// 顺序写在 placement 里：命令中心按它排，不按清单次序。
final class HostComponent: Component {
    nonisolated static let manifest = ComponentManifest(id: .host, title: "Popdo", enabledByDefault: true, actions: [
        ActionDescriptor(id: "host.search", title: "搜索", aliases: ["搜索命令", "命令面板"], symbol: "magnifyingglass",
                         entries: [.menu, .hotkey], requires: [Capability.shell.id],
                         placement: .init(.more, 900), suggestedKey: KeyCombo(38, [.control, .command])),   // ⌃⌘J
        ActionDescriptor(id: "host.settings", title: "设置…", aliases: ["设置", "打开设置", "偏好设置"], symbol: "gearshape",
                         requires: [Capability.shell.id], placement: .init(.more, 901)),
        ActionDescriptor(id: "host.plugins", title: "管理功能…", aliases: ["插件中心", "管理插件"], symbol: "switch.2",
                         requires: [Capability.shell.id], placement: .init(.more, 902)),
        ActionDescriptor(id: "host.welcome", title: "首次设置…", aliases: ["开始使用"], symbol: "sparkles",
                         entries: [.search], requires: [Capability.shell.id], placement: .init(.more, 903)),
        ActionDescriptor(id: "host.quit", title: "退出", symbol: "power",
                         entries: [.menu, .search], requires: [Capability.shell.id], placement: .init(.more, 904)),
    ] + fixedKeys)
    /// 本应用界面里写死的按键，因此不会被绑成全局键（CTL-03）。设置里只列搜索的，窗口里的是系统通用的按键。
    /// 没列出的也登记：命令、文件这些来源给动作配了键，面板就认，绑成全局键会抢走它们。
    private nonisolated static let fixedKeys: [ActionDescriptor] = [
        .fixedKey("host.search.up", "选择", in: .searchPanel, KeyCombo(126), aliases: ["上一个", "下一个", "移动"]),
        .fixedKey("host.search.down", "选择", in: .searchPanel, KeyCombo(125), aliases: ["上一个", "下一个", "移动"]),
        .fixedKey("host.search.run", "执行", in: .searchPanel, KeyCombo(36), aliases: ["打开", "运行"]),
        .fixedKey("host.search.actions", "更多动作", in: .searchPanel, KeyCombo(40, .command), aliases: ["更多操作", "动作菜单"]),
        .fixedKey("host.search.back", "返回", in: .searchPanel, KeyCombo(53), aliases: ["后退", "取消", "关闭搜索"]),
        .fixedKey("host.search.look", "预览", in: .searchPanel, KeyCombo(16, .command), isListed: false, aliases: ["快速查看", "Quick Look"]),
        .fixedKey("host.search.lookInActions", "预览", in: .searchPanel, KeyCombo(49), isListed: false, aliases: ["快速查看", "Quick Look"]),
        .fixedKey("host.search.showInFinder", "在访达中显示", in: .searchPanel, KeyCombo(36, .command), isListed: false, aliases: ["Finder", "打开所在文件夹"]),
        .fixedKey("host.search.copyPath", "复制路径", in: .searchPanel, KeyCombo(8, [.option, .command]), isListed: false, aliases: ["文件路径"]),
        .fixedKey("host.window.undo", "撤销", in: .appWindow, KeyCombo(6, .command), isListed: false, aliases: ["还原"]),
        .fixedKey("host.window.redo", "重做", in: .appWindow, KeyCombo(6, [.shift, .command]), isListed: false, aliases: ["恢复"]),
        .fixedKey("host.window.cut", "剪切", in: .appWindow, KeyCombo(7, .command), isListed: false, aliases: ["剪贴"]),
        .fixedKey("host.window.copy", "复制", in: .appWindow, KeyCombo(8, .command), isListed: false),
        .fixedKey("host.window.paste", "粘贴", in: .appWindow, KeyCombo(9, .command), isListed: false, aliases: ["贴上"]),
        .fixedKey("host.window.all", "全选", in: .appWindow, KeyCombo(0, .command), isListed: false, aliases: ["选择全部"]),
        .fixedKey("host.window.find", "查找", in: .appWindow, KeyCombo(3, .command), isListed: false, aliases: ["搜索"]),
        .fixedKey("host.window.close", "关闭窗口", in: .appWindow, KeyCombo(13, .command), isListed: false, aliases: ["关窗"]),
        .fixedKey("host.window.quit", "退出", in: .appWindow, KeyCombo(12, .command), isListed: false, aliases: ["退出应用"]),
    ]
    private let shell: any Shell
    init(context: ComponentContext) throws(ActionError) { shell = try context.service(.shell) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case "host.search": shell.openSearch()
        case "host.settings": shell.openSettings()
        case "host.plugins": shell.openPlugins()
        case "host.welcome": shell.openWelcome()
        case "host.quit": shell.quit()
        default: throw .notAccepted
        }
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}
