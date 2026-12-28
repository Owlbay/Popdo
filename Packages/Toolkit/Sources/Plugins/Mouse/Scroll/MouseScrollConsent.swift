import Contracts
import ScrollEvents
import Words

/// 开启前要做的，由登记处接到「开启前确认」上。
@MainActor public enum MouseScrollConsent {
    /// 第一次打开时让用户选怎么变，只问一次。返回假则不开。
    public static func ask(_ context: SettingsContext) async -> Bool {
        guard let settings = await chosen(context) else { return false }
        // 开起来就要用的，现在把权限问了。没给也照开，设置页写着去哪里允许。
        if settings.hasWork, !settings.isPaused, !context.permissions.isGranted(.accessibility) { _ = try? await context.permissions.request(.accessibility) }
        return true
    }
    private static func chosen(_ context: SettingsContext) async -> MouseScrollSettings? {
        let settings = MouseScrollSettings.load(from: context.preferences)
        if settings.wasAsked { return settings }
        // 没问过却已经开着一样的，是只能反转时就在用的，或先在设置页里选好了的：算选过，照他的样子。记不上也不挡着打开。
        if settings.hasWork { return MouseScrollSettings.update(in: context.preferences) { $0.wasAsked = true } ?? settings }
        // 已经有同类的，趁还没打开就说。
        let detail = [tr("触控板不受影响，之后可以在设置里改。"), (try? context.service(.scrollEvents))?.rivalsLine].compactMap(\.self).joined(separator: "\n")
        let answer = await context.prompts.ask(Question(title: tr("想让鼠标滚轮怎么变？"), detail: detail,
                                                        choice: .init(label: tr("滚轮怎么变"), options: Change.allCases.map { .init(id: $0.rawValue, title: $0.title) }, selected: Change.smooth.rawValue),
                                                        buttons: [.init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "open", title: tr(key: .init("feature.on", defaultValue: "打开", comment: "开启功能前那一问的确认按钮")), role: .primary)]))
        guard answer.button == "open", !Task.isCancelled else { return nil }
        let change = answer.choice.flatMap(Change.init) ?? .smooth
        // 存不进就停：首次打开窗里勾选时只问不落实，靠它停在这里。
        return MouseScrollSettings.update(in: context.preferences) { $0.smooths = change != .flip; $0.flips = change != .smooth; $0.wasAsked = true }
    }

    private enum Change: String, CaseIterable {
        case smooth, flip, both
        var title: String {
            switch self {
            case .smooth: tr("只平滑")
            case .flip: tr("只反转方向")
            case .both: tr("平滑和反转")
            }
        }
    }
}
