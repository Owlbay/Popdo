import Contracts
import Words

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
    public static func ask(_ context: SettingsContext) async -> Bool {
        guard let apps = (try? context.service(.layoutEnvironment))?.apps, await agrees(context, apps: apps) else { return false }
        // 开起来就要吸附的，现在把权限问了（WIN-02）。没给也照开，菜单与快捷键不受影响。
        if LayoutSettings.load(from: context.preferences).snap != .off, context.permissions.neverAskedToMove { _ = try? await context.permissions.request(.accessibility) }
        return true
    }
    private static func agrees(_ context: SettingsContext, apps: any AppDirectory) async -> Bool {
        let settings = LayoutSettings.load(from: context.preferences)
        var uses = !settings.didSetUpKeys || context.shortcuts.isOwnPaused ? Uses.menu : settings.snap == .off ? .keys : .all
        let hasRival: Bool
        if let name = KnownTools.running(in: apps) {
            let answer = await context.prompts.ask(Question(title: tr("「\(name)」也在管理窗口"), detail: tr("同时使用会重复响应。"),
                                                            choice: .init(label: tr("使用方式"), options: Uses.allCases.map { .init(id: $0.rawValue, title: $0.title) }, selected: uses.rawValue), icon: .init("exclamationmark.triangle", tone: .warning),
                                                            buttons: [.init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "open", title: tr(key: .init("feature.on", defaultValue: "打开", comment: "开启功能前那一问的确认按钮")), role: .primary)]))
            guard answer.button == "open", !Task.isCancelled else { return false }
            uses = answer.choice.flatMap(Uses.init) ?? uses
            hasRival = true
        } else if settings.didSetUpKeys { return true } else { hasRival = false }
        // 默认不占任何键（WIN-01）。只在第一次定，之后听用户在设置页里的。
        context.shortcuts.isOwnPaused = uses == .menu
        LayoutSettings.update(in: context.preferences) { 
            $0.didSetUpKeys = true
            if hasRival { $0.set(uses == .all ? $0.lastSnap : .off) }   // 没问过就不动吸附
        }
        return true
    }

    private enum Uses: String, CaseIterable {
        case menu, keys, all
        var title: String {
            switch self {
            case .menu: tr("只用菜单")
            case .keys: tr("菜单和快捷键")
            case .all: tr("菜单、快捷键和拖动吸附")
            }
        }
    }
}

extension PermissionGate {
    /// 辅助功能没给，也还没问过。问过仍没给的不再问，页头的警告条里有去处。
    var neverAskedToMove: Bool { !isGranted(.accessibility) && !wasAsked(.accessibility) }
}
