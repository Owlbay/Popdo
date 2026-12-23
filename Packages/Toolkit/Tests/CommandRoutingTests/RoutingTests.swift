import CommandRouting
import Contracts
import CoreGraphics
import Testing
import ToolkitTestSupport

final class Alpha: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.alpha", title: "甲", enabledByDefault: true, actions: [
        ActionDescriptor(id: "alpha.go", title: "执行", accepts: [.empty, .image, .text], entries: [.menu, .hotkey, .selectionToolbar, .intake]),
        ActionDescriptor(id: "alpha.follow", title: "识别", accepts: [.image, .empty], followsSource: true, entries: [.menu, .editorToolbar]),
        ActionDescriptor(id: "alpha.place", title: "摆放", usesTarget: true, entries: [.menu, .selectionToolbar]),
        ActionDescriptor(id: "alpha.shoot", title: "采集", permissions: [.screenCapture], effects: [.capturesScreen]),
        ActionDescriptor(id: "alpha.guarded", title: "样样都要核对", accepts: [.text], usesTarget: true, followsSource: true,
                         entries: [.menu, .selectionToolbar], requires: ["engine"], permissions: [.screenCapture, .accessibility]),
        ActionDescriptor(id: "alpha.record", title: "录制", entries: [.menu, .search, .hotkey, .selectionToolbar],
                         triggers: [.press, .hold], onRepeat: .reveal, controls: [.finish, .pause]),
        ActionDescriptor(id: "alpha.stop", title: "停止录制", role: .control(.finish)),
        ActionDescriptor(id: "alpha.combo", title: "组合", requires: ["engine"]),
        ActionDescriptor(id: "alpha.hide", title: "隐藏", entries: [.menu], role: .whileLive),
        ActionDescriptor(id: "alpha.enter", title: "确认框选", entries: [.menu], scope: "test.panel"),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func availability(of action: ActionID) -> ActionError? { runner.availability(of: action) }
    func control(_ control: SessionControl, session: InvocationID) { runner.control(control) }
    var unsaved: [UnsavedItem] { runner.unsaved }
    var holdings: [Holding] { [Holding(title: "藏着的", symbol: "eye.slash", count: 2, action: "alpha.hide")] }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
final class Engine: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.engine", title: "引擎", enabledByDefault: true, actions: [
        ActionDescriptor(id: "engine.make", title: "产出", produces: [.image], entries: [.menu, .selectionToolbar]),
        ActionDescriptor(id: "engine.shoot", title: "采集", entries: [.selectionToolbar], permissions: [.screenCapture]),
    ], optional: [Capability.handoff.id], provides: ["engine"])
    let runner: ScriptRunner, handoff: any ActionHandoff
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script); handoff = try context.service(.handoff) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
@MainActor @Suite(.serialized) struct 命令路由 {
    let bench: RouterBench, gate = Gate()
    let screen = ScreenTarget.display(.init(id: 1, uuid: "TEST", pixelWidth: 200, pixelHeight: 100, scale: 2))
    init() { Alpha.script = Script(); Engine.script = Script(); bench = RouterBench(Alpha.self, Engine.self) }

    @Test func 停用后返回的迟到结果被丢弃_重开的实例不受影响() async throws {
        // 这个组件故意不理会取消，停用后才带着图像返回。
        Alpha.script.perform = { [gate] _, owner throws(ActionError) in
            let image = try ImageRef(copying: TestImage.make(), scale: 1, owner: owner)
            await gate.wait()
            return .image(image)
        }
        let late = try bench.router.start(Invocation(action: "alpha.go", source: .menu))
        #expect(await eventually { gate.arrivals == 1 })
        bench.host.disable("test.alpha"); bench.host.enable("test.alpha")
        Alpha.script.perform = { _, _ in .text("新") }
        guard case .text("新") = try await bench.run("alpha.go") else { Issue.record("新实例应正常工作"); return }
        gate.open()
        #expect(await late.value == .failure(.disabled("test.alpha")) && Alpha.script.created == 2)
        #expect(bench.ledger.entries().isEmpty)                         // 结果里的图像没有漏出去
    }

    @Test func 汇总正在保持的状态_只问活着的组件_不为此创建实例() async throws {
        #expect(bench.router.holdings.isEmpty && Alpha.script.created == 0 && Engine.script.created == 0)
        try await bench.run("alpha.go")
        #expect(bench.router.holdings == [Holding(title: "藏着的", symbol: "eye.slash", count: 2, action: "alpha.hide")])
        #expect(Alpha.script.created == 1 && Engine.script.created == 0)
        bench.host.disable("test.alpha")
        #expect(bench.router.holdings.isEmpty)
    }

