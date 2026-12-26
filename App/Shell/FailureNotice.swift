import AppKit
import AppWords
import Contracts

/// 没有自己界面的入口（菜单、搜索、快捷键）发起的失败，统一在这里说明原因与下一步。
/// 用户刚在授权说明窗里拒绝的不会到这里，见 `CommandRouter.onFailure`。
@MainActor enum FailureNotice {
    /// 清单没写 `failureTitle` 的老动作按编号查；都没有的一律「没有完成」。新动作写在清单里，不往这里加。
    private static let titles: [ActionID: String] = [
        "capture.shot.region": shotTitle, "capture.shot.window": shotTitle, "capture.shot.display": shotTitle,
        "capture.shot.region.after3": shotTitle, "capture.shot.region.after5": shotTitle,
        "capture.editor.openFile": tr("没有打开"), "capture.editor.openClipboard": tr("没有打开"),
        "capture.pin.fromClipboard": tr("没有钉住"),
    ]
    /// 组件名说的是录出来的东西，英文的「Finish “Video”」读成了把视频做完。中文照组件名。
    static let nouns: [ComponentID: String] = [
        "record.video": tr(key: .init("busy.video", defaultValue: "视频", comment: "正在进行的录屏，放进「先结束正在进行的「视频」」")),
        "record.gif": tr(key: .init("busy.gif", defaultValue: "动图", comment: "正在进行的录动图，放进「先结束正在进行的「动图」」")),
    ]
    private static let shotTitle = tr("没截到图")
    private static func isShot(_ action: ActionID, in catalog: Catalog) -> Bool { catalog.owner(of: action) == "capture.shot" }
    static func title(for action: ActionID, in catalog: Catalog) -> String { catalog.action(action)?.failureTitle ?? titles[action] ?? tr("没有完成") }

    /// 一句原因，不带句号。
    /// - Parameter action: 失败的动作。同一个错误在截图上另有说法。
    static func text(for error: ActionError, in catalog: Catalog, action: ActionID? = nil) -> String {
        switch error {
        case .cancelled: return tr("已取消")
        case .disabled(let id): return tr("「\(catalog.component(id)?.title ?? id.rawValue)」未开启")
        case .missing(let capability):
            let providers = catalog.components.filter { $0.provides.contains(capability) }.map { tr("「\($0.title)」") }
            return providers.isEmpty ? tr("缺少它需要的功能") : tr("要先开启\(anyOf(providers))")
        case .needsSetup(let what): return what
        case .needsPermission(let permission): return tr("需要「\(permission.shortName)」权限")
        case .busy(let id, _): return id.flatMap { nouns[$0] ?? catalog.component($0)?.title }.map { tr("先结束正在进行的「\($0)」") } ?? tr("正在忙，稍后再试")
        case .notAccepted: return tr("这里不能执行这个操作")
        // 断屏、锁屏、休眠报的是同一个错误，分不出是哪一种。
        case .stale: return action.map { isShot($0, in: catalog) } == true ? tr("显示器断开或屏幕已锁定") : tr("内容或目标变了")
        case .failed(_, let message): return message
        }
    }

    /// 有一个就行的几样：甲或乙。中文三个以上也都用「或」连，系统的写法会换成顿号。
    static func anyOf(_ names: [String]) -> String {
        guard Words.language == .zhHans else { return names.formatted(.list(type: .or).locale(Words.locale)) }
        return names.joined(separator: "或")   // 不译：只在中文里用
    }

    /// 「去开启」去哪儿。
    enum Destination: Equatable { case component(ComponentID), overview }
    /// 指得出是哪个组件就到它，有几个都能提供时替用户选不了，到功能总页。nil 即没有可开启的，不给这个按钮。
    static func destination(for error: ActionError, in catalog: Catalog) -> Destination? {
        switch error {
        case .disabled(let id): return catalog.component(id) == nil ? .overview : .component(id)
        case .missing(let capability):
            let providers = catalog.components.filter { $0.provides.contains(capability) }
            return providers.isEmpty ? nil : providers.count == 1 ? .component(providers[0].id) : .overview
        default: return nil
        }
    }

