import CapabilityAccess
import CommandRouting
import Contracts
import Testing
import ToolkitTestSupport

/// 有自己的面板，也误把外部入口写进了 `surfaces`。
private final class Panel: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.panel", title: "面板", enabledByDefault: true, actions: [
        ActionDescriptor(id: "panel.again", title: "重录", entries: ["panel.card"]),
        ActionDescriptor(id: "panel.take", title: "收下", accepts: [.empty, .text], entries: [.menu, .intake]),
        ActionDescriptor(id: "panel.write", title: "写盘", accepts: [.text], entries: [.menu, .intake], effects: [.writesFile]),
    ], optional: [Capability.handoff.id], surfaces: ["panel.card", .intake])
    let runner: ScriptRunner, handoff: any ActionHandoff
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script); handoff = try context.service(.handoff) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
/// 样样入口都接受，拦住的只能是交接的规矩。
private final class Peer: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.peer", title: "同伴", enabledByDefault: true, actions: [
        ActionDescriptor(id: "peer.go", title: "执行", entries: EntryID.reserved.union(["panel.card", "peer.card"])),
    ], surfaces: ["peer.card"])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}

@MainActor @Suite(.serialized) struct 入口面 {
    let bench: RouterBench
    init() { Panel.script = Script(); Peer.script = Script(); bench = RouterBench(Panel.self, Peer.self) }
    var handoff: any ActionHandoff { get async throws { _ = try await bench.run("panel.take"); return try #require(bench.instance(Panel.self)).handoff } }
    func perform(_ action: ActionID, at entry: EntryID) async throws { try await handoff.perform(action, at: entry, input: .empty, version: nil, target: nil) }

    @Test(arguments: [EntryID.resultPanel, .pipeline, .pinInline, "panel.card"]) func 以共用的或自己声明的入口交接(_ entry: EntryID) async throws {
        var sources: [EntryID] = []
        Peer.script.perform = { call, _ in sources.append(call.source); return .empty }
        #expect(try await handoff.actions(at: entry, for: .empty, target: nil).map(\.id) == ["peer.go"])
        try await perform("peer.go", at: entry)
        #expect(sources == [entry])
    }

    @Test(arguments: ["peer.card", .menu, .search, .hotkey, .settings, .resume, .service, .intake, "没有人声明"] as [EntryID])
    func 别人的入口_宿主与外部的入口都被拒(_ entry: EntryID) async throws {
        #expect(try await handoff.actions(at: entry, for: .empty, target: nil).isEmpty)
        await #expect(throws: ActionError.notAccepted) { try await perform("peer.go", at: entry) }
        #expect(Peer.script.created == 0 && bench.failures.isEmpty)
    }

    @Test func 看不到自己的动作_但可以重新发起() async throws {
        var performed: [ActionID] = []
        Panel.script.perform = { call, _ in performed.append(call.action); return .empty }
        #expect(try await handoff.actions(at: "panel.card", for: .empty, target: nil).map(\.id) == ["peer.go"])
        try await perform("panel.again", at: "panel.card")
        #expect(performed == ["panel.take", "panel.take", "panel.again"])   // 前两次是取实例
    }

    /// 清单里写了 `.intake`，它仍是外部入口。
    @Test func 清单声明外部入口不会让它变成自己的界面() async throws {
        #expect(bench.router.availability(of: "panel.take", kind: .empty, from: .intake) == .notAccepted)
        #expect(bench.router.availability(of: "panel.write", kind: .text, from: .intake) == .notAccepted)
        #expect(bench.router.availability(of: "panel.take", kind: .text, from: .intake) == nil)
        #expect(bench.router.availability(of: "panel.write", kind: .text, from: .menu) == nil)
    }

    @Test func 设置区经真实路由发起本组件的动作_失败抛回只记录() async throws {
        Setup.script = Script()
        let bench = Bench(plugin: "test", Setup.self), context = bench.settingsContext(for: "test.setup")
        var unattended: [ActionError] = []
        bench.router.onUnattendedFailure = { unattended.append($1) }
        Setup.script.perform = { call, _ in .text("\(call.source)") }
        #expect(try await context.perform("setup.clear") == .text("settings"))
        await #expect(throws: ActionError.notAccepted) { try await context.perform("setup.other") }   // 没写 `.settings`
        Setup.script.perform = { _, _ throws(ActionError) in throw .failed(.file, "没删掉") }
        await #expect(throws: ActionError.failed(.file, "没删掉")) { try await context.perform("setup.clear") }
        #expect(bench.failures.isEmpty && unattended == [.notAccepted, .failed(.file, "没删掉")])
        context.close()
        #expect(bench.ledger.entries().isEmpty)
    }

    @Test func 装配处在一把钥匙里领另一把_记在同一个身份名下_不放宽组件的清单() throws {
        let registry = CapabilityRegistry(), ledger = Ledger(), inner = Capability<Owner>("inner"), outer = Capability<Owner?>("outer")
        #expect(registry.service(inner, for: ledger.host) == nil)          // 没登记
        registry.register(inner) { $0 }
        registry.register(outer) { [unowned registry] in registry.service(inner, for: $0) }
        let owner = Owner(component: "a", ledger: ledger)
        let context = registry.context(for: owner, manifest: ComponentManifest(id: "a", title: "", enabledByDefault: true, actions: [], optional: ["outer"]))
        #expect(try context.service(outer) === owner)
        #expect(throws: ActionError.missing("inner")) { _ = try context.service(inner) }
    }
}
private final class Setup: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.setup", title: "设置", enabledByDefault: true, actions: [
        ActionDescriptor(id: "setup.clear", title: "清除", entries: [.settings]), ActionDescriptor(id: "setup.other", title: "别的"),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}

// MARK: 没有人在场的入口

private final class Watcher: ScriptedComponent {
    static var script = Script()
    nonisolated static let effects: [ActionDescriptor.Effect] =
        [.capturesScreen, .recordsAudio, .startsLiveCapture, .sendsNetwork, .controlsOtherApp, .readsClipboard]
    nonisolated static let manifest = ComponentManifest(id: "test.watch", title: "监听", enabledByDefault: true, actions: [
        ActionDescriptor(id: "watch.resume", title: "恢复", entries: [.menu, .resume, .settings]),
        ActionDescriptor(id: "watch.permit", title: "要权限", entries: [.menu, .resume, .settings], permissions: [.accessibility]),
    ] + effects.map { ActionDescriptor(id: ActionID("watch.\($0)"), title: "副作用", entries: [.menu, .resume, .settings], effects: [$0]) })
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
@MainActor @Suite(.serialized) struct 无人在场的入口 {
    let bench: RouterBench
    init() { Watcher.script = Script(); bench = RouterBench(Watcher.self) }