    @Test func 源内容改动后跟随者的结果作废_独立副本不受影响() async throws {
        let canvas = ContentSource()
        Alpha.script.perform = { [gate] _, _ in await gate.wait(); return .text("旧识别") }
        let follow = try bench.router.start(Invocation(action: "alpha.follow", source: .menu, version: canvas.current))
        let copy = try bench.router.start(Invocation(action: "alpha.go", source: .menu, version: canvas.current))
        #expect(await eventually { gate.arrivals == 2 })
        canvas.advance(); gate.open()
        #expect(await follow.value == .failure(.stale))
        #expect(await copy.value == .success(.text("旧识别")))
    }

    @Test func 相同编号只执行一次() async throws {
        var runs = 0
        Alpha.script.perform = { _, _ in runs += 1; return .empty }
        let call = Invocation(action: "alpha.go", source: .menu)
        let first = try bench.router.start(call), second = try bench.router.start(call)
        #expect(first == second)
        _ = await first.value
        #expect(throws: ActionError.stale) { try bench.router.start(call) }
        #expect(runs == 1)
    }

    @Test func 只有真正执行完并交出结果才算成功() async throws {
        var succeeded: [ActionID] = []
        bench.router.onSuccess = { succeeded.append($0) }
        for error in [ActionError.failed(.file, "写不进去"), .cancelled] {
            Alpha.script.perform = { _, _ throws(ActionError) in throw error }
            await #expect(throws: error) { try await bench.run("alpha.go") }
        }
        Alpha.script.perform = { [gate] _, _ in await gate.wait(); return .empty }
        let late = try bench.router.start(Invocation(action: "alpha.go", source: .menu))
        #expect(await eventually { gate.arrivals == 1 })
        bench.host.disable("test.alpha"); gate.open()
        #expect(await late.value == .failure(.disabled("test.alpha")) && succeeded.isEmpty)   // 停用后才返回的不算
        bench.host.enable("test.alpha")
        try await bench.run("alpha.go")
        #expect(succeeded == ["alpha.go"])
    }

    @Test func 授权期间被停用则不执行() async throws {
        bench.permissions.granted = []
        var runs = 0
        Alpha.script.perform = { _, _ in runs += 1; return .empty }
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { try await bench.run("alpha.shoot") }
        // 弹窗开着时组件被停用，随后用户点了允许。
        bench.permissions.onRequest = { [bench] _ in bench.host.disable("test.alpha"); return true }
        await #expect(throws: ActionError.disabled("test.alpha")) { try await bench.run("alpha.shoot") }
        #expect(runs == 0 && bench.permissions.asked.count == 2)
    }

    @Test func 授权弹窗一直没人理_取消照样立刻返回() async throws {
        bench.permissions.granted = []
        bench.permissions.onRequest = { [gate] _ in await gate.wait(); return true }
        let task = try bench.router.start(Invocation(action: "alpha.shoot", source: .menu))
        #expect(await eventually { gate.arrivals == 1 })
        await bench.router.drain("test.alpha")                          // 不等 gate
        #expect(await task.value == .failure(.cancelled) && Alpha.script.created == 1 && bench.failures.isEmpty)
        gate.open()
    }

