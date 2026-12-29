import Contracts
import CoreGraphics
import Hotkeys
@testable import StillCapture
import Testing
import ToolkitTestSupport

/// 像窗口布局：作用于前台窗口的动作。
private final class Layout: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "layout", title: "窗口布局", enabledByDefault: true, actions: [
        ActionDescriptor(id: "layout.left", title: "左半屏", usesTarget: true, suggestedKey: KeyCombo(123, [.control, .option])),
        ActionDescriptor(id: "layout.right", title: "右半屏", usesTarget: true),
        .fixedKey("layout.close", "关闭面板", in: "layout.panel", KeyCombo(2, [.option, .command])),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func control(_ control: SessionControl, session: InvocationID) { runner.control(control) }
    func shutdown() async throws(ActionError) {}
}
/// 像听写：两种触发都行，默认按住。
private final class Talk: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "talk", title: "听写", enabledByDefault: true, actions: [
        ActionDescriptor(id: "talk.start", title: "听写", triggers: [.press, .hold], controls: [.finish], suggestedKey: KeyCombo(46, [.control, .command]), prefersHold: true),
        ActionDescriptor(id: "talk.plain", title: "都行", triggers: [.press, .hold], controls: [.finish]),
        ActionDescriptor(id: "talk.only", title: "只能按住", triggers: [.hold], controls: [.finish]),
        ActionDescriptor(id: "talk.tap", title: "只能按一下", prefersHold: true),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func control(_ control: SessionControl, session: InvocationID) { runner.control(control) }
    func shutdown() async throws(ActionError) {}
}
/// 记下系统保留键被读了几次、每个键试了几次。
@MainActor private final class CountingRegistrar: HotkeyRegistrar {
    let inner = FakeRegistrar()
    private(set) var reads = 0, dropped: [KeyCombo] = []
    var reserved: Set<KeyCombo> { reads += 1; return inner.reserved }
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) { try inner.register(combo, handler: handler) }
    func unregister(_ combo: KeyCombo) { dropped.append(combo); inner.unregister(combo) }
}

@MainActor @Suite(.serialized) struct 暂停与核对 {
    let left = KeyCombo(123, [.control, .option]), right = KeyCombo(124, [.control, .option]), talk = KeyCombo(46, [.control, .command]), other = KeyCombo(9, [.control, .option])
    let registrar = FakeRegistrar(), bench = Bench(plugin: "t", Layout.self, Talk.self)
    var bindings: [ActionID: HotkeyBinding] { ["layout.left": HotkeyBinding(left), "layout.right": HotkeyBinding(right), "talk.start": HotkeyBinding(talk, hold: true)] }
    var keys: Set<KeyCombo> { Set(registrar.handlers.keys) }
    init() { Layout.script = Script(); Talk.script = Script() }

    // MARK: 目标窗口与触发方式

    @Test func 按下时取前台窗口_只给用得上的动作_触发方式按绑定填() async throws {
        let hotkeys = bench.startHotkeys(registrar, bindings: bindings)
        var calls: [Invocation] = [], asked = 0
        Layout.script.perform = { call, _ in calls.append(call); return .empty }
        Talk.script.perform = { call, _ in calls.append(call); return .empty }
        registrar.press(left)
        #expect(await eventually { calls.count == 1 } && calls[0].target == nil && calls[0].trigger == .press && calls[0].source == .hotkey)   // 没接上就是没有目标
        var front = ScreenTarget.window(.init(number: 7, processID: 70))
        hotkeys.target = { asked += 1; return front }
        registrar.press(left)
        front = .window(.init(number: 8, processID: 80))                                                 // 按下之后前台才换
        #expect(await eventually { calls.count == 2 } && calls[1].target == .window(.init(number: 7, processID: 70)) && asked == 1)
        registrar.press(talk)
        #expect(await eventually { calls.count == 3 } && calls[2].target == nil && calls[2].trigger == .hold && asked == 1)
        try hotkeys.bind("talk.start", to: HotkeyBinding(talk))
        registrar.press(talk)
        #expect(await eventually { calls.count == 4 } && calls[3].trigger == .press)
    }

