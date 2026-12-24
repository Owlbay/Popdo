import Contracts
import Foundation
import PluginRuntime

/// 让常驻工作的组件在启动后、开启后接着干活：清单写了 `resume` 的，先问 `wantsResume`，不需要就连实例也不创建（MOD-01）。
/// 恢复模式里什么都不做。
@MainActor final class ResumeDriver {
    private let runtime: PluginRuntime, center: any CommandCenter, vault: PreferenceVault
    private let folder: (ComponentID, DataClass) -> URL?
    /// 开着且已经办过的，关掉时移出：同一次启用只发一次。
    private var handled: Set<ComponentID> = []
    private var subscription: Subscription?

    /// - Parameter folder: 某组件某一类的数据目录；不存在返回 nil，不创建。
    init(runtime: PluginRuntime, center: any CommandCenter, vault: PreferenceVault, folder: @escaping (ComponentID, DataClass) -> URL?) {
        self.runtime = runtime; self.center = center; self.vault = vault; self.folder = folder
    }

    /// 启动完成时调一次，之后跟着开关走。
    func start() {
        guard !runtime.recovering, subscription == nil else { return }
        subscription = runtime.changes.observe { [weak self] in self?.follow() }
        follow()
    }
    /// 看的是开关而不是实例：`PluginRuntime.stop(_:)` 停完，发起方可能还要删数据，由它自己决定何时恢复。
    private func follow() {
        let on = Set(runtime.catalog.components.filter { $0.resume != nil && runtime.isOn($0.id) }.map(\.id)), fresh = on.subtracting(handled)
        handled = on   // 先记下：发起时会创建实例，通知当场又回到这里
        resume(fresh)
    }

    /// 停过实例、开关还开着的，由停它的一方在办完事之后调用。没写 `resume` 的、关着的不理会。
    func resume(_ ids: Set<ComponentID>) {
        guard !runtime.recovering else { return }
        for component in runtime.catalog.components where ids.contains(component.id) && runtime.admission(of: component.id) == nil {
            guard let action = component.resume, runtime.catalog.owner(of: action) == component.id, let type = runtime.type(of: component.id) else { continue }
            let probe = ResumeProbe(preferences: vault.preferences(component.id, version: component.settingsVersion)) { [folder] in folder(component.id, $0) }
            guard type.wantsResume(probe) else { continue }
            _ = try? center.start(Invocation(action: action, source: .resume))   // 失败由 onUnattendedFailure 记到功能页
        }
    }
}