    @Test func 目标在执行前失效则不执行() async throws {
        var runs = 0
        Alpha.script.perform = { _, _ in runs += 1; return .empty }
        let accepted = try bench.router.start(Invocation(action: "alpha.place", source: .menu, target: screen))
        bench.targetIsCurrent = false                                   // 受理之后、执行之前断屏
        #expect(await accepted.value == .failure(.stale) && runs == 0)
        #expect(throws: ActionError.stale) {
            try bench.router.start(Invocation(action: "alpha.place", source: .menu, target: screen))
        }
    }

    @Test func 旧会话的停止请求不影响新会话() async throws {
        Alpha.script.perform = { [gate] _, _ in await gate.wait(); return .empty }
        let old = Invocation(action: "alpha.record", source: .menu)
        let oldTask = try bench.router.start(old)
        #expect(await eventually { gate.arrivals == 1 })
        gate.open(); _ = await oldTask.value
        let fresh = Gate()
        Alpha.script.perform = { _, _ in await fresh.wait(); return .empty }
        let new = try bench.router.start(Invocation(action: "alpha.record", source: .hotkey))
        #expect(await eventually { fresh.arrivals == 1 })
        bench.router.control(.finish, session: old.id)
        #expect(Alpha.script.controls.isEmpty)
        #expect(bench.router.availability(of: "alpha.stop", from: .menu) == nil)
        let stop = Invocation(action: "alpha.stop", source: .menu)      // 菜单里的停止不依赖发起入口
        _ = try await bench.router.start(stop).value.get()
        #expect(Alpha.script.controls == [.finish])
        fresh.open(); _ = await new.value
        #expect(bench.router.availability(of: "alpha.stop", from: .menu) == .stale)

        // 同一次「停止」、同一次「再按一下」重复到达，都不能碰到后来的会话。
        let last = Gate(), again = Invocation(action: "alpha.record", source: .hotkey)
        Alpha.script.perform = { _, _ in await last.wait(); return .empty }
        let third = try bench.router.start(Invocation(action: "alpha.record", source: .menu))
        #expect(await eventually { last.arrivals == 1 })
        _ = try bench.router.start(again)
        #expect(throws: ActionError.stale) { try bench.router.start(stop) }
        #expect(Alpha.script.controls == [.finish, .reveal])
        last.open(); _ = await third.value
        #expect(throws: ActionError.stale) { try bench.router.start(again) }
    }

    @Test func 能力缺失时组合动作同时从所有入口消失() async throws {
        #expect(bench.router.availability(of: "alpha.combo", from: .menu) == nil)
        bench.host.disable("test.engine")
        for entry in [EntryID.menu, .search, .hotkey] {
            #expect(bench.router.availability(of: "alpha.combo", from: entry) == .missing("engine"))
        }
        #expect(bench.router.availability(of: "alpha.go", from: .menu) == nil)
    }

    @Test func 外部入口只交内容_不能触发采集() {
        #expect(bench.router.actions(for: .text, from: .intake).map(\.id) == ["alpha.go"])
        #expect(bench.router.availability(of: "alpha.go", kind: .empty, from: .intake) == .notAccepted)
        #expect(bench.router.availability(of: "alpha.shoot", kind: .text, from: .service) == .notAccepted)
        #expect(Alpha.script.created == 0)                              // 查询不创建实例
    }

    @Test func 交接换名_不能冒充入口_看不到自己() async throws {
        var received: ImageRef?
        Alpha.script.perform = { call, _ in if case .image(let image) = call.input { received = image }; return .empty }
        let handoff = bench.router.handoff(for: Owner(component: "test.engine", ledger: bench.ledger))
        #expect(handoff.actions(at: .selectionToolbar, for: .empty, target: nil).map(\.id) == ["alpha.go", "alpha.place", "alpha.record"])
        #expect(handoff.actions(at: .menu, for: .empty, target: nil).isEmpty)
        let mine = try ImageRef(copying: TestImage.make(), scale: 1, owner: Owner(component: "test.engine", ledger: bench.ledger))
        try await handoff.perform("alpha.go", at: .selectionToolbar, input: .image(mine), version: nil, target: nil)
        mine.release()
        #expect(bench.ledger.entries().flatMap(\.holders).map(\.component) == ["test.alpha"])
        #expect(try received?.cgImage().width == 200)
        received?.release()
    }

    @Test(arguments: [EntryID.menu, .search, .hotkey, .service, .intake]) func 交接以别的入口名义执行一律拒绝(_ entry: EntryID) async throws {
        let handoff = bench.router.handoff(for: Owner(component: "test.engine", ledger: bench.ledger))
        for action in ["alpha.go", "alpha.record"] as [ActionID] {        // 两者都允许菜单或按键，拦住的只能是入口
            await #expect(throws: ActionError.notAccepted) {
                try await handoff.perform(action, at: entry, input: .text("字"), version: nil, target: nil)
            }
        }
        #expect(Alpha.script.created == 0 && bench.router.sessions.isEmpty)
    }

    // MARK: 可用性

    @Test func 实例在才可用的动作_先看有没有实例_再听实例的() async throws {
        #expect(bench.router.availability(of: "alpha.hide", from: .menu) == .stale)
        #expect(throws: ActionError.stale) { try bench.router.start(Invocation(action: "alpha.hide", source: .menu)) }
        #expect(Alpha.script.created == 0)                              // 不为它创建实例
        _ = try await bench.run("alpha.go")
        #expect(bench.router.availability(of: "alpha.hide", from: .menu) == nil)
        Alpha.script.availability = { $0 == "alpha.go" ? .needsSetup("没有内容") : .stale }
        #expect(bench.router.availability(of: "alpha.hide", from: .menu) == .stale)
        #expect(bench.router.availability(of: "alpha.go", from: .menu) == .needsSetup("没有内容"))   // 普通动作同样听实例的
        #expect(throws: ActionError.needsSetup("没有内容")) { try bench.router.start(Invocation(action: "alpha.go", source: .menu)) }
    }

    @Test func 面板内的固定键不能从全局入口执行() {
        #expect(!bench.router.actions(for: .empty, from: .menu).contains { $0.id == "alpha.enter" })
        #expect(throws: ActionError.notAccepted) { try bench.router.start(Invocation(action: "alpha.enter", source: .menu)) }
        #expect(Alpha.script.created == 0 && bench.router.sessions.isEmpty)
    }

    @Test func 只交出位置时只列用得上位置的动作() {
        #expect(bench.router.actions(for: .empty, target: screen, from: .menu).map(\.id) == ["alpha.place"])
        #expect(bench.router.actions(for: .empty, from: .menu).count > 1)
        #expect(bench.router.actions(for: .image, target: screen, from: .menu).map(\.id) == ["alpha.follow", "alpha.go"])   // 带着内容时不受此限
    }

    @Test func 开关_会话登记_报告_收尾与结束都通知各入口() async throws {
        var count = 0
        let token = bench.router.changes.observe { count += 1 }; defer { token.cancel() }
        func isNotified(_ body: () throws -> Void) rethrows -> Bool { let before = count; try body(); return count > before }
        #expect(isNotified { bench.host.disable("test.engine") } && isNotified { bench.host.enable("test.engine") })
        var report: (@MainActor @Sendable (SessionStatus) -> Void)?
        Alpha.script.perform = { [gate] call, _ in report = call.report; await gate.wait(); return .empty }
        let call = Invocation(action: "alpha.record", source: .menu)
        #expect(try isNotified { _ = try bench.router.start(call) })
        #expect(await eventually { gate.arrivals == 1 })
        #expect(isNotified { report?(SessionStatus("录制中")) } && isNotified { report?(SessionStatus("录制中", fraction: 0.5)) })
        #expect(isNotified { bench.router.control(.finish, session: call.id) })
        let before = count
        gate.open()
        #expect(await eventually { bench.router.sessions.isEmpty } && count > before)
    }

    /// 让引擎组件扮演工具栏，把内容或位置交出去。
    func handOff(_ action: ActionID) throws -> Task<Result<Content, ActionError>, Never> {
        Engine.script.perform = { [bench] _, _ throws(ActionError) in
            try await bench.instance(Engine.self)!.handoff.perform(action, at: .selectionToolbar, input: .empty, version: nil, target: nil)
        }
        return try bench.router.start(Invocation(action: "engine.make", source: .menu))
    }

    @Test func 来源被取消时不等接收方_接收方照常完成() async throws {
        var finished = false
        Alpha.script.perform = { [gate] _, _ in await gate.wait(); finished = true; return .empty }
        let source = try handOff("alpha.go")
        #expect(await eventually { gate.arrivals == 1 })
        await bench.router.drain("test.engine")
        #expect(await source.value == .failure(.cancelled) && !finished)
        gate.open()
        #expect(await eventually { finished && bench.router.sessions.isEmpty })
    }

    @Test func 持续动作在预览里取消_发起方收到错误() async throws {
        Alpha.script.perform = { [gate] _, _ throws(ActionError) in await gate.wait(); throw .cancelled }
        let source = try handOff("alpha.record")
        #expect(await eventually { gate.arrivals == 1 } && bench.router.sessions.count == 2)          // 预览中，发起方还在等
        gate.open()
        #expect(await source.value == .failure(.cancelled) && bench.router.sessions.isEmpty && bench.failures.isEmpty)
    }

    @Test func 持续动作首次报告即放行发起方_之后的失败由宿主提示() async throws {
        Alpha.script.perform = { [gate] call, _ throws(ActionError) in
            call.report(SessionStatus("录制中")); await gate.wait(); throw .failed(.diskFull, "空间不足")
        }
        let source = try handOff("alpha.record")
        #expect(await source.value == .success(.empty))
        bench.host.disable("test.engine")                               // 发起方收场、停用都不影响会话
        #expect(bench.router.sessions.map(\.action.id) == ["alpha.record"] && bench.failures.isEmpty)
        gate.open()
        #expect(await eventually { bench.router.sessions.isEmpty } && bench.failures == [.failed(.diskFull, "空间不足")])
    }

    @Test func 已取消的发起方不会启动对方() async throws {
        let handoff = bench.router.handoff(for: Owner(component: "test.engine", ledger: bench.ledger))
        let task = Task { () -> ActionError? in
            withUnsafeCurrentTask { $0?.cancel() }
            do throws(ActionError) { try await handoff.perform("alpha.go", at: .selectionToolbar, input: .text("字"), version: nil, target: nil); return nil } catch { return error }
        }
        #expect(await task.value == .cancelled && Alpha.script.created == 0)
    }

    @Test func 会话没结束就放掉测试台也不崩溃() async throws {
        var finished = false
        Alpha.script.perform = { [gate] _, _ in await gate.wait(); finished = true; return .empty }
        _ = try RouterBench(Alpha.self).router.start(Invocation(action: "alpha.go", source: .menu))
        #expect(await eventually { gate.arrivals == 1 })
        gate.open()
        #expect(await eventually { finished })
    }
}
