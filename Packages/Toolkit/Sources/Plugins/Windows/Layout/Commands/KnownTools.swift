import Contracts

/// 也会管理窗口的应用（WIN-01）。只列核对过标识的：Rectangle 是本机读到的，其余取自 Homebrew 的安装清单。
/// 只在开启时与进入吸附设置页时各看一眼，不轮询，也不读它们的设置。
enum KnownTools {
    static let names: [String: String] = [
        "com.knollsoft.Rectangle": "Rectangle",
        "com.knollsoft.Hookshot": "Rectangle Pro",
        "com.manytricks.Moom": "Moom",
        "com.MrKai77.Loop": "Loop",
        "co.highlyopinionated.swish": "Swish",
    ]
    @MainActor static func running(in apps: any AppDirectory) -> String? { names.filter { apps.running.contains($0.key) }.values.min() }
}

/// 开启前的一问：有同类工具在运行时，让用户选只用哪些入口，两边才不会对同一个动作各响应一次。
@MainActor public enum LayoutConsent {
    /// 返回假则不开。
    public static func ask(_ context: SettingsContext) async -> Bool { await ask(context, apps: SystemApps()) }

    static func ask(_ context: SettingsContext, apps: any AppDirectory) async -> Bool {
        let settings = LayoutSettings.load(from: context.preferences)
        var uses = settings.didSetUpKeys && !context.shortcuts.isOwnPaused ? Uses.keys : .menu
        if let name = KnownTools.running(in: apps) {
            let answer = await context.prompts.ask(Question(title: "「\(name)」也在管理窗口", detail: "同时使用会重复响应。",
                                                            choice: .init(label: "使用方式", options: Uses.allCases.map { .init(id: $0.rawValue, title: $0.title) }, selected: uses.rawValue),
                                                            buttons: [.init(id: "cancel", title: "取消", role: .cancel), .init(id: "open", title: "打开", role: .primary)]))
            guard answer.button == "open", !Task.isCancelled else { return false }
            uses = answer.choice.flatMap(Uses.init) ?? uses
        } else if settings.didSetUpKeys { return true }
        // 默认不占任何键（WIN-01）。只在第一次定，之后听用户在设置页里的。
        context.shortcuts.isOwnPaused = uses == .menu
        LayoutSettings.update(in: context.preferences) { $0.didSetUpKeys = true }
        return true
    }

    private enum Uses: String, CaseIterable {
        // 画板的第三项「菜单、快捷键和拖动吸附」由 T37 随拖动吸附一起加。
        case menu, keys
        var title: String { self == .menu ? "只用菜单" : "菜单和快捷键" }
    }
}