    /// 功能删掉以后，存着的键没有哪一行能清除，不能再占着组合。
    @Test func 存着已删功能的键_不注册_也不占着组合() throws {
        let hotkeys = bench.startHotkeys(registrar, bindings: ["gone.toggle": HotkeyBinding(other), "layout.left": HotkeyBinding(left)])
        #expect(keys == [left])
        try hotkeys.bind("layout.right", to: HotkeyBinding(other))
        #expect(keys == [left, other])
        #expect(throws: BindFailure.usedBy("layout.left")) { try hotkeys.bind("layout.right", to: HotkeyBinding(left)) }
    }

    @Test func 最前面的普通窗口_本应用_浮层与占位窗口不算() {
        let size = CGSize(width: 400, height: 300)
        let rows: [(number: CGWindowID, process: pid_t, layer: Int, size: CGSize)] = [
            (1, 5, 25, size), (2, 9, 0, size), (3, 5, 0, CGSize(width: 1, height: 1)), (4, 6, 3, size), (5, 7, 0, size), (6, 8, 0, size),
        ]
        #expect(ScreenTargets.frontWindow(in: rows, except: 9) == .window(.init(number: 5, processID: 7)))
        #expect(ScreenTargets.frontWindow(in: rows, except: 1) == .window(.init(number: 2, processID: 9)))
        #expect(ScreenTargets.frontWindow(in: Array(rows.prefix(4)), except: 9) == nil && ScreenTargets.frontWindow(in: [], except: 9) == nil)
    }

    @Test func 新绑定默认按住还是按一下() {
        let hotkeys = bench.startHotkeys(registrar)
        #expect(["talk.start", "talk.plain", "talk.only", "talk.tap", "layout.left"].map(hotkeys.startsHeld) == [true, false, true, false, false])
        #expect(hotkeys.suggested(for: "talk.start") == HotkeyBinding(talk, hold: true) && hotkeys.suggested(for: "layout.left") == HotkeyBinding(left))
    }

    // MARK: 按组件暂停

    @Test func 暂停只撤这个组件的键_绑定留着_恢复后照原样注册() {
        let hotkeys = bench.startHotkeys(registrar, bindings: bindings)
        var saved: [Set<ComponentID>] = [], stored = 0, notified = 0
        hotkeys.persistPauses = { saved.append($0) }; hotkeys.persist = { _ in stored += 1 }
        let token = hotkeys.changes.observe { notified += 1 }; defer { token.cancel() }
        hotkeys.setPaused(true, for: "layout")
        #expect(keys == [talk] && hotkeys.bindings == bindings && hotkeys.isPaused("layout") && !hotkeys.isPaused("talk") && notified > 0)
        #expect(hotkeys.state(of: "layout.left") == .paused && hotkeys.shortcut(for: "layout.left") == nil && hotkeys.state(of: "talk.start") == .active)
        #expect(hotkeys.state(of: "layout.none") == .unbound)
        let before = notified; hotkeys.setPaused(true, for: "layout"); #expect(saved == [["layout"]] && notified == before)   // 没变就不存、不通知
        bench.router.changes.send(); #expect(keys == [talk])

        registrar.occupied = [right]                                                                     // 暂停期间被别的应用拿走
        hotkeys.setPaused(false, for: "layout")
        #expect(keys == [left, talk] && hotkeys.state(of: "layout.right") == .conflicted(.occupied) && saved == [["layout"], []] && stored == 0)
        // 有冲突时暂停，显示的是暂停而不是冲突；恢复时再试一次。
        hotkeys.setPaused(true, for: "layout"); #expect(hotkeys.state(of: "layout.right") == .paused)
        registrar.occupied = []
        hotkeys.setPaused(false, for: "layout"); #expect(keys == [left, right, talk])
    }