    @Test func 恢复时缺权限不请求_也不创建实例() async throws {
        bench.permissions.granted = []
        bench.permissions.onRequest = { _ in true }
        await #expect(throws: ActionError.needsPermission(.accessibility)) { try await bench.run("watch.permit", from: .resume) }
        #expect(bench.permissions.asked.isEmpty && Watcher.script.created == 0)
        #expect(bench.unattended == [.needsPermission(.accessibility)] && bench.failures.isEmpty)
        try await bench.run("watch.permit", from: .settings)                 // 设置区有人在场，照常请求
        #expect(bench.permissions.asked == [.accessibility] && Watcher.script.created == 1)
        try await bench.run("watch.permit", from: .resume)                   // 已经有了就照常
    }

    @Test func 受理之后权限被撤掉_恢复同样不请求() async throws {
        bench.permissions.onRequest = { _ in true }
        let task = try bench.router.start(Invocation(action: "watch.permit", source: .resume))
        bench.permissions.granted = []
        #expect(await task.value == .failure(.needsPermission(.accessibility)) && bench.permissions.asked.isEmpty)
    }

    @Test func 恢复时拦下采集_联网与控制别的应用_只放行读剪贴板() {
        let blocked = Watcher.effects.filter { bench.router.availability(of: ActionID("watch.\($0)"), from: .resume) == .notAccepted }
        #expect(blocked == [.capturesScreen, .recordsAudio, .startsLiveCapture, .sendsNetwork, .controlsOtherApp])
        #expect(bench.router.availability(of: "watch.readsClipboard", from: .resume) == nil)
        #expect(throws: ActionError.notAccepted) { try bench.router.start(Invocation(action: "watch.recordsAudio", source: .resume)) }
        #expect(Watcher.effects.allSatisfy { bench.router.availability(of: ActionID("watch.\($0)"), from: .settings) == nil })
        #expect(Watcher.script.created == 0)
    }

    @Test(arguments: [EntryID.settings, .resume]) func 失败只记录不弹窗_取消不报(_ entry: EntryID) async throws {
        Watcher.script.perform = { _, _ throws(ActionError) in throw .failed(.file, "坏了") }
        await #expect(throws: ActionError.failed(.file, "坏了")) { try await bench.run("watch.resume", from: entry) }
        Watcher.script.perform = { _, _ throws(ActionError) in throw .cancelled }
        await #expect(throws: ActionError.cancelled) { try await bench.run("watch.resume", from: entry) }
        #expect(bench.unattended == [.failed(.file, "坏了")] && bench.failures.isEmpty)
        Watcher.script.perform = { _, _ throws(ActionError) in throw .stale }
        await #expect(throws: ActionError.stale) { try await bench.run("watch.resume") }
        #expect(bench.unattended.count == 1 && bench.failures == [.stale])   // 菜单照旧
    }

    /// 说明窗里刚拒绝过的，弹窗入口不再提示；这里没有弹窗，仍要留下记录。
    @Test func 设置区里拒绝授权_照样记录() async throws {
        bench.permissions.granted = []
        await #expect(throws: ActionError.needsPermission(.accessibility)) { try await bench.run("watch.permit", from: .settings) }
        #expect(bench.unattended == [.needsPermission(.accessibility)] && bench.failures.isEmpty)
    }
}
