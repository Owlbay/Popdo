import AppKit
import Contracts

/// 没有自己界面的入口（菜单、搜索、快捷键）发起的失败，统一在这里说明原因与下一步。
/// 用户刚在授权说明窗里拒绝的不会到这里，见 `CommandRouter.onFailure`。
@MainActor enum FailureNotice {
    /// 清单没写 `failureTitle` 的老动作按编号查；都没有的一律「没有完成」。新动作写在清单里，不往这里加。
    private static let titles: [ActionID: String] = [
        "capture.shot.region": shotTitle, "capture.shot.window": shotTitle, "capture.shot.display": shotTitle,
        "capture.shot.region.after3": shotTitle, "capture.shot.region.after5": shotTitle,
        "capture.editor.openFile": "没有打开", "capture.editor.openClipboard": "没有打开",
        "capture.pin.fromClipboard": "没有钉住",
    ]
    private static let shotTitle = "没截到图"
    static func title(for action: ActionID, in catalog: Catalog) -> String { catalog.action(action)?.failureTitle ?? titles[action] ?? "没有完成" }

    /// 一句原因，不带句号，调用方自己接。
    /// - Parameter action: 失败的动作。同一个错误在截图上另有说法。
    static func text(for error: ActionError, in catalog: Catalog, action: ActionID? = nil) -> String {
        switch error {
        case .cancelled: return "已取消"
        case .disabled(let id): return "「\(catalog.component(id)?.title ?? id.rawValue)」未开启"
        case .missing(let capability):
            let providers = catalog.components.filter { $0.provides.contains(capability) }.map(\.title)
            return providers.isEmpty ? "缺少它需要的功能" : "要先开启「\(providers.joined(separator: "」或「"))」"
        case .needsSetup(let what): return what
        case .needsPermission(let permission): return "需要「\(permission.title)」权限"
        case .busy(let id, _): return id.flatMap { catalog.component($0)?.title }.map { "先结束正在进行的「\($0)」" } ?? "正在忙，稍后再试"
        case .notAccepted: return "这里不能执行这个操作"
        // 断屏、锁屏、休眠报的是同一个错误，分不出是哪一种。
        case .stale: return action.map { title(for: $0, in: catalog) == shotTitle } == true ? "显示器断开或屏幕已锁定" : "内容或目标变了"
        case .failed(_, let message): return message
        }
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

    private static let openSettings = NSApplication.ModalResponse(rawValue: 1), enable = NSApplication.ModalResponse(rawValue: 2)
    /// 提示窗，以及点了「去开启」做什么；没有这个按钮时 `enable` 为 nil。
    static func make(_ action: ActionID, _ error: ActionError, catalog: Catalog, openPlugins: @escaping @MainActor () -> Void,
                     openComponent: (@MainActor (ComponentID) -> Void)? = nil) -> (alert: NSAlert, enable: (@MainActor () -> Void)?) {
        let alert = PluginCenterDialogs.warning(title(for: action, in: catalog), text(for: error, in: catalog, action: action))
        let destination = destination(for: error, in: catalog)
        // 结果按按钮自带的标记认，不按第几个。
        if case .needsPermission = error {
            alert.addButton(withTitle: "打开系统设置").tag = openSettings.rawValue
            alert.addButton(withTitle: "取消").keyEquivalent = "\u{1B}"
        } else if destination != nil {
            alert.addButton(withTitle: "去开启").tag = enable.rawValue
            alert.addButton(withTitle: "取消").keyEquivalent = "\u{1B}"
        } else { PluginCenterDialogs.addClose(to: alert) }
        return (alert, destination.map { place in
            if case .component(let id) = place, let openComponent { { openComponent(id) } } else { openPlugins }
        })
    }
    /// - Parameters:
    ///   - openPlugins: 打开功能总页，指不出是哪个组件时用。
    ///   - openComponent: 打开设置并停到这个组件；不给就都去总页。
    ///   - ask: 弹提示窗的办法；不给就居中弹出。
    static func show(_ action: ActionID, _ error: ActionError, catalog: Catalog, permissions: any PermissionAccess,
                     openPlugins: @escaping @MainActor () -> Void, openComponent: (@MainActor (ComponentID) -> Void)? = nil,
                     ask: (@MainActor (NSAlert) async -> NSApplication.ModalResponse)? = nil, focus: FocusKeeper = .shared) {
        guard error != .cancelled else { return }
        if case .failed(.told, _) = error { return }   // 组件或授权说明窗里已经说过了；功能页由 `onFailure` 另记
        let (alert, goEnable) = make(action, error, catalog: catalog, openPlugins: openPlugins, openComponent: openComponent)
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

extension Permission {
    /// 界面里的叫法。
    var title: String {
        switch self {
        case .screenCapture: "录屏"
        case .microphone: "麦克风"
        case .speechRecognition: "语音识别"
        case .accessibility: "辅助功能"
        }
    }
    /// 「系统设置 › 隐私与安全性」里的名称，只在指路时用，便于用户对照查找。
    var systemTitle: String { self == .screenCapture ? "录屏与系统录音" : title }
}
