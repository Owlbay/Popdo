import AppWords
import Contracts

/// 宿主动作能触达的外壳。由 AppDelegate 实现。
@MainActor protocol Shell: AnyObject {
    func openSearch(); func openSettings(); func openPlugins(); func openWelcome(); func quit()
    /// 打开搜索并停在这个文件夹里。
    func openSearch(in place: SearchToken)
    /// 打开搜索，只看这一个文件，动作列表直接展开。
    func openSearch(on file: SearchToken)
    /// 没有来源答得了时：打开面板，照拖进来的样子看这个文件。
    func openIntake(_ file: FileRef)
    /// 打开设置并停在这一页；还没有这一页时只打开设置。
    func openSettings(at page: String)
    /// 打开「关于」页并开始检查更新。
    func checkForUpdates()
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
        ActionDescriptor(id: "host.search", title: name("搜索"), aliases: synonyms("搜索命令、命令面板"), symbol: "magnifyingglass",
                         entries: [.menu, .hotkey], requires: [Capability.shell.id],
                         placement: .init(.more, 900), suggestedKey: KeyCombo(38, [.control, .command])),   // ⌃⌘J
        ActionDescriptor(id: "host.settings", title: name("设置…"), aliases: synonyms("设置、打开设置、偏好设置"), symbol: "gearshape",
                         requires: [Capability.shell.id], placement: .init(.more, 901)),
        ActionDescriptor(id: "host.plugins", title: name("管理功能…"), aliases: synonyms("插件中心、管理插件"), symbol: "switch.2",
                         requires: [Capability.shell.id], placement: .init(.more, 902)),
        ActionDescriptor(id: "host.welcome", title: name("首次设置…"), aliases: synonyms("开始使用"), symbol: "sparkles",
                         entries: [.search], requires: [Capability.shell.id], placement: .init(.more, 903)),
        // 应用自己的动作，恢复模式也能用：坏版本要靠更新修好。
        ActionDescriptor(id: "host.updates.check", title: name("检查更新"), aliases: synonyms("更新、升级、新版本"), symbol: "arrow.down.to.line",
                         entries: [.search], requires: [Capability.shell.id], placement: .init(.more, 908)),
        ActionDescriptor(id: "host.about", title: name("关于 Popdo"), aliases: synonyms("版本、版本号"), symbol: "info.circle",
                         entries: [.search], requires: [Capability.shell.id], placement: .init(.more, 909)),
        // 与名称相同的别名不算：中文没有别的叫法，英文有。
        ActionDescriptor(id: "host.quit", title: name("退出"), aliases: synonyms("退出、"), symbol: "power",
                         entries: [.menu, .search], requires: [Capability.shell.id], placement: .init(.more, 910)),
    ] + appearanceActions + fixedKeys)
    /// 只进搜索。已经选着的那一种不列，所以「外观跟随系统」不能叫得出「深色」「浅色」：深色时它会排第一，回车反而变浅。
    private nonisolated static let appearanceActions: [ActionDescriptor] = {
        // 「外观跟随系统」没有中文别名，写法同「退出」。
        [("dark", name("深色"), synonyms("夜间、暗色、dark")), ("light", name("浅色"), synonyms("日间、亮色、light")), ("system", name("外观跟随系统"), synonyms("外观跟随系统、")),
         ("theme", name("更换主题…"), synonyms("外观、皮肤、配色、深色、夜间、暗色、dark、浅色、日间、亮色、light"))].enumerated().map { index, item in
            ActionDescriptor(id: ActionID("host.appearance.\(item.0)"), title: item.1, aliases: item.2, symbol: "switch.2",
                             entries: [.search], requires: [Capability.shell.id], placement: .init(.more, 904 + index))
        }
    }()
    private static let modes: [ActionID: AppearanceMode] = ["host.appearance.dark": .dark, "host.appearance.light": .light, "host.appearance.system": .system]
    /// 本应用界面里写死的按键，因此不会被绑成全局键（CTL-03）。设置里只列搜索的，窗口里的是系统通用的按键。
    /// 没列出的也登记：命令、文件这些来源给动作配了键，面板就认，绑成全局键会抢走它们。
    private nonisolated static let fixedKeys: [ActionDescriptor] = [
        key("host.search.up", name("选择"), in: .searchPanel, KeyCombo(126), synonyms("上一个、下一个、移动"), group: "select"),
        key("host.search.down", name("选择"), in: .searchPanel, KeyCombo(125), synonyms("上一个、下一个、移动"), group: "select"),
        key("host.search.run", name("执行"), in: .searchPanel, KeyCombo(36), synonyms("打开、运行")),
        key("host.search.actions", name("更多动作"), in: .searchPanel, KeyCombo(40, .command), synonyms("更多操作、动作菜单")),
        key("host.search.back", name("返回"), in: .searchPanel, KeyCombo(53), synonyms("后退、取消、关闭搜索")),
        key("host.search.look", name("预览"), in: .searchPanel, KeyCombo(16, .command), isListed: false, synonyms("快速查看、Quick Look")),
        key("host.search.lookInActions", name("预览"), in: .searchPanel, KeyCombo(49), isListed: false, synonyms("快速查看、Quick Look")),
        key("host.search.showInFinder", name("在访达中显示"), in: .searchPanel, KeyCombo(36, .command), isListed: false, synonyms("Finder、打开所在文件夹")),
        key("host.search.copyPath", name("复制路径"), in: .searchPanel, KeyCombo(8, [.option, .command]), isListed: false, synonyms("文件路径")),
        key("host.search.openWith", name("打开方式"), in: .searchPanel, KeyCombo(31, .command), isListed: false, synonyms("用其他应用打开")),
        key("host.search.terminal", name("在终端打开"), in: .searchPanel, KeyCombo(17, [.option, .command]), isListed: false, synonyms("命令行")),
        key("host.search.info", name("显示简介"), in: .searchPanel, KeyCombo(34, .command), isListed: false, synonyms("文件信息")),
        key("host.search.copyFile", name("复制文件"), in: .searchPanel, KeyCombo(8, .command), isListed: false),
        key("host.search.trash", name("移到废纸篓"), in: .searchPanel, KeyCombo(51, .command), isListed: false, synonyms("删除文件")),
        key("host.search.undo", name("撤销"), in: .searchPanel, KeyCombo(6, .command), isListed: false, synonyms("撤销、还原")),
        key("host.search.quitApp", name("退出"), in: .searchPanel, KeyCombo(12, [.shift, .command]), isListed: false, synonyms("退出应用")),
        key("host.search.nextMode", name("换模式"), in: .searchPanel, KeyCombo(48), synonyms("换类别、下一类"), group: "mode"),
        key("host.search.previousMode", name("换模式"), in: .searchPanel, KeyCombo(48, .shift), synonyms("换类别、上一类"), group: "mode"),
        key("host.search.enter", name("进入"), in: .searchPanel, KeyCombo(125, .command), synonyms("进入文件夹")),
        key("host.search.parent", name("回上一级"), in: .searchPanel, KeyCombo(126, .command), synonyms("上级文件夹")),
        // 不在浏览时 ⌘↑ 是这个。
        key("host.search.container", name("看所在的文件夹"), in: .searchPanel, KeyCombo(126, .command), isListed: false),
        key("host.search.parentDelete", name("回上一级"), in: .searchPanel, KeyCombo(51), isListed: false, synonyms("上级文件夹")),
        key("host.search.filter", name("筛选"), in: .searchPanel, KeyCombo(3, .command), synonyms("种类、时间、大小、filter")),
        key("host.search.groupUp", name("换一组"), in: .searchPanel, KeyCombo(126, .option), isListed: false, synonyms("上一组")),
        key("host.search.groupDown", name("换一组"), in: .searchPanel, KeyCombo(125, .option), isListed: false, synonyms("下一组")),
    ] + zip([18, 19, 20, 21, 23, 22, 26, 28, 25] as [UInt16], 1...9).map { code, number in
        key(ActionID(rawValue: "host.search.pick\(number)"), name("执行第 \(String(number)) 条"), in: .searchPanel, KeyCombo(code, .command), isListed: false, synonyms("直达"))
    } + [
        key("host.window.undo", name("撤销"), in: .appWindow, KeyCombo(6, .command), isListed: false, synonyms("撤销、还原")),
        key("host.window.redo", name("重做"), in: .appWindow, KeyCombo(6, [.shift, .command]), isListed: false, synonyms("重做、恢复")),
        key("host.window.cut", name("剪切"), in: .appWindow, KeyCombo(7, .command), isListed: false, synonyms("剪切、剪贴")),
        key("host.window.copy", name("复制"), in: .appWindow, KeyCombo(8, .command), isListed: false),
        key("host.window.paste", name("粘贴"), in: .appWindow, KeyCombo(9, .command), isListed: false, synonyms("粘贴、贴上")),
        key("host.window.all", name("全选"), in: .appWindow, KeyCombo(0, .command), isListed: false, synonyms("全选、选择全部")),
        key("host.window.find", name("查找"), in: .appWindow, KeyCombo(3, .command), isListed: false, synonyms("搜索")),
        key("host.window.close", name("关闭窗口"), in: .appWindow, KeyCombo(13, .command), isListed: false, synonyms("关闭窗口、关窗")),
        key("host.window.quit", name("退出"), in: .appWindow, KeyCombo(12, .command), isListed: false, synonyms("退出应用")),
    ]
    /// 与 `.fixedKey` 一样只登记不执行，另带其他语言的名称，在快捷键页里查得到。
    private nonisolated static func key(_ id: ActionID, _ title: Name, in scope: ScopeID, _ key: KeyCombo, isListed: Bool = true, _ aliases: Synonyms? = nil, group: String? = nil) -> ActionDescriptor {
        var action = ActionDescriptor(id: id, title: title, aliases: aliases, entries: [], scope: scope, suggestedKey: key)
        action.isListed = isListed; action.keyGroup = group
        return action
    }
    private let shell: any Shell
    init(context: ComponentContext) throws(ActionError) { shell = try context.service(.shell) }
    func availability(of action: ActionID) -> ActionError? { Self.modes[action] == shell.appearanceMode() ? .notAccepted : nil }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case "host.search": shell.openSearch()
        case "host.settings": shell.openSettings()
        case "host.plugins": shell.openPlugins()
        case "host.welcome": shell.openWelcome()
        case "host.updates.check": shell.checkForUpdates()
        case "host.about": shell.openSettings(at: "about")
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
