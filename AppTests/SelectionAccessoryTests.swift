import AppKit
import Contracts
import ExternalRequests
import Hotkeys
@testable import MacToolkit
import Providers
import Selection
import Testing

/// 不碰系统的快捷键与用户的钥匙串。
@MainActor private final class NoKeys: HotkeyRegistrar {
    let reserved: Set<KeyCombo> = []
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {}
    func unregister(_ combo: KeyCombo) {}
}
private struct NoSecrets: SecretStore {
    func read(_ id: String) async throws(ExternalError) -> Secret { throw .noSecret }
    func write(_ secret: Secret, _ id: String) async -> Bool { false }
    func delete(_ id: String) async -> Bool { false }
    func ids() async -> [String]? { [] }
}

/// 不开选区、不显示窗口。随时在后台跑，所以装配时一样正式的东西都不能用：测试宿主与用户装着的应用同一个标识，默认的偏好就是用户那份。
@MainActor @Suite struct 选区附属卡登记 {
    /// 写了 `staysInSelection` 却不跟随来源的：路由会清掉版本，它的卡永远挂不上。
    private func broken(in catalog: Catalog) -> [ActionID] {
        ([catalog.host] + catalog.plugins.flatMap(\.components)).flatMap(\.actions).filter { $0.staysInSelection && !$0.followsSource }.map(\.id)
    }
    @Test func 目录里留在选区的动作都跟随来源() {
        func plugin(follows: Bool) -> PluginManifest {
            PluginManifest(id: "test", title: "", components: [ComponentManifest(id: "test.a", title: "", enabledByDefault: true, actions: [
                ActionDescriptor(id: "a.stay", title: "", followsSource: follows, staysInSelection: true), ActionDescriptor(id: "a.go", title: "")])])
        }
        #expect(broken(in: Catalog(host: HostComponent.manifest, plugins: [plugin(follows: false)])) == ["a.stay"])   // 查得出来
        #expect(broken(in: Catalog(host: HostComponent.manifest, plugins: [plugin(follows: true)])).isEmpty)
        #expect(!Composition.plugins.isEmpty && broken(in: Catalog(host: HostComponent.manifest, plugins: Composition.plugins)).isEmpty)
    }

    @Test func 清单里声明了的领得到_没声明的领不到_没有选区时挂不上() throws {
        let folder = temporaryFolder(), id = Capability.selectionAccessory.id
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder,
                              permissions: NoPermissions(), registrar: NoKeys(), secrets: NoSecrets())
        func service(_ manifest: ComponentManifest) throws(ActionError) -> any SelectionAccessories {
            try app.capabilities.context(for: app.ledger.host, manifest: manifest).service(.selectionAccessory)
        }
        #expect(throws: ActionError.missing(id)) { _ = try service(ComponentManifest(id: "test.none", title: "", enabledByDefault: true, actions: [])) }
        let optional = try service(ComponentManifest(id: "test.card", title: "", enabledByDefault: true, actions: [], optional: [id]))
        _ = try service(ComponentManifest(id: "test.need", title: "", enabledByDefault: true, actions: [ActionDescriptor(id: "need.go", title: "", requires: [id])]))
        let call = Invocation(action: "need.go", source: .selectionToolbar, version: ContentSource().current)
        #expect(throws: ActionError.stale) { _ = try optional.attach(NSView(), for: call, primary: nil) }
        #expect(app.ledger.entries().isEmpty)
    }
}
