import CapabilityAccess
import Contracts
import PluginRuntime
import Testing
import ToolkitTestSupport

/// 用到系统事件，实例存在期间一直订阅。
final class Listening: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "l.on", title: "监听", enabledByDefault: true, actions: [
        ActionDescriptor(id: "l.go", title: "执行", entries: [.menu, .search, .hotkey, .pinMenu], requires: [Capability.systemEvents.id], onRepeat: .reveal, controls: [.finish]),
    ])
    let runner: ScriptRunner, events: any SystemEvents
    var subscription: Subscription?
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script); events = try context.service(.systemEvents) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        if subscription == nil { subscription = events.observe { _ in } }
        return try await runner.perform(call)
    }
    func shutdown() async throws(ActionError) { subscription?.cancel(); subscription = nil; try await runner.shutdown() }
}
final class Quiet: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "l.off", title: "默认关", enabledByDefault: false, actions: [ActionDescriptor(id: "l.quiet", title: "安静")])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    var unsaved: [UnsavedItem] { runner.unsaved }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}

@MainActor @Suite(.serialized) struct 组件生命周期 {
    let bench: Bench
    init() { Listening.script = Script(); Quiet.script = Script(); bench = Bench(plugin: "l", Listening.self, Quiet.self) }

    @Test func 循环开关十次_每次只登记一份_只触发一次() async throws {
        var performed = 0
        Listening.script.perform = { _, _ in performed += 1; return .empty }
        for round in 1...10 {
            #expect(bench.events.observerCount == 0 && bench.instance(Listening.self) == nil)   // 只开不用，不建实例也不监听
            #expect(bench.router.actions(for: .empty, from: .menu).map(\.id) == ["host.settings", "l.go"])
            try await bench.run("l.go"); try await bench.run("l.go")
            #expect(performed == round * 2 && bench.events.observerCount == 1 && Listening.script.created == round)
            try await bench.runtime.disable(["l.on"])
            #expect(bench.router.actions(for: .empty, from: .menu).map(\.id) == ["host.settings"])
            try bench.runtime.enable(["l.on"])
        }
        #expect(Quiet.script.created == 0)                              // 开关别的组件不会激活它
    }

