import Contracts
import Foundation
import Hotkeys
import Testing
import ToolkitTestSupport

final class Keyed: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "k", title: "键", enabledByDefault: true, actions: [
        ActionDescriptor(id: "k.a", formerIDs: ["k.old"], title: "甲", suggestedKey: KeyCombo(1, [.control, .command])),
        ActionDescriptor(id: "k.b", title: "乙"),
        ActionDescriptor(id: "k.talk", title: "按住说话", triggers: [.press, .hold], controls: [.finish]),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func control(_ control: SessionControl, session: InvocationID) { runner.control(control) }
    func shutdown() async throws(ActionError) {}
}

@MainActor @Suite(.serialized) struct 快捷键 {
    let first = KeyCombo(1, [.control, .command]), second = KeyCombo(2, [.control, .command])
    let third = KeyCombo(3, [.control, .command]), registrar = FakeRegistrar()
    init() { Keyed.script = Script(); Combined.script = Script() }

    @Test func 全新安装零注册() {
        let bench = Bench(plugin: "k", Keyed.self), hotkeys = bench.startHotkeys(registrar)
        #expect(registrar.handlers.isEmpty && hotkeys.state(of: "k.a") == .unbound)
    }

    @Test func 冲突与系统拒绝都保留旧键() throws {
        let bench = Bench(plugin: "k", Keyed.self), hotkeys = bench.startHotkeys(registrar, bindings: ["k.old": HotkeyBinding(first)])     // 旧 ID 迁移
        #expect(hotkeys.state(of: "k.a") == .active)
        #expect(throws: BindFailure.usedBy("k.a")) { try hotkeys.bind("k.b", to: HotkeyBinding(first)) }
        registrar.occupied = [second]
        #expect(throws: BindFailure.rejected(.occupied)) { try hotkeys.bind("k.a", to: HotkeyBinding(second)) }
        registrar.reserved = [KeyCombo(49, .command)]
        #expect(throws: BindFailure.reservedBySystem) { try hotkeys.bind("k.a", to: HotkeyBinding(KeyCombo(49, .command))) }
        #expect(throws: BindFailure.notAllowed) { try hotkeys.bind("k.a", to: HotkeyBinding(KeyCombo(0, .shift))) }
        #expect(throws: BindFailure.notAllowed) { try hotkeys.bind("k.a", to: HotkeyBinding(second, hold: true)) }
        #expect(Array(registrar.handlers.keys) == [first] && hotkeys.bindings["k.a"]?.combo == first)
    }

    @Test func 停用释放_重开只试一次_冲突有提示() async throws {
        let bench = Bench(plugin: "k", Keyed.self), hotkeys = bench.startHotkeys(registrar, bindings: ["k.a": HotkeyBinding(first)])
        try await bench.runtime.disable(["k"])
        #expect(registrar.handlers.isEmpty && hotkeys.state(of: "k.a") == .suspended(.disabled("k")))
        registrar.occupied = [first]
        try bench.runtime.enable(["k"])
        #expect(hotkeys.state(of: "k.a") == .conflicted(.occupied) && hotkeys.bindings["k.a"] != nil)
        #expect(bench.router.availability(of: "k.a", from: .menu) == nil)                          // 菜单照常
    }

    @Test func 录入期间不触发业务() async throws {
        let bench = Bench(plugin: "k", Keyed.self), hotkeys = bench.startHotkeys(registrar, bindings: ["k.a": HotkeyBinding(first)])
        hotkeys.isRecording = true
        #expect(registrar.handlers.isEmpty)
        hotkeys.isRecording = false
        #expect(hotkeys.state(of: "k.a") == .active)
    }

    @Test func 按住与松开属于同一会话_未开始就松手不执行() async throws {
        let bench = Bench(plugin: "k", Keyed.self), hotkeys = bench.startHotkeys(registrar, bindings: ["k.talk": HotkeyBinding(second, hold: true)])
        var runs = 0
        Keyed.script.perform = { _, _ throws(ActionError) in
            runs += 1
            while Keyed.script.controls.isEmpty { if Task.isCancelled { throw .cancelled }; await Task.yield() }
            return .empty
        }
        registrar.press(second); registrar.release(second)
        #expect(await eventually { bench.router.sessions.isEmpty } && runs == 0)
        registrar.press(second)
        #expect(await eventually { runs == 1 })
        registrar.release(second)
        #expect(await eventually { bench.router.sessions.isEmpty } && Keyed.script.controls == [.finish])
        Keyed.script.controls = []
        registrar.press(second)
        #expect(await eventually { runs == 2 })
        hotkeys.releaseHeld()                                                                 // 锁屏
        #expect(await eventually { bench.router.sessions.isEmpty } && Keyed.script.controls.isEmpty)
    }