    @Test func 启动时已暂停的不注册_暂停期间改绑只存偏好() throws {
        let hotkeys = HotkeyCenter(center: bench.router, registrar: registrar, bindings: bindings, paused: ["layout"])
        hotkeys.setPaused(true, for: "talk"); hotkeys.setPaused(false, for: "talk")
        #expect(keys.isEmpty)                                                                            // 还没启动，能力没登记完
        hotkeys.start()
        #expect(keys == [talk] && hotkeys.state(of: "layout.left") == .paused)
        try hotkeys.bind("layout.left", to: HotkeyBinding(other))
        #expect(keys == [talk] && hotkeys.bindings["layout.left"]?.combo == other && hotkeys.state(of: "layout.left") == .paused)
        #expect(throws: BindFailure.usedBy("layout.left")) { try hotkeys.bind("talk.start", to: HotkeyBinding(other, hold: true)) }   // 暂停的绑定仍占着这个组合
        hotkeys.setPaused(false, for: "layout"); #expect(keys == [other, right, talk])
    }

    @Test func 组件关着时说关着_不说暂停() async throws {
        let hotkeys = bench.startHotkeys(registrar, bindings: bindings)
        hotkeys.setPaused(true, for: "layout")
        try await bench.runtime.disable(["layout"])
        #expect(hotkeys.state(of: "layout.left") == .suspended(.disabled("layout")))
        try bench.runtime.enable(["layout"])
        #expect(hotkeys.state(of: "layout.left") == .paused && keys == [talk])
    }

    @Test func 按住说话时暂停_取消而不提交() async {
        let hotkeys = bench.startHotkeys(registrar, bindings: bindings)
        Talk.script.perform = { call, _ throws(ActionError) in
            call.report(SessionStatus("正在听"))
            while Talk.script.controls.isEmpty { if Task.isCancelled { throw .cancelled }; await Task.yield() }
            return .empty
        }
        registrar.press(talk)
        #expect(await eventually { bench.router.sessions.first?.status != nil })
        hotkeys.setPaused(true, for: "talk")
        #expect(await eventually { bench.router.sessions.isEmpty } && Talk.script.controls.isEmpty && bench.events.observerCount == 0)
    }

    // MARK: 三个条件叠在一起

    @Test func 暂停的组件_录入开始又结束后仍没有注册() {
        let hotkeys = bench.startHotkeys(registrar, bindings: bindings)
        hotkeys.setPaused(true, for: "layout")
        hotkeys.isRecording = true; #expect(keys.isEmpty && hotkeys.shortcut(for: "talk.start") == talk && hotkeys.state(of: "layout.left") == .paused)
        hotkeys.isRecording = false; #expect(keys == [talk])
    }

    @Test func 录入期间恢复_录入结束后才注册() {
        let hotkeys = bench.startHotkeys(registrar, bindings: bindings)
        registrar.occupied = [right]
        hotkeys.setPaused(true, for: "layout"); hotkeys.setPaused(false, for: "layout")
        #expect(hotkeys.state(of: "layout.right") == .conflicted(.occupied))
        hotkeys.isRecording = true
        hotkeys.setPaused(true, for: "layout"); hotkeys.setPaused(false, for: "layout")
        registrar.occupied = []
        #expect(keys.isEmpty && registrar.handlers.isEmpty)
        hotkeys.isRecording = false
        #expect(keys == [left, right, talk])                                                             // 旧的失败记录随暂停作废，恢复时重新试过
    }