    /// 占着席位、又回得去的那个会话。它可能刚好结束了，准备条也可能正让开给授权询问，那时照旧只说一句。
    private static func occupant(_ error: ActionError, in center: (any CommandCenter)?) -> Session? {
        guard case .busy(let component?, let id?) = error else { return nil }
        return center?.sessions.first { $0.id == id && $0.component == component && center?.canReveal(id) == true }
    }
    /// 「停止后才能截图」里的后半句：几种截图合说成一个词，其余用动作的名字。
    static func verb(for action: ActionID, in catalog: Catalog) -> String? {
        if isShot(action, in: catalog) { return tr("截图") }
        return catalog.action(action).map { $0.title.withoutEllipsis }
    }

    private static let openSettings = NSApplication.ModalResponse(rawValue: 1), enable = NSApplication.ModalResponse(rawValue: 2)
    /// 提示窗，以及点了「去开启」「回到录屏」做什么；没有这样的按钮时 `enable` 为 nil。
    static func make(_ action: ActionID, _ error: ActionError, catalog: Catalog, openPlugins: @escaping @MainActor () -> Void,
                     openComponent: (@MainActor (ComponentID) -> Void)? = nil, center: (any CommandCenter)? = nil) -> (alert: NSAlert, enable: (@MainActor () -> Void)?) {
        if let center, let session = occupant(error, in: center) {
            // 停在准备条上的（含没录到、正要重新录）还没有在录，没有什么可「停止」。
            let name = session.noun, isUnderway = session.isUnderway
            let alert = PluginCenterDialogs.warning(isUnderway ? tr("正在\(name)") : tr("正在准备\(name)"),
                                                    verb(for: action, in: catalog).map { isUnderway ? tr("停止后才能\($0)") : tr("结束后才能\($0)") } ?? "")
            alert.icon = NSApp.applicationIconImage   // 不是出错
            alert.addButton(withTitle: tr("回到\(name)")).tag = enable.rawValue
            alert.addButton(withTitle: tr("取消")).keyEquivalent = "\u{1B}"
            return (alert, { center.control(.reveal, session: session.id) })
        }
        let alert = PluginCenterDialogs.warning(title(for: action, in: catalog), text(for: error, in: catalog, action: action))
        let destination = destination(for: error, in: catalog)
        // 结果按按钮自带的标记认，不按第几个。
        if case .needsPermission = error {
            alert.addButton(withTitle: tr("打开系统设置")).tag = openSettings.rawValue
            alert.addButton(withTitle: tr("取消")).keyEquivalent = "\u{1B}"
        } else if destination != nil {
            alert.addButton(withTitle: tr("去开启")).tag = enable.rawValue
            alert.addButton(withTitle: tr("取消")).keyEquivalent = "\u{1B}"
        } else { PluginCenterDialogs.addClose(to: alert) }
        return (alert, destination.map { place in
            if case .component(let id) = place, let openComponent { { openComponent(id) } } else { openPlugins }
        })
    }
    /// - Parameters:
    ///   - openPlugins: 打开功能总页，指不出是哪个组件时用。
    ///   - openComponent: 打开设置并停到这个组件；不给就都去总页。
    ///   - center: 用来找到占着席位的会话并回到它；不给就只说先结束哪个。
    ///   - ask: 弹提示窗的办法；不给就居中弹出。
    static func show(_ action: ActionID, _ error: ActionError, catalog: Catalog, permissions: any PermissionAccess,
                     openPlugins: @escaping @MainActor () -> Void, openComponent: (@MainActor (ComponentID) -> Void)? = nil, center: (any CommandCenter)? = nil,
                     ask: (@MainActor (NSAlert) async -> NSApplication.ModalResponse)? = nil, focus: FocusKeeper) {
        guard error != .cancelled else { return }
        if case .failed(.told, _) = error { return }   // 组件或授权说明窗里已经说过了；功能页由 `onFailure` 另记
        let (alert, goEnable) = make(action, error, catalog: catalog, openPlugins: openPlugins, openComponent: openComponent, center: center)
        // 当场占用，不等 Task 开始：失败的动作随后就结束，它那份占用一放开，焦点会先还回去再被抢过来。
        let hold = focus.hold()
        Task {
            let answer = if let ask { await ask(alert) } else { await Prompt.show(alert, focus: focus) }
            var isLeaving = false
            if answer == openSettings, case .needsPermission(let permission) = error {
                permissions.openSettings(permission)
                isLeaving = true
            } else if answer == enable { goEnable?() }
            hold.end(returning: !isLeaving)
        }
    }
}