    @Test func 登记完能力才启动_已保存的绑定照样生效() {
        let bench = Bench(plugin: "k", Keyed.self)
        let hotkeys = HotkeyCenter(center: bench.router, registrar: registrar, bindings: ["k.a": HotkeyBinding(first)])
        #expect(registrar.handlers.isEmpty)
        hotkeys.start()
        #expect(registrar.handlers.count == 1)
    }

    @Test func 录入中直接改绑_被拒绝时旧键仍有效() {
        let bench = Bench(plugin: "k", Keyed.self)
        let hotkeys = bench.startHotkeys(registrar, bindings: ["k.a": HotkeyBinding(first), "k.b": HotkeyBinding(third)])
        registrar.occupied = [second]
        hotkeys.isRecording = true
        #expect(throws: BindFailure.usedBy("k.b")) { try hotkeys.bind("k.a", to: HotkeyBinding(third)) }
        #expect(hotkeys.isRecording && registrar.handlers.isEmpty)                                    // 没过检查，继续录
        #expect(throws: BindFailure.rejected(.occupied)) { try hotkeys.bind("k.a", to: HotkeyBinding(second)) }
        #expect(!hotkeys.isRecording && hotkeys.state(of: "k.a") == .active && hotkeys.bindings["k.a"]?.combo == first)
    }

    @Test func 批量互换与依次让位_预览与结果一致() {
        let bench = Bench(plugin: "k", Keyed.self)
        let hotkeys = bench.startHotkeys(registrar, bindings: ["k.a": HotkeyBinding(first), "k.b": HotkeyBinding(second)])
        let swap: [ActionID: HotkeyBinding?] = ["k.a": HotkeyBinding(second), "k.b": HotkeyBinding(first)]
        #expect(hotkeys.preview(swap).isEmpty && hotkeys.apply(swap).isEmpty)
        #expect(hotkeys.bindings["k.a"]?.combo == second && hotkeys.bindings["k.b"]?.combo == first && registrar.handlers.count == 2)
        let chain: [ActionID: HotkeyBinding?] = ["k.a": nil, "k.b": HotkeyBinding(second), "k.talk": HotkeyBinding(first)]
        #expect(hotkeys.preview(chain).isEmpty && hotkeys.apply(chain).isEmpty)
        #expect(hotkeys.state(of: "k.a") == .unbound && Set(registrar.handlers.keys) == [first, second])
        // 甲要的键乙没让出来（乙的新键不合规）：两项都留原值，预览就能看出来。
        let stuck: [ActionID: HotkeyBinding?] = ["k.talk": HotkeyBinding(second), "k.b": HotkeyBinding(KeyCombo(0, .shift))]
        #expect(hotkeys.preview(stuck) == ["k.talk": .usedBy("k.b"), "k.b": .notAllowed])
        #expect(hotkeys.apply(stuck) == hotkeys.preview(stuck) && Set(registrar.handlers.keys) == [first, second])
    }

    @Test func 批量中一项被系统拒绝_占了它原键的那项一并退回() {
        let bench = Bench(plugin: "k", Keyed.self)
        let hotkeys = bench.startHotkeys(registrar, bindings: ["k.a": HotkeyBinding(first), "k.b": HotkeyBinding(second)])
        var saves = 0; hotkeys.persist = { _ in saves += 1 }
        registrar.occupied = [third]
        let failed = hotkeys.apply(["k.a": HotkeyBinding(second), "k.b": HotkeyBinding(third)])
        #expect(failed == ["k.b": .rejected(.occupied), "k.a": .usedBy("k.b")] && saves == 1)
        #expect(hotkeys.bindings["k.a"]?.combo == first && hotkeys.bindings["k.b"]?.combo == second)
        #expect(hotkeys.state(of: "k.a") == .active && hotkeys.state(of: "k.b") == .active && registrar.handlers.count == 2)
    }
}

