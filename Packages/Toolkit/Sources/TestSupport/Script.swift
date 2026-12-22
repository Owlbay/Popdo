import Contracts

/// 可编程的测试组件：行为由闭包决定。用 `Script.of(id)` 取得脚本。
@MainActor public final class Script {
    public var perform: (Invocation, Owner) async throws(ActionError) -> Content = { _, _ throws(ActionError) in .empty }
    public var unsaved: [UnsavedItem] = []
    public var shutdown: () async throws(ActionError) -> Void = { }
    public var controls: [SessionControl] = []
    /// 实例存在时的额外条件。
    public var availability: (ActionID) -> ActionError? = { _ in nil }
    public private(set) var created = 0
    public init() {}
    func didCreate() { created += 1 }
}
@MainActor public protocol ScriptedComponent: Component {
    static var script: Script { get set }
}
@MainActor public final class ScriptRunner {
    let owner: Owner, script: Script
    public init(_ context: ComponentContext, _ script: Script) { owner = context.owner; self.script = script; script.didCreate() }
    public func perform(_ call: Invocation) async throws(ActionError) -> Content { try await script.perform(call, owner) }
    public var unsaved: [UnsavedItem] { script.unsaved }
    public func availability(of action: ActionID) -> ActionError? { script.availability(action) }
    public func control(_ control: SessionControl) { script.controls.append(control) }
    public func shutdown() async throws(ActionError) { try await script.shutdown() }
}
