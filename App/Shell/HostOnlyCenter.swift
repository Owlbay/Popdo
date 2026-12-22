import Contracts

/// T02 之前的临时命令中心，只执行宿主动作。CommandRouter 与 CapabilityRegistry 接上后删掉本文件。
@MainActor final class HostOnlyCenter: CommandCenter {
    let catalog: Catalog
    let changes = ChangeSignal()
    let sessions: [Session] = []
    var onFailure: (ActionID, ActionError) -> Void = { _, _ in }
    private let capabilities: HostCapabilities, context: ComponentContext
    private var host: HostComponent?

    init(catalog: Catalog, capabilities: HostCapabilities, ledger: Ledger) {
        self.catalog = catalog; self.capabilities = capabilities
        context = capabilities.context(for: ledger.host, manifest: catalog.host)
    }
    func availability(of action: ActionID, kind: Content.Kind?, from entry: EntryID) -> ActionError? {
        guard let found = catalog.action(action), found.entries.contains(entry), kind.map(found.accepts.contains) ?? true
        else { return .notAccepted }
        let owner = catalog.owner(of: action)!
        return owner == .host ? nil : .disabled(owner)
    }
    func actions(for kind: Content.Kind, target: ScreenTarget?, from entry: EntryID) -> [ActionDescriptor] {
        catalog.actions.filter { availability(of: $0.id, kind: kind, from: entry) == nil }
            .sorted { ($0.placement.order, $0.id) < ($1.placement.order, $1.id) }
    }
    func start(_ call: Invocation) throws(ActionError) -> Task<Result<Content, ActionError>, Never> {
        do throws(ActionError) {
            if let reason = availability(of: call.action, kind: call.input.kind, from: call.source) { throw reason }
            if host == nil { host = try HostComponent(context: context) }
            let host = host!
            return Task {
                do throws(ActionError) { return .success(try await host.perform(call)) } catch {
                    if error != .cancelled { onFailure(call.action, error) }
                    return .failure(error)
                }
            }
        } catch { onFailure(call.action, error); throw error }
    }
    func control(_ control: SessionControl, session: InvocationID) {}
    func cancel(_ session: InvocationID) {}
}

/// 能力登记的临时替身，`register` 与 CapabilityRegistry 同名同参，登记处换过去时不用改。
@MainActor final class HostCapabilities {
    private var makers: [CapabilityID: (Owner) -> Any] = [:]
    func register<S>(_ key: Capability<S>, make: @escaping (Owner) -> S) { makers[key.id] = make }
    func context(for owner: Owner, manifest: ComponentManifest) -> ComponentContext {
        let declared = manifest.declaredCapabilities
        return ComponentContext(owner: owner) { [weak self] id in declared.contains(id) ? self?.makers[id]?(owner) : nil }
    }
}