/// 需要别的组件提供能力的动作，加上提供它的组件，对应「截图翻译」与 OCR。
final class Combined: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "combined", title: "组合", enabledByDefault: true, actions: [
        ActionDescriptor(id: "combined.shot", title: "截图翻译", requires: ["ocr.text"]),
        ActionDescriptor(id: "combined.text", title: "文字翻译"),
        ActionDescriptor(id: "combined.hold", title: "只能按住", triggers: [.hold], controls: [.finish], suggestedKey: KeyCombo(9, [.control, .command])),
        ActionDescriptor(id: "combined.menu", title: "只有菜单", entries: [.menu], suggestedKey: KeyCombo(8, [.control, .command])),
        .fixedKey("combined.fixed", "界面里的按键", in: .selection, KeyCombo(40, .command)),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func control(_ control: SessionControl, session: InvocationID) { runner.control(control) }
    func shutdown() async throws(ActionError) {}
}
final class Provider: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "ocr", title: "OCR", enabledByDefault: true, actions: [], provides: ["ocr.text"])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 与上面同一个套件：它们共用脚本，不能同时跑。
extension 快捷键 {
    /// 一直运行到收到「结束」或被取消，像收音。
    func listen(_ script: Script) -> () -> Int {
        var runs = 0
        script.perform = { call, _ throws(ActionError) in
            runs += 1
            call.report(SessionStatus("正在听"))
            while script.controls.isEmpty { if Task.isCancelled { throw .cancelled }; await Task.yield() }
            return .empty
        }
        return { runs }
    }

    @Test func 缺少能力时只释放组合动作的键_恢复时只试一次() async throws {
        let bench = Bench(plugin: "t", Combined.self, Provider.self)
        let hotkeys = bench.startHotkeys(registrar, bindings: ["combined.shot": HotkeyBinding(first), "combined.text": HotkeyBinding(second)])
        try await bench.runtime.disable(["ocr"])
        #expect(Set(registrar.handlers.keys) == [second] && hotkeys.state(of: "combined.shot") == .suspended(.missing("ocr.text")))
        #expect(hotkeys.shortcut(for: "combined.shot") == nil && hotkeys.bindings["combined.shot"]?.combo == first)
        registrar.occupied = [first]
        let before = registrar.attempts
        try bench.runtime.enable(["ocr"])
        bench.router.changes.send(); bench.router.changes.send()
        #expect(registrar.attempts == before + 1 && hotkeys.state(of: "combined.shot") == .conflicted(.occupied) && hotkeys.state(of: "combined.text") == .active)
        #expect(throws: BindFailure.rejected(.occupied)) { try hotkeys.bind("combined.shot", to: HotkeyBinding(first)) }   // 重试没成，不能当成功
        registrar.occupied = []
        try hotkeys.bind("combined.shot", to: HotkeyBinding(first))
        #expect(hotkeys.state(of: "combined.shot") == .active)
    }

    @Test func 保存过的组合后来成了系统热键_不去抢() {
        let bench = Bench(plugin: "k", Keyed.self)
        registrar.reserved = [first]
        let hotkeys = bench.startHotkeys(registrar, bindings: ["k.a": HotkeyBinding(first), "k.b": HotkeyBinding(second)])
        #expect(hotkeys.state(of: "k.a") == .conflicted(.reserved) && Set(registrar.handlers.keys) == [second] && hotkeys.bindings["k.a"] != nil)
    }

    @Test func 新键注册成功之前不放旧键() throws {
        let bench = Bench(plugin: "k", Keyed.self), hotkeys = bench.startHotkeys(registrar, bindings: ["k.a": HotkeyBinding(first)])
        registrar.resetFewest(); try hotkeys.bind("k.a", to: HotkeyBinding(second))
        #expect(registrar.fewest == 1 && Set(registrar.handlers.keys) == [second])                    // 中途放开的话，别的程序会趁机占走
        registrar.occupied = [third]
        registrar.resetFewest(); #expect(throws: BindFailure.self) { try hotkeys.bind("k.a", to: HotkeyBinding(third)) }
        #expect(registrar.fewest == 1 && Set(registrar.handlers.keys) == [second])
    }

    @Test func 固定键优先_触发方式不符不能绑() throws {
        let bench = Bench(plugin: "t", Combined.self), hotkeys = bench.startHotkeys(registrar)
        #expect(throws: BindFailure.fixedKey("combined.fixed")) { try hotkeys.bind("combined.text", to: HotkeyBinding(KeyCombo(40, .command))) }
        #expect(throws: BindFailure.notAllowed) { try hotkeys.bind("combined.fixed", to: HotkeyBinding(first)) }
        #expect(throws: BindFailure.notAllowed) { try hotkeys.bind("combined.menu", to: HotkeyBinding(first)) }
        #expect(throws: BindFailure.notAllowed) { try hotkeys.bind("combined.hold", to: HotkeyBinding(first)) }
        for code: UInt16 in [0, 36, 49, 53, 125] {                                          // 字母、回车、空格、Esc、方向键
            #expect(throws: BindFailure.notAllowed) { try hotkeys.bind("combined.text", to: HotkeyBinding(KeyCombo(code))) }
        }
        try hotkeys.bind("combined.text", to: HotkeyBinding(KeyCombo(79)))                  // F18 单独可用
        try hotkeys.restoreSuggested("combined.hold")
        #expect(hotkeys.bindings["combined.hold"]?.hold == true && hotkeys.suggested(for: "combined.menu") == nil)
    }