    @Test func 停用再启用后_旧实例留下的回调什么也做不了() async throws {
        var calls: [(call: Invocation, owner: Owner)] = [], gate = Gate()
        Listening.script.perform = { call, owner in calls.append((call, owner)); call.report(SessionStatus("开始")); await gate.wait(); return .empty }
        let first = try bench.router.start(Invocation(action: "l.go", source: .menu))
        #expect(await eventually { gate.arrivals == 1 })
        let stop = Task { try await bench.runtime.disable(["l.on"]) }
        #expect(await eventually { bench.runtime.state(of: "l.on") == .stopping })
        gate.open(); try await stop.value
        #expect(await first.value == .failure(.disabled("l.on")))

        try bench.runtime.enable(["l.on"])
        gate = Gate()
        let second = try bench.router.start(Invocation(action: "l.go", source: .menu))
        #expect(await eventually { gate.arrivals == 1 })
        let old = calls[0], new = calls[1]
        old.call.report(SessionStatus("旧的"))
        #expect(bench.router.sessions.map(\.status?.text) == ["开始"] && old.owner.epoch == 1 && new.owner.epoch == 2)
        var committed = false
        await #expect(throws: ActionError.disabled("l.on")) { try await old.owner.run("旧任务", work: {}, commit: { committed = true }) }
        await #expect(throws: ActionError.disabled("l.on")) {
            try await bench.router.handoff(for: old.owner).perform("l.quiet", at: .pinMenu, input: .empty, version: nil, target: nil)
        }
        #expect(!committed && bench.ledger.entries(of: "l.on").isEmpty)
        gate.open(); #expect(await second.value == .success(.empty))
    }

    /// 提交点那一次通知里，任何入口都已经看不到它；此时收尾还没开始。
    @Test func 停用时所有入口在同一刻失效() async throws {
        try await bench.run("l.go")
        var shutdowns = 0, seen: [[ActionError?]] = []
        Listening.script.shutdown = { shutdowns += 1 }
        let entries: [EntryID] = [.menu, .search, .hotkey, .pinMenu]
        let watching = bench.router.changes.observe { [bench] in
            seen.append(entries.map { bench.router.availability(of: "l.go", kind: .empty, from: $0) } + (shutdowns == 0 ? [] : [.cancelled]))
        }
        try await bench.runtime.disable(plugin: "l")
        watching.cancel()
        #expect(seen.first == Array(repeating: ActionError.disabled("l.on"), count: 4) && shutdowns == 1)
        #expect(throws: ActionError.disabled("l.on")) { try bench.router.start(Invocation(action: "l.go", source: .hotkey)) }
    }

    @Test func 保存失败则整个插件保持原状_重试时已存好的不再存() async throws {
        try bench.runtime.enable(["l.off"])
        try await bench.run("l.go"); try await bench.run("l.quiet")
        var saved: [String] = [], fails = true, shutdowns = 0
        func item(_ title: String, failing: Bool = false) -> UnsavedItem {
            UnsavedItem(id: ContentSource().current, title: title) { () throws(ActionError) in
                if failing, fails { throw .failed(.diskFull, "空间不足") }
                saved.append(title); Quiet.script.unsaved.removeAll { $0.title == title }
            }
        }
        Quiet.script.unsaved = [item("甲"), item("乙", failing: true)]
        Quiet.script.shutdown = { shutdowns += 1 }; Listening.script.shutdown = { shutdowns += 1 }
        bench.answer(.save)
        await #expect(throws: ActionError.failed(.diskFull, "空间不足")) { try await bench.runtime.disable(plugin: "l") }
        #expect(bench.runtime.switches.enabled == ["l.on", "l.off"] && shutdowns == 0 && Quiet.script.unsaved.map(\.title) == ["乙"])
        try await bench.run("l.go"); try await bench.run("l.quiet")       // 两个都还能用，仍是原来的实例
        #expect(Listening.script.created == 1 && Quiet.script.created == 1)
        fails = false
        try await bench.runtime.disable(plugin: "l")
        #expect(saved == ["甲", "乙"] && shutdowns == 2 && bench.runtime.switches.enabled.isEmpty)
    }

    @Test func 单组件直接启用_多个且默认都关先勾选() throws {
        func open(_ components: [ComponentManifest], _ types: [any Component.Type]) throws -> (opened: Bool, on: Set<ComponentID>) {
            let bench = Bench([PluginManifest(id: "p", title: "p", components: components)], types: types)
            return (try bench.runtime.enable(plugin: "p"), bench.runtime.switches.enabled)
        }
        let single = try open([Quiet.manifest], [Quiet.self])
        #expect(single.opened && single.on == ["l.off"])
        var other = Quiet.manifest; other.id = "l.other"; other.actions = []
        let several = try open([Quiet.manifest, other], [Quiet.self])
        #expect(!several.opened && several.on.isEmpty)
    }

    @Test func 升级新增的组件只在插件开着时套用默认() async throws {
        func upgraded(from book: SwitchBook) -> Set<ComponentID> {
            var added = Quiet.manifest; added.id = "l.new"; added.enabledByDefault = true; added.actions = []
            return Bench([PluginManifest(id: "l", title: "l", components: [Listening.manifest, Quiet.manifest, added])],
                         types: [Listening.self, Quiet.self], switches: book).runtime.switches.enabled
        }
        #expect(upgraded(from: bench.runtime.switches) == ["l.on", "l.new"])
        try await bench.runtime.disable(plugin: "l")
        #expect(upgraded(from: bench.runtime.switches).isEmpty)          // 用户整个关掉过，不自动打开
    }

    @Test func 共用的资源由最后一个持有者释放() async throws {
        try bench.runtime.enable(["l.off"])
        var mine: Hold?, theirs: Hold?, receiver: Owner?
        Quiet.script.perform = { _, owner in receiver = owner; return .empty }
        try await bench.run("l.quiet")
        Listening.script.perform = { [bench] _, owner throws(ActionError) in
            mine = bench.ledger.hold(label: "图像", for: owner)
            theirs = try mine?.shared(with: receiver!)
            return .empty
        }
        Listening.script.shutdown = { mine?.release() }; Quiet.script.shutdown = { theirs?.release() }
        try await bench.run("l.go")
        #expect(bench.ledger.entries().first?.holders.count == 2)
        try await bench.runtime.disable(["l.on"])
        #expect(bench.ledger.entries(of: "l.off").count == 1)
        try await bench.runtime.disable(["l.off"])
        #expect(bench.ledger.entries().isEmpty)
    }

    @Test func 恢复启动仍可改开关_正常启动后按最新的来() async throws {
        let plugins = [PluginManifest(id: "l", title: "l", components: [Listening.manifest, Quiet.manifest])]
        let safe = Bench(plugins, types: [Listening.self, Quiet.self], recovering: true)
        var saved = safe.runtime.switches
        safe.runtime.persist = { saved = $0 }
        try await safe.runtime.disable(["l.on"]); try safe.runtime.enable(["l.off"])
        await #expect(throws: ActionError.disabled("l.off")) { try await safe.run("l.quiet") }
        #expect(Listening.script.created == 0 && Quiet.script.created == 0 && safe.events.observerCount == 0)
        let normal = Bench(plugins, types: [Listening.self, Quiet.self], switches: saved)
        try await normal.run("l.quiet")
        await #expect(throws: ActionError.disabled("l.on")) { try await normal.run("l.go") }
    }

    @Test func 停用正在询问时不能退出_退出后不再受理() async throws {
        try await bench.run("l.go")
        try bench.runtime.enable(["l.off"]); try await bench.run("l.quiet")
        Quiet.script.unsaved = [UnsavedItem(id: ContentSource().current, title: "稿") { () throws(ActionError) in }]
        let gate = Gate()
        bench.runtime.askUnsaved = { _ in await gate.wait(); return nil }
        let stop = Task { try? await bench.runtime.disable(["l.off"]) }
        #expect(await eventually { gate.arrivals == 1 })
        await #expect(throws: ActionError.busy("l.off", nil)) { try await bench.runtime.prepareToQuit() }
        gate.open(); await stop.value
        #expect(bench.runtime.state(of: "l.off") == .live)
        bench.answer(.discard)
        try await bench.runtime.prepareToQuit()
        #expect(bench.runtime.admission(of: "l.on") == .disabled("l.on"))
    }
}
