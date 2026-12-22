import CapabilityAccess
import Contracts

/// T03 之前的临时运行时：只有宿主组件可用，插件一律未启用。接上 PluginRuntime 后删掉本文件。
@MainActor final class HostOnlyRuntime: ComponentHost {
    let changes = ChangeSignal()
    private let owner: Owner, context: ComponentContext
    private var instance: HostComponent?

    init(capabilities: CapabilityRegistry, ledger: Ledger) {
        owner = ledger.host
        context = capabilities.context(for: owner, manifest: HostComponent.manifest)
    }
    func admission(of component: ComponentID) -> ActionError? { component == .host ? nil : .disabled(component) }
    func liveInstance(of component: ComponentID) -> (any Component)? { component == .host ? instance : nil }
    func activate(_ component: ComponentID) throws(ActionError) -> (any Component, Owner) {
        if let reason = admission(of: component) { throw reason }
        if let instance { return (instance, owner) }
        let made = try HostComponent(context: context)
        instance = made
        return (made, owner)
    }
}