    @Test func 两份占用叠加_全部结束才恢复_期间照常显示键() {
        let hotkeys = bench.startHotkeys(registrar, bindings: bindings)
        let first = hotkeys.pauseAll(), second = hotkeys.pauseAll()
        #expect(keys.isEmpty && hotkeys.state(of: "layout.left") == .suspended(nil) && hotkeys.shortcut(for: "layout.left") == left)
        hotkeys.isRecording = true
        first.cancel(); first.cancel(); #expect(keys.isEmpty)
        hotkeys.isRecording = false; bench.router.changes.send(); hotkeys.recheck(); #expect(keys.isEmpty)
        second.cancel(); #expect(keys == [left, right, talk])
        do { let dropped = hotkeys.pauseAll(); #expect(keys.isEmpty && dropped.isActive) }
        #expect(keys.count == 3)                                                                         // 丢掉凭据等于结束
    }

    @Test func 占用期间改绑只存偏好_结束后生效() throws {
        let hotkeys = bench.startHotkeys(registrar, bindings: bindings), pause = hotkeys.pauseAll()
        try hotkeys.bind("layout.left", to: HotkeyBinding(other))
        #expect(keys.isEmpty && hotkeys.bindings["layout.left"]?.combo == other)
        registrar.occupied = [other]
        pause.cancel()
        #expect(hotkeys.state(of: "layout.left") == .conflicted(.occupied) && keys == [right, talk])
    }

    // MARK: 重新核对

    @Test func 核对只补失败的_成功的不注销_落进保留键也不撤() {
        let counting = CountingRegistrar(), fake = counting.inner
        fake.occupied = [right]; fake.reserved = [talk]
        let hotkeys = HotkeyCenter(center: bench.router, registrar: counting, bindings: bindings); hotkeys.start()
        #expect(hotkeys.state(of: "layout.right") == .conflicted(.occupied) && hotkeys.state(of: "talk.start") == .conflicted(.reserved) && Set(fake.handlers.keys) == [left])
        var notified = 0
        let token = hotkeys.changes.observe { notified += 1 }; defer { token.cancel() }

        var reads = counting.reads, tries = fake.attempts
        hotkeys.recheck()
        #expect(counting.reads == reads + 1 && fake.attempts == tries + 1 && notified == 0)               // 还是老样子：不通知
        fake.occupied = []; fake.reserved = [left]
        reads = counting.reads; tries = fake.attempts
        hotkeys.recheck()
        #expect(Set(fake.handlers.keys) == [left, right, talk] && counting.dropped.isEmpty && hotkeys.state(of: "layout.left") == .active)
        #expect(counting.reads == reads + 1 && fake.attempts == tries + 2 && notified == 1)
        hotkeys.recheck(); #expect(fake.attempts == tries + 2 && notified == 1)                           // 没有失败的就什么也不做
    }

    @Test func 核对时原因变了也通知_撞上固定键的仍算不合规() {
        registrar.reserved = [left]
        let hotkeys = bench.startHotkeys(registrar, bindings: ["layout.left": HotkeyBinding(left), "talk.tap": HotkeyBinding(KeyCombo(2, [.option, .command]))])
        #expect(hotkeys.state(of: "talk.tap") == .conflicted(.reserved))
        var notified = 0
        let token = hotkeys.changes.observe { notified += 1 }; defer { token.cancel() }
        registrar.reserved = []; registrar.occupied = [left]
        hotkeys.recheck()
        #expect(hotkeys.state(of: "layout.left") == .conflicted(.occupied) && hotkeys.state(of: "talk.tap") == .conflicted(.reserved) && notified == 1)
    }

    @Test(arguments: ["录入", "占用", "还没启动"]) func 不该注册的时候核对_一个也不试(_ reason: String) {
        registrar.occupied = [left]
        let hotkeys = HotkeyCenter(center: bench.router, registrar: registrar, bindings: bindings)
        if reason != "还没启动" { hotkeys.start() }
        var hold: Subscription?
        switch reason { case "录入": hotkeys.isRecording = true; case "占用": hold = hotkeys.pauseAll(); default: break }
        registrar.occupied = []
        let tries = registrar.attempts
        hotkeys.recheck()
        #expect(registrar.attempts == tries && keys.isEmpty && hotkeys.bindings == bindings)
        hold?.cancel()
    }

    @Test func 暂停的组件_核对时不试也不注册_绑定不动() {
        registrar.occupied = [left, talk]
        let hotkeys = bench.startHotkeys(registrar, bindings: bindings)
        var stored = 0
        hotkeys.persist = { _ in stored += 1 }
        hotkeys.setPaused(true, for: "layout")
        registrar.occupied = []
        let tries = registrar.attempts
        hotkeys.recheck()
        #expect(registrar.attempts == tries + 1 && keys == [talk] && hotkeys.state(of: "layout.left") == .paused)   // 只补没暂停的那个
        #expect(hotkeys.bindings == bindings && stored == 0)
    }

    @Test func 二十个键一起撤下只通知一次() {
        let hotkeys = bench.startHotkeys(registrar, bindings: bindings)
        var seen: [Int] = []
        let token = hotkeys.changes.observe { seen.append(registrar.handlers.count) }; defer { token.cancel() }
        let pause = hotkeys.pauseAll(); #expect(seen == [0])                                             // 听到时已经全部撤下
        pause.cancel(); #expect(seen == [0, 3])
    }
}