    @Test func 短按只执行一次_松开不影响它() async {
        let bench = Bench(plugin: "k", Keyed.self), hotkeys = bench.startHotkeys(registrar, bindings: ["k.talk": HotkeyBinding(first)])
        let runs = listen(Keyed.script)
        registrar.press(first); registrar.release(first)
        #expect(await eventually { bench.router.sessions.first?.status != nil } && runs() == 1)
        #expect(Keyed.script.controls.isEmpty && bench.events.observerCount == 0)           // 不是按住模式，不必听锁屏
        bench.router.control(.finish, session: bench.router.sessions[0].id)
        #expect(await eventually { bench.router.sessions.isEmpty })
        _ = hotkeys
    }

    @Test(arguments: ["改绑", "清除", "停用", "锁屏", "休眠", "开始录入", "丢了松开"]) func 按住期间_都取消而不提交(_ event: String) async throws {
        let bench = Bench(plugin: "k", Keyed.self), hotkeys = bench.startHotkeys(registrar, bindings: ["k.talk": HotkeyBinding(first, hold: true)])
        let runs = listen(Keyed.script)
        #expect(bench.events.observerCount == 0)
        registrar.press(first)
        #expect(await eventually { bench.router.sessions.first?.status != nil } && bench.events.observerCount == 1)
        switch event {
        case "改绑": try hotkeys.bind("k.talk", to: HotkeyBinding(second, hold: true))
        case "清除": hotkeys.clear("k.talk")
        case "停用": try await bench.runtime.disable(["k"])
        case "锁屏": bench.events.send(.locked)
        case "休眠": bench.events.send(.willSleep)
        case "开始录入": hotkeys.isRecording = true
        default: registrar.press(first)                                                     // 又按下一次，中间没收到松开
        }
        #expect(await eventually { bench.router.sessions.isEmpty } && Keyed.script.controls.isEmpty && runs() == 1)
        #expect(bench.events.observerCount == 0)
        registrar.release(first)                                                            // 迟到的松开
        #expect(Keyed.script.controls.isEmpty && bench.router.sessions.isEmpty)
        if event == "丢了松开" { registrar.press(first); #expect(await eventually { runs() == 2 }); registrar.release(first); #expect(await eventually { Keyed.script.controls == [.finish] }) }
    }

    @Test func 别的动作出错或结束_不影响按着的会话() async {
        let bench = Bench(plugin: "k", Keyed.self), hotkeys = bench.startHotkeys(registrar, bindings: ["k.talk": HotkeyBinding(first, hold: true), "k.a": HotkeyBinding(second)])
        _ = listen(Keyed.script)
        registrar.press(first)
        #expect(await eventually { bench.router.sessions.first?.status != nil })
        let id = bench.router.sessions[0].id
        bench.router.control(.finish, session: InvocationID())                              // 旧会话的停止
        #expect(bench.router.sessions.map(\.id) == [id] && hotkeys.state(of: "k.talk") == .active)
        registrar.release(first)
        #expect(await eventually { bench.router.sessions.isEmpty } && Keyed.script.controls == [.finish])
    }

    @Test func 没变化时不惊动界面_改动只存一次() throws {
        let bench = Bench(plugin: "k", Keyed.self), hotkeys = bench.startHotkeys(registrar, bindings: ["k.a": HotkeyBinding(first)])
        var notified = 0, saved: [[ActionID: HotkeyBinding]] = []
        hotkeys.persist = { saved.append($0) }
        let token = hotkeys.changes.observe { notified += 1 }
        for _ in 0..<5 { bench.router.changes.send() }
        #expect(notified == 0 && saved.isEmpty)
        try hotkeys.bind("k.a", to: HotkeyBinding(second))
        #expect(saved == [["k.a": HotkeyBinding(second)]] && notified > 0)
        #expect(throws: BindFailure.self) { try hotkeys.bind("k.a", to: HotkeyBinding(KeyCombo(0))) }
        #expect(saved.count == 1)
        token.cancel()
    }

    @Test func 绑定按动作编号保存_编号写法不变() throws {
        let saved: [ActionID: HotkeyBinding] = ["k.a": HotkeyBinding(first, hold: true)]
        let text = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        #expect(text.contains("\"k.a\":{") && text.contains("\"keyCode\":1"))               // 写成数组或换了字段名，旧偏好就读不出来
        #expect(try JSONDecoder().decode([ActionID: HotkeyBinding].self, from: Data(text.utf8)) == saved)
    }
}
