import AppKit
import Contracts

/// 没有自己界面的入口（菜单、搜索、快捷键）发起的失败，统一在这里说明原因与下一步。
/// 用户刚在授权说明窗里拒绝的不会到这里，见 `CommandRouter.onFailure`。
@MainActor enum FailureNotice {
    static func text(for error: ActionError, in catalog: Catalog) -> String {
        switch error {
        case .cancelled: "已取消"
        case .disabled(let id): "「\(catalog.component(id)?.title ?? id.rawValue)」没有启用，可在插件中心打开"
        case .missing: "缺少它需要的功能，可在插件中心查看"
        case .needsSetup(let what): what
        case .needsPermission(let permission): "需要在系统设置里允许「\(permission.title)」"
        case .busy(let id, _): id.flatMap { catalog.component($0)?.title }.map { "「\($0)」正在使用中，请先结束它" } ?? "正在忙，请稍后再试"
        case .notAccepted: "这里不能执行这个操作"
        case .stale: "内容或目标已经变化，请重新选择"
        case .failed(_, let message): message
        }
    }
    static func show(_ action: ActionID, _ error: ActionError, catalog: Catalog, permissions: any PermissionAccess, focus: FocusKeeper = .shared) {
        guard error != .cancelled else { return }
        let alert = NSAlert()
        alert.messageText = "没有完成「\(catalog.action(action)?.title ?? action.rawValue)」"
        alert.informativeText = text(for: error, in: catalog)
        var permission: Permission?
        if case .needsPermission(let needed) = error {
            permission = needed
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "取消")
        } else { alert.addButton(withTitle: "好") }
        // 当场占用，不等 Task 开始：失败的动作随后就结束，它那份占用一放开，焦点会先还回去再被抢过来。
        let hold = focus.hold()
        Task {
            let isLeaving = await Prompt.show(alert, focus: focus) == .alertFirstButtonReturn && permission != nil
            if isLeaving, let permission { permissions.openSettings(permission) }
            hold.end(returning: !isLeaving)
        }
    }
}

extension Permission {
    /// 与「系统设置 › 隐私与安全性」里的名称一致，便于用户对照查找。
    var title: String {
        switch self {
        case .screenCapture: "录屏与系统录音"
        case .microphone: "麦克风"
        case .speechRecognition: "语音识别"
        case .accessibility: "辅助功能"
        }
    }
}
