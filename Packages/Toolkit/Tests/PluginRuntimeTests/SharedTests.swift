import Contracts
import PluginRuntime
import Testing
import ToolkitTestSupport

/// 插件公共部分：翻译的面板、录制的「暂停或继续」与「停止」。
private final class Common: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "p.common", title: "公共部分", enabledByDefault: true, actions: [
        ActionDescriptor(id: "common.open", title: "打开面板"),
        ActionDescriptor(id: "common.pause", title: "暂停或继续", role: .control(.pause)),
        ActionDescriptor(id: "common.stop", title: "停止", role: .control(.finish)),
    ], isShared: true)
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    var unsaved: [UnsavedItem] { runner.unsaved }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
private final class Video: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "p.video", title: "录屏", enabledByDefault: false, actions: [
        ActionDescriptor(id: "video.record", title: "录屏", controls: [.pause, .resume, .finish]),
        ActionDescriptor(id: "video.pause", title: "只管暂停", role: .control(.pause)),
        ActionDescriptor(id: "video.peek", title: "看一眼"),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func control(_ control: SessionControl, session: InvocationID) { runner.control(control) }
    var unsaved: [UnsavedItem] { runner.unsaved }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
private final class Motion: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "p.motion", title: "动图", enabledByDefault: false, actions: [
        ActionDescriptor(id: "motion.record", title: "录动图", controls: [.pause, .finish]),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func control(_ control: SessionControl, session: InvocationID) { runner.control(control) }
    var unsaved: [UnsavedItem] { runner.unsaved }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
/// 别的插件里也有会话。
private final class Dictation: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "q.speech", title: "听写", enabledByDefault: true, actions: [
        ActionDescriptor(id: "speech.go", title: "听写", controls: [.pause, .resume, .finish]),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func control(_ control: SessionControl, session: InvocationID) { runner.control(control) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}

@MainActor @Suite(.serialized) struct 插件公共部分 {
    static let plugins = [PluginManifest(id: "p", title: "录制", components: [Common.manifest, Video.manifest, Motion.manifest]),
                          PluginManifest(id: "q", title: "语音", components: [Dictation.manifest])]
    let bench: Bench, gate = Gate()
    init() {
        Common.script = Script(); Video.script = Script(); Motion.script = Script(); Dictation.script = Script()
        bench = Self.make()
    }
    static func make(_ switches: SwitchBook = SwitchBook(), grace: Duration = .milliseconds(200)) -> Bench {
        Bench(plugins, types: [Common.self, Video.self, Motion.self, Dictation.self], switches: switches, grace: grace)
    }
    var runtime: PluginRuntime { bench.runtime }
    func item(_ title: String) -> UnsavedItem { UnsavedItem(id: ContentSource().current, title: title) { () throws(ActionError) in } }
    /// 公共部分活着，手里占着一样东西，收尾时才放。
    func openCommon() async throws {
        var hold: Hold?
        Common.script.perform = { [bench] _, owner in hold = bench.ledger.hold(label: "面板", for: owner); return .empty }
        Common.script.shutdown = { hold?.release() }
        try await bench.run("common.open")
        #expect(runtime.state(of: "p.common") == .live && bench.ledger.entries(of: "p.common").count == 1)
    }
    var isCommonGone: Bool { bench.instance(Common.self) == nil && runtime.state(of: "p.common") == .off && bench.ledger.entries(of: "p.common").isEmpty }

    // MARK: 开关

    @Test func 同插件任一普通组件开着就可用_开关里不记它() async throws {
        #expect(runtime.admission(of: "p.common") == .disabled("p.common") && !runtime.isOn("p.common"))
        await #expect(throws: ActionError.disabled("p.common")) { try await bench.run("common.open") }
        try runtime.enable(["p.common"])                                    // 没有开关，开不了
        #expect(runtime.admission(of: "p.common") != nil)
        for id in ["p.video", "p.motion"] as [ComponentID] {
            try runtime.enable([id])
            #expect(runtime.admission(of: "p.common") == nil && runtime.isOn("p.common") && runtime.state(of: "p.common") == .idle)
            try await runtime.disable([id])
            #expect(runtime.admission(of: "p.common") == .disabled("p.common"))
        }
        try runtime.enable(["p.video"]); try await runtime.disable(plugin: "p")
        #expect(try runtime.enable(plugin: "p") && runtime.switches.enabled == ["p.video", "q.speech"])
        #expect(!runtime.switches.known.contains("p.common") && Common.script.created == 0)
    }

    @Test func 首次打开不算它_唯一的普通组件直接开() throws {
        #expect(try !runtime.enable(plugin: "p"))                           // 两个普通组件默认都关：先勾选
        let bench = Bench([PluginManifest(id: "p", title: "p", components: [Common.manifest, Video.manifest])], types: [Common.self, Video.self])
        #expect(bench.runtime.switches.enabled.isEmpty)                     // 它自己写着默认开，也不记
        #expect(try bench.runtime.enable(plugin: "p") && bench.runtime.switches.enabled == ["p.video"])
    }

    @Test func 原来是普通组件的_改成公共部分后旧开关不再算数() async throws {
        var old = Common.manifest; old.isShared = false
        let before = Bench([PluginManifest(id: "p", title: "p", components: [old, Video.manifest])], types: [Common.self, Video.self])
        #expect(before.runtime.switches.enabled == ["p.common"])
        let after = Self.make(before.runtime.switches)
        #expect(after.runtime.switches.enabled == ["q.speech"] && after.runtime.admission(of: "p.common") != nil)
    }

    // MARK: 跟着停

    enum Way: CaseIterable { case component, plugin, quit }
    @Test(arguments: Way.allCases) func 最后一个普通组件关掉时一起停干净(_ way: Way) async throws {
        try runtime.enable(["p.video"])
        try await openCommon()
        Common.script.unsaved = [item("译文")]
        var asked: [String] = []
        runtime.askUnsaved = { items in asked += items.map(\.item.title); return Dictionary(uniqueKeysWithValues: items.map { ($0.item.id, .discard) }) }
        switch way {
        case .component: try await runtime.disable(["p.video"])
        case .plugin: try await runtime.disable(plugin: "p")
        case .quit: try await runtime.prepareToQuit()
        }
        #expect(asked == ["译文"] && bench.instance(Common.self) == nil && bench.ledger.entries().isEmpty)
        #expect(way == .quit || isCommonGone)
        await #expect(throws: ActionError.disabled("p.common")) { try await bench.run("common.open") }
    }

    @Test func 还有普通组件开着就不停() async throws {
        try runtime.enable(["p.video", "p.motion"])
        try await openCommon()
        try await runtime.disable(["p.video"])
        #expect(runtime.state(of: "p.common") == .live)
        await #expect(throws: ActionError.notAccepted) { try await runtime.disable(["p.common"]) }   // 关不掉就不报成功
        try await runtime.disable(["p.motion"])
        #expect(isCommonGone && Common.script.created == 1)
    }

    @Test func 取消询问则全部保持原状() async throws {
        try runtime.enable(["p.video"])
        try await openCommon()
        Common.script.unsaved = [item("译文")]
        bench.answer(nil)
        await #expect(throws: ActionError.cancelled) { try await runtime.disable(["p.video"]) }
        #expect(runtime.state(of: "p.common") == .live && runtime.switches.enabled.contains("p.video"))
    }

    @Test func 询问期间又开了一个普通组件_按剩下的重算() async throws {
        try runtime.enable(["p.video"])
        try await openCommon()
        Common.script.unsaved = [item("译文")]
        runtime.askUnsaved = { [runtime] items in
            try? runtime.enable(["p.motion"])
            return Dictionary(uniqueKeysWithValues: items.map { ($0.item.id, .discard) })
        }
        try await runtime.disable(["p.video"])
        #expect(runtime.state(of: "p.common") == .live && Common.script.unsaved.count == 1 && runtime.state(of: "p.video") == .off)
        bench.answer(.discard)
        try await runtime.prepareToQuit()                                   // 没有留下「正在停用」的记号
    }

    /// 两个普通组件各自在关：先关完的那个还不是最后一个，后关完的才是。
    @Test func 两边同时关_后关完的那边带上它并问到它的未保存项() async throws {
        try runtime.enable(["p.video", "p.motion"])
        try await bench.run("video.peek"); try await openCommon()
        Video.script.unsaved = [item("录屏")]; Common.script.unsaved = [item("译文")]
        var asked: [[String]] = []
        runtime.askUnsaved = { [gate] items in
            asked.append(items.map(\.item.title))
            if asked.count == 1 { await gate.wait() }
            return Dictionary(uniqueKeysWithValues: items.map { ($0.item.id, .discard) })
        }
        let slow = Task { try await runtime.disable(["p.video"]) }
        #expect(await eventually { gate.arrivals == 1 })
        try await runtime.disable(["p.motion"])
        #expect(runtime.state(of: "p.common") == .live)
        gate.open(); try await slow.value
        #expect(asked == [["录屏"], ["译文"]] && isCommonGone)
    }

    @Test func 它没放干净时_同插件的组件都开不了_释放之后才行() async throws {
        try runtime.enable(["p.video"])
        try await bench.run("common.open")
        var fails = true
        Common.script.shutdown = { () throws(ActionError) in if fails { throw .failed(.internalError, "关不掉") } }
        await #expect(throws: ActionError.failed(.release, "关不掉")) { try await runtime.disable(plugin: "p") }
        #expect(runtime.state(of: "p.common") == .releaseFailed("关不掉") && runtime.state(of: "p.video") == .off)
        for id in ["p.video", "p.motion"] as [ComponentID] { #expect(throws: ActionError.busy("p.common", nil)) { try runtime.enable([id]) } }
        #expect(throws: ActionError.busy("p.common", nil)) { try runtime.enable(plugin: "p") }
        try await runtime.disable(["q.speech"]); try runtime.enable(["q.speech"])   // 别的插件不受影响
        fails = false
        try await runtime.release("p.common")
        try runtime.enable(["p.motion"])
        #expect(runtime.admission(of: "p.common") == nil && runtime.switches.enabled == ["p.motion", "q.speech"])
    }

    // MARK: 只停实例

    @Test(arguments: ["p.common", "p.video"] as [ComponentID]) func 只停实例_不动开关_下次调用重建(_ id: ComponentID) async throws {
        try runtime.enable(["p.video"])
        let script = id == "p.common" ? Common.script : Video.script, action: ActionID = id == "p.common" ? "common.open" : "video.peek"
        var hold: Hold?, saved: SwitchBook?
        script.perform = { [bench] _, owner in hold = bench.ledger.hold(label: "占用", for: owner); return .empty }
        script.shutdown = { hold?.release() }
        try await bench.run(action)
        let before = runtime.switches
        runtime.persist = { saved = $0 }
        try await runtime.stop([id])
        #expect(runtime.switches == before && (saved ?? before) == before && runtime.state(of: id) == .idle)
        #expect(runtime.liveInstance(of: id) == nil && bench.ledger.entries().isEmpty && script.created == 1)
        try await bench.run(action)
        #expect(script.created == 2)
        try await runtime.stop(["p.motion"])                                // 没有实例的什么也不做
    }

    @Test func 停实例先等在途调用_期间不能再停或退出_未保存的照样问() async throws {
        let bench = Self.make(grace: .seconds(10)), runtime = bench.runtime
        try runtime.enable(["p.video"])
        Video.script.perform = { [gate] _, _ in await gate.wait(); return .empty }
        let call = try bench.router.start(Invocation(action: "video.peek", source: .menu))
        #expect(await eventually { gate.arrivals == 1 })
        let stop = Task { try await runtime.stop(["p.video"]) }
        #expect(await eventually { runtime.state(of: "p.video") == .stopping })
        #expect(runtime.admission(of: "p.common") == nil)                   // 开关还开着
        await #expect(throws: ActionError.busy("p.video", nil)) { try await runtime.stop(["p.video"]) }
        await #expect(throws: ActionError.busy("p.video", nil)) { try await runtime.disable(["p.video"]) }
        await #expect(throws: ActionError.busy("p.video", nil)) { try await runtime.prepareToQuit() }
        gate.open(); try await stop.value
        #expect(await call.value == .failure(.disabled("p.video")) && runtime.state(of: "p.video") == .idle)

        Video.script.perform = { _, _ in .empty }
        try await bench.run("video.peek")
        Video.script.unsaved = [item("录屏")]
        bench.answer(nil)
        await #expect(throws: ActionError.cancelled) { try await runtime.stop(["p.video"]) }
        #expect(runtime.state(of: "p.video") == .live)
    }

    /// 公共部分正被单独停着时，再关掉最后一个普通组件会牵连它：同一实例不能有两次收尾。
    @Test func 正在单独停它时_关最后一个普通组件要等() async throws {
        let bench = Self.make(grace: .seconds(10)), runtime = bench.runtime
        try runtime.enable(["p.video"])
        try await bench.run("common.open")
        var shutdowns = 0
        Common.script.shutdown = { [gate] in shutdowns += 1; await gate.wait() }
        let stop = Task { try await runtime.stop(["p.common"]) }
        #expect(await eventually { gate.arrivals == 1 })
        await #expect(throws: ActionError.busy("p.common", nil)) { try await runtime.disable(["p.video"]) }
        #expect(runtime.switches.enabled.contains("p.video"))
        gate.open(); try await stop.value
        try await runtime.disable(["p.video"])
        #expect(shutdowns == 1 && runtime.state(of: "p.common") == .off)
    }

    @Test func 停实例没放干净_关掉组件会再试一次() async throws {
        try runtime.enable(["p.video"])
        try await bench.run("video.peek")
        var fails = true
        Video.script.shutdown = { () throws(ActionError) in if fails { throw .failed(.internalError, "关不掉") } }
        await #expect(throws: ActionError.failed(.release, "关不掉")) { try await runtime.stop(["p.video"]) }
        #expect(runtime.state(of: "p.video") == .releaseFailed("关不掉") && runtime.isOn("p.video"))
        await #expect(throws: ActionError.disabled("p.video")) { try await bench.run("video.peek") }
        fails = false
        try await runtime.disable(["p.video"])
        #expect(runtime.state(of: "p.video") == .off && Video.script.created == 1)
    }

    // MARK: 控制

    @Test func 控制动作作用于同插件最近的会话_已暂停时改发继续() async throws {
        try runtime.enable(["p.video", "p.motion"])
        #expect(bench.router.availability(of: "common.pause", from: .menu) == .stale)
        var reports: [ActionID: @MainActor @Sendable (SessionStatus) -> Void] = [:]
        func record(_ script: Script) { script.perform = { [gate] call, _ in reports[call.action] = call.report; call.report(SessionStatus("录制中")); await gate.wait(); return .empty } }
        [Video.script, Motion.script, Dictation.script].forEach(record)
        let video = try bench.router.start(Invocation(action: "video.record", source: .menu))
        _ = try bench.router.start(Invocation(action: "speech.go", source: .menu))
        #expect(await eventually { reports.count == 2 })

        try await bench.run("common.pause")                                 // 更晚的那个会话在别的插件里
        reports["video.record"]?(SessionStatus("已暂停", paused: true))
        try await bench.run("common.pause")
        reports["video.record"]?(SessionStatus("录制中"))
        try await bench.run("common.pause")
        #expect(Video.script.controls == [.pause, .resume, .pause] && Dictation.script.controls.isEmpty && Common.script.created == 0)
        reports["video.record"]?(SessionStatus("已暂停", paused: true))
        try await bench.run("video.pause")                                  // 普通组件自己的「暂停」照原样送
        #expect(Video.script.controls.last == .pause)

        let motion = try bench.router.start(Invocation(action: "motion.record", source: .menu))
        #expect(await eventually { reports["motion.record"] != nil })
        reports["motion.record"]?(SessionStatus("已暂停", paused: true))
        #expect(bench.router.availability(of: "common.pause", from: .menu) == .stale)   // 最近的这个不支持继续
        try await bench.run("common.stop")
        #expect(Motion.script.controls == [.finish] && !Video.script.controls.contains(.finish))
        gate.open()
        _ = await video.value; _ = await motion.value
        #expect(await eventually { bench.router.sessions.isEmpty })
        #expect(bench.router.availability(of: "common.stop", from: .menu) == .stale)
    }
}
