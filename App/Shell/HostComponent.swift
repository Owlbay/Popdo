import Contracts

/// 宿主动作能触达的外壳。由 AppDelegate 实现。
@MainActor protocol Shell: AnyObject {
    func openSearch(); func openSettings(); func openPlugins(); func openWelcome(); func quit()
    /// 打开搜索并停在这个文件夹里。
    func openSearch(in place: SearchToken)
    /// 打开设置并停在这一页；还没有这一页时只打开设置。
    func openSettings(at page: String)
    func appearanceMode() -> AppearanceMode
    /// 当场换外观，也存偏好。
    func chooseAppearance(_ mode: AppearanceMode)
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
                         entries: [.menu, .search], requires: [Capability.shell.id], placement: .init(.more, 908)),
    ] + appearanceActions + fixedKeys)
    /// 只进搜索。已经选着的那一种不列，所以「外观跟随系统」不能叫得出「深色」「浅色」：深色时它会排第一，回车反而变浅。
    private nonisolated static let appearanceActions: [ActionDescriptor] = {
        let dark = ["夜间", "暗色", "dark"], light = ["日间", "亮色", "light"]
        return [("dark", "深色", dark), ("light", "浅色", light), ("system", "外观跟随系统", []),
                ("theme", "更换主题…", ["外观", "皮肤", "配色", "深色"] + dark + ["浅色"] + light)].enumerated().map { index, item in
            ActionDescriptor(id: ActionID("host.appearance.\(item.0)"), title: item.1, aliases: item.2, symbol: "switch.2",
                             entries: [.search], requires: [Capability.shell.id], placement: .init(.more, 904 + index))
        }
    }()
    private static let modes: [ActionID: AppearanceMode] = ["host.appearance.dark": .dark, "host.appearance.light": .light, "host.appearance.system": .system]
    /// 本应用界面里写死的按键，因此不会被绑成全局键（CTL-03）。设置里只列搜索的，窗口里的是系统通用的按键。
    /// 没列出的也登记：命令、文件这些来源给动作配了键，面板就认，绑成全局键会抢走它们。
    private nonisolated static let fixedKeys: [ActionDescriptor] = [
        .fixedKey("host.search.up", "选择", in: .searchPanel, KeyCombo(126), aliases: ["上一个", "下一个", "移动"], group: "select"),
        .fixedKey("host.search.down", "选择", in: .searchPanel, KeyCombo(125), aliases: ["上一个", "下一个", "移动"], group: "select"),
        .fixedKey("host.search.run", "执行", in: .searchPanel, KeyCombo(36), aliases: ["打开", "运行"]),
        .fixedKey("host.search.actions", "更多动作", in: .searchPanel, KeyCombo(40, .command), aliases: ["更多操作", "动作菜单"]),
        .fixedKey("host.search.back", "返回", in: .searchPanel, KeyCombo(53), aliases: ["后退", "取消", "关闭搜索"]),
        .fixedKey("host.search.look", "预览", in: .searchPanel, KeyCombo(16, .command), isListed: false, aliases: ["快速查看", "Quick Look"]),
        .fixedKey("host.search.lookInActions", "预览", in: .searchPanel, KeyCombo(49), isListed: false, aliases: ["快速查看", "Quick Look"]),
        .fixedKey("host.search.showInFinder", "在访达中显示", in: .searchPanel, KeyCombo(36, .command), isListed: false, aliases: ["Finder", "打开所在文件夹"]),
        .fixedKey("host.search.copyPath", "复制路径", in: .searchPanel, KeyCombo(8, [.option, .command]), isListed: false, aliases: ["文件路径"]),
        .fixedKey("host.search.openWith", "打开方式", in: .searchPanel, KeyCombo(31, .command), isListed: false, aliases: ["用其他应用打开"]),
        .fixedKey("host.search.terminal", "在终端打开", in: .searchPanel, KeyCombo(17, [.option, .command]), isListed: false, aliases: ["命令行"]),
        .fixedKey("host.search.info", "显示简介", in: .searchPanel, KeyCombo(34, .command), isListed: false, aliases: ["文件信息"]),
        .fixedKey("host.search.copyFile", "复制文件", in: .searchPanel, KeyCombo(8, .command), isListed: false),
        .fixedKey("host.search.trash", "移到废纸篓", in: .searchPanel, KeyCombo(51, .command), isListed: false, aliases: ["删除文件"]),
        .fixedKey("host.search.undo", "撤销", in: .searchPanel, KeyCombo(6, .command), isListed: false, aliases: ["还原"]),
        .fixedKey("host.search.quitApp", "退出", in: .searchPanel, KeyCombo(12, [.shift, .command]), isListed: false, aliases: ["退出应用"]),
        .fixedKey("host.search.enter", "进入", in: .searchPanel, KeyCombo(48), aliases: ["进入文件夹"]),
        .fixedKey("host.search.enterDown", "进入", in: .searchPanel, KeyCombo(125, .command), isListed: false, aliases: ["进入文件夹"]),
        .fixedKey("host.search.parent", "回上一级", in: .searchPanel, KeyCombo(48, .shift), aliases: ["上级文件夹"]),
        .fixedKey("host.search.parentUp", "回上一级", in: .searchPanel, KeyCombo(126, .command), isListed: false, aliases: ["上级文件夹"]),
        // 不在浏览时 ⌘↑ 是这个。
        .fixedKey("host.search.container", "看所在的文件夹", in: .searchPanel, KeyCombo(126, .command), isListed: false),
        .fixedKey("host.search.parentDelete", "回上一级", in: .searchPanel, KeyCombo(51), isListed: false, aliases: ["上级文件夹"]),
        .fixedKey("host.search.category", "换类别", in: .searchPanel, KeyCombo(48, .control), aliases: ["下一类"]),
        .fixedKey("host.search.filter", "筛选", in: .searchPanel, KeyCombo(3, .command), aliases: ["种类", "时间", "大小", "filter"]),
        .fixedKey("host.search.groupUp", "换一组", in: .searchPanel, KeyCombo(126, .option), isListed: false, aliases: ["上一组"]),
        .fixedKey("host.search.groupDown", "换一组", in: .searchPanel, KeyCombo(125, .option), isListed: false, aliases: ["下一组"]),
    ] + zip([18, 19, 20, 21, 23, 22, 26, 28, 25] as [UInt16], 1...9).map { code, number in
        .fixedKey(ActionID(rawValue: "host.search.pick\(number)"), "执行第 \(number) 条", in: .searchPanel, KeyCombo(code, .command), isListed: false, aliases: ["直达"])
    } + [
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
    func availability(of action: ActionID) -> ActionError? { Self.modes[action] == shell.appearanceMode() ? .notAccepted : nil }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case "host.search": shell.openSearch()
        case "host.settings": shell.openSettings()
        case "host.plugins": shell.openPlugins()
        case "host.welcome": shell.openWelcome()
        case "host.quit": shell.quit()
        case "host.appearance.theme": shell.openSettings(at: "general")   // 外观一组在通用页最上面
        default:
            guard let mode = Self.modes[call.action] else { throw .notAccepted }
            shell.chooseAppearance(mode)
        }
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}
