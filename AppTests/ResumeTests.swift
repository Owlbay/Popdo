import Contracts
import Foundation
@testable import MacToolkit
import Testing

/// 常驻监听：恢复动作只把活儿排好就返回，活儿本身一直在后台。
@MainActor private final class Watch: Component {
    static var created = 0, sources: [EntryID] = [], wants: (ResumeProbe) -> Bool = { _ in true }, error: ActionError?
    nonisolated static let manifest = ComponentManifest(id: "r.watch", title: "监听", enabledByDefault: true, actions: [
        ActionDescriptor(id: "r.watch.start", title: "开始", entries: [.resume]),
    ], settingsVersion: 2, resume: "r.watch.start")
    private var work: Task<Void, Never>?
    init(context: ComponentContext) throws(ActionError) { Self.created += 1 }
    static func wantsResume(_ probe: ResumeProbe) -> Bool { wants(probe) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        Self.sources.append(call.source)
        if let error = Self.error { throw error }
        work = Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)) } }
        return .empty
    }
    var activities: [Activity] { work == nil ? [] : [Activity(id: "listen", title: "监听", symbol: "ear", state: .listening)] }
    func shutdown() async throws(ActionError) { work?.cancel(); await work?.value; work = nil }
}
/// 公共部分也可以恢复：同插件第一个普通组件开着时发一次。
@MainActor private final class Shared: Component {
    static var created = 0
    nonisolated static let manifest = ComponentManifest(id: "r.shared", title: "公共", enabledByDefault: false, actions: [
        ActionDescriptor(id: "r.shared.start", title: "开始", entries: [.resume]),
    ], isShared: true, resume: "r.shared.start")
    init(context: ComponentContext) throws(ActionError) { Self.created += 1 }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}
/// 没写 `resume`，或写了别人的动作，都不该被叫起。
@MainActor private final class Idle: Component {
    static var created = 0
    nonisolated static let manifest = ComponentManifest(id: "r.idle", title: "闲着", enabledByDefault: true, actions: [], resume: "r.watch.start")
    init(context: ComponentContext) throws(ActionError) { Self.created += 1 }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 不显示任何窗口。
@MainActor @Suite(.serialized) final class 后台恢复 {
    private let folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk()
    init() {
        Watch.created = 0; Watch.sources = []; Watch.wants = { _ in true }; Watch.error = nil
        Shared.created = 0; Idle.created = 0
        desk.windows = { [] }; desk.isActive = false   // 用户在别的应用里
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func compose(recovering: Bool = false) throws -> Composition {
        let types: [any Component.Type] = [Watch.self, Shared.self, Idle.self]
        let app = Composition(shell: shell, recovering: recovering, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)),
                              dataFolder: folder, permissions: NoPermissions(), focus: desk.focus, registrations: [Registration(plugin: "r", components: types)],
                              plugins: [PluginManifest(id: "r", title: "恢复", components: types.map { $0.manifest })])
        app.center.onFailure = { Issue.record("不该弹窗：\($0) \($1)") }   // 正式的会真的弹出来
        return app
    }
    /// 恢复动作都返回了。
    private func settled(_ app: Composition) async -> Bool { await eventually { app.center.sessions.isEmpty } }

    @Test func 启动完成时发起一次_做完登记即返回_不占会话与前台() async throws {
        let app = try compose()
        #expect(Watch.created == 0)                                  // 装配时不发
        app.launch()
        #expect(Watch.created == 1 && Shared.created == 1 && Idle.created == 0)
        #expect(await settled(app) && Watch.sources == [.resume])
        #expect(!desk.focus.isListening && desk.given.isEmpty)       // 没有谁还占着前台
        #expect(app.center.activities.map(\.activity.state) == [.listening])
        app.runtime.changes.send(); app.resumer.start()
        #expect(await settled(app) && Watch.sources.count == 1)
        try await app.runtime.disable(plugin: "r")
        #expect(app.ledger.entries().isEmpty)
    }

    @Test func 不需要恢复的不创建实例_问的时候读得到偏好与已有的目录() async throws {
        let app = try compose()
        try app.vault.preferences("r.watch", version: 2).save("记下的")
        let cache = folder.appending(path: "r.watch/cache")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        var asked = 0
        Watch.wants = { probe in
            asked += 1
            #expect((try? probe.preferences.load(String.self) { _, _ in "" }) == "记下的")
            #expect(probe.folder(.cache)?.path == cache.path && probe.folder(.recovery) == nil)
            return false
        }
        app.launch()
        #expect(asked == 1 && Watch.created == 0 && Watch.sources.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "r.watch/recovery").path))
    }

    @Test func 每次开启各发一次_公共部分随第一个普通组件() async throws {
        let app = try compose()
        try await app.runtime.disable(plugin: "r")
        app.launch()
        #expect(Watch.created == 0 && Shared.created == 0)           // 关着的不恢复
        try app.runtime.enable(["r.idle"])
        #expect(await settled(app) && Shared.created == 1 && Watch.created == 0)
        try app.runtime.enable(["r.watch"])
        #expect(await settled(app) && Watch.sources == [.resume] && Shared.created == 1)
        try await app.runtime.disable(["r.watch"]); try app.runtime.enable(["r.watch"])
        #expect(await settled(app) && Watch.created == 2 && Watch.sources.count == 2)
    }

    @Test func 只停实例之后由发起方要求才恢复() async throws {
        let app = try compose()
        app.launch()
        #expect(await settled(app))
        try await app.runtime.stop(["r.watch"])
        #expect(Watch.created == 1 && app.center.activities.isEmpty)   // 停完可能还要删数据，不自己回来
        app.resumer.resume(["r.watch"])
        #expect(await settled(app) && Watch.created == 2 && app.center.activities.count == 1)
        try await app.runtime.disable(["r.watch"])
        app.resumer.resume(["r.watch"])                              // 关着的不理会
        #expect(Watch.created == 2)
    }

    @Test func 恢复模式里不问也不发() async throws {
        let app = try compose(recovering: true)
        Watch.wants = { _ in Issue.record("恢复模式里不该问"); return true }
        app.launch()
        try await app.runtime.disable(["r.watch"]); try app.runtime.enable(["r.watch"])
        app.resumer.resume(["r.watch"])
        #expect(Watch.created == 0 && Shared.created == 0)
    }

    @Test func 失败只记到功能页_不弹窗() async throws {
        let app = try compose()
        Watch.error = .failed(.file, "索引打不开")
        app.launch()
        #expect(await settled(app) && app.pluginCenter.failureReason(of: "r.watch") == "索引打不开")
        #expect(!desk.focus.isListening && shell.calls.isEmpty)
    }
}
