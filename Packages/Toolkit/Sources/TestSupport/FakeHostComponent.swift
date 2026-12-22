import Contracts

/// 宿主组件替身，动作 ID 与正式宿主一致。
public final class FakeHostComponent: Component {
    public nonisolated static let manifest = ComponentManifest(id: .host, title: "MacToolkit", enabledByDefault: true, actions: [
        ActionDescriptor(id: "host.settings", title: "设置"),
    ])
    public init(context: ComponentContext) throws(ActionError) {}
    public func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    public func shutdown() async throws(ActionError) {}
}
