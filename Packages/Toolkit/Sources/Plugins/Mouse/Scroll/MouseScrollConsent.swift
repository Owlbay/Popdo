import Contracts

/// 开启前要做的，由登记处接到「开启前确认」上。
@MainActor public enum MouseScrollConsent {
    /// 第一次打开时先只反转；怎么变让用户选由 T08 接上，所以「问过没有」不动。返回假则不开。
    public static func ask(_ context: SettingsContext) async -> Bool {
        let settings: MouseScrollSettings
        if let saved = MouseScrollSettings.saved(in: context.preferences) { settings = saved } else {
            // 先存，存不进就停：首次打开窗里勾选时只问不落实，靠它停在这里。
            guard let first = MouseScrollSettings.update(in: context.preferences, { $0.flips = true }) else { return false }
            settings = first
        }
        // 开起来就要用的，现在把权限问了。没给也照开，设置页写着去哪里允许。
        if settings.hasWork, !settings.isPaused, !context.permissions.isGranted(.accessibility) { _ = try? await context.permissions.request(.accessibility) }
        return true
    }
}
