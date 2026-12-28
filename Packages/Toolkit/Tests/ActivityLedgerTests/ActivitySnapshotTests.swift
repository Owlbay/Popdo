import ActivityLedger
import Contracts
import Testing
import ToolkitTestSupport

/// 四个组件，覆盖画板 BaseRunning 上的每种行。
enum Sample {
    static let record = ActionDescriptor(id: "rec.start", title: "录屏", symbol: "record.circle", controls: [.reveal, .pause, .resume, .finish], effects: [.startsLiveCapture])
    static let read = ActionDescriptor(id: "ocr.read", title: "OCR", symbol: "text.viewfinder", controls: [.reveal])
    static let export = ActionDescriptor(id: "ocr.export", title: "导出", controls: [.pause, .resume])
    static let quiet = ActionDescriptor(id: "ocr.quiet", title: "复制")
    static let catalog = Catalog(host: FakeHostComponent.manifest, plugins: [
        PluginManifest(id: "rec", title: "录制", symbol: "record", order: 1, components: [
            ComponentManifest(id: "rec.video", title: "视频", enabledByDefault: true, actions: [record]),
            ComponentManifest(id: "rec.common", title: "公共", enabledByDefault: true, actions: [], isShared: true),
        ]),
        PluginManifest(id: "ocr", title: "OCR", symbol: "text", order: 2, components: [
            ComponentManifest(id: "ocr.vision", title: "OCR", enabledByDefault: true, actions: [read, export, quiet], symbol: "own"),
        ]),
        PluginManifest(id: "clip", title: "剪贴板", symbol: "clipboard", order: 3, components: [
            ComponentManifest(id: "clip.history", title: "历史", enabledByDefault: true, actions: [
                ActionDescriptor(id: "clip.pause", title: "暂停记录"), ActionDescriptor(id: "clip.resume", title: "继续记录"),
            ]),
        ]),
        PluginManifest(id: "win", title: "窗口", symbol: "grid", order: 4, components: [
            ComponentManifest(id: "win.snap", title: "窗口布局", enabledByDefault: true, actions: [
                ActionDescriptor(id: "win.toggle", title: "拖动吸附", isToggle: true),
                ActionDescriptor(id: "win.stop", title: "停止扫描", entries: [.menu, .settings], entryTitles: [.settings: "停止"]),
                ActionDescriptor(id: "win.key", title: "只有按键", entries: [.hotkey]),
                ActionDescriptor(id: "win.show", title: "显示隐藏的贴图", entryTitles: [.settings: "显示"]),
                ActionDescriptor(id: "win.closeAll", title: "全部关闭…"),
            ]),
        ]),
    ])
    static func session(_ action: ActionDescriptor, _ component: ComponentID, _ status: SessionStatus? = nil, finishing: Bool = false) -> Session {
        var session = Session(id: InvocationID(), action: action, component: component)
        session.status = status; session.isFinishing = finishing
        return session
    }
    static func rows(sessions: [Session] = [], unreleased: [ComponentID: Unreleased] = [:], activities: [(component: ComponentID, activity: Activity)] = [],
                     holdings: [Holding] = [], unsaved: [(component: ComponentID, item: UnsavedItem)] = [], finish: [ActionID: String] = [:]) -> [ActivityRow] {
        ActivitySnapshot.rows(sessions: sessions, unreleased: unreleased, activities: activities, holdings: holdings, unsaved: unsaved,
                              catalog: catalog, finishTitles: finish) { "因为\($0)" }
    }
}
extension ActivityRow { var titles: [String] { buttons.map(\.title) } }

@Suite struct 正在运行的行 {
    private func only(_ session: Session, finish: [ActionID: String] = [:]) throws -> ActivityRow { try #require(Sample.rows(sessions: [session], finish: finish).first) }
    private func only(_ activity: Activity, of id: ComponentID = "win.snap") throws -> ActivityRow { try #require(Sample.rows(activities: [(id, activity)]).first) }

    @Test func 什么都没有就没有行() { #expect(Sample.rows().isEmpty) }

    @Test func 照画板分三组() {
        let draft = UnsavedItem(id: ContentSource().current, title: "登录报错.png", save: {})
        let rows = Sample.rows(
            sessions: [Sample.session(Sample.record, "rec.video", SessionStatus("02:14")), Sample.session(Sample.quiet, "ocr.vision", SessionStatus("无控制项"))],
            activities: [("clip.history", Activity(id: "watch", title: "记录剪贴板", symbol: "clipboard", detail: "复制时", state: .listening, control: "clip.pause")),
                         ("ocr.vision", Activity(id: "long", title: "OCR", symbol: "text", detail: "3 / 8 段", fraction: 0.4, state: .running)),
                         ("win.snap", Activity(id: "snap", title: "拖动吸附", symbol: "grid", detail: "拖窗口时", state: .listening, control: "win.toggle"))],
            holdings: [Holding(title: "3 张贴图", symbol: "pin", count: 3, action: "win.show", detail: "1 张隐藏", more: ["win.closeAll"])],
            unsaved: [("ocr.vision", draft)])
        #expect(rows.map(\.group) == [.running, .running, .standing, .standing, .kept, .kept])
        #expect(rows.map(\.title) == ["录屏", "OCR", "记录剪贴板", "拖动吸附", "3 张贴图", "登录报错.png"])
        #expect(rows.map(\.detail) == ["02:14", "3 / 8 段", "复制时", "拖窗口时", "1 张隐藏", "没有保存"])
        #expect(rows.map(\.titles) == [["停止"], [], ["暂停"], ["关闭"], ["显示", "全部关闭…"], ["打开"]])
        #expect(rows.map(\.mark) == [.recording, .spinner, .none, .none, .none, .none])
        #expect(rows[5].symbol == "own" && rows[5].buttons[0].button == .open("ocr.vision", draft.id))
        #expect(Set(rows.map(\.id)).count == rows.count)
    }

    @Test func 会话按能做什么给按钮() throws {
        var session = Sample.session(Sample.record, "rec.video")
        var row = try only(session)
        #expect(row.detail == "尚未开始" && row.mark == .none && row.buttons.map(\.button) == [.cancel(session.id)])
        let clock = SessionClock(elapsed: .seconds(134), runningSince: .now), stopped = SessionClock(elapsed: .seconds(134))
        session.status = SessionStatus("", clock: clock)
        row = try only(session)
        #expect(row.detail == nil && row.clock == clock && row.mark == .recording && row.buttons.map(\.button) == [.control(.finish, session.id)])
        session.status = SessionStatus("", paused: true, clock: stopped)
        row = try only(session, finish: ["rec.start": "完成"])
        #expect(row.detail == "已暂停" && row.clock == stopped && row.mark == .none && row.titles == ["完成"])
        // 组件自己停下只报停住的时钟，也是收尾；又走起来（重新录）就恢复原样。
        session.status = SessionStatus("正在生成视频", clock: stopped)
        row = try only(session)
        #expect(row.detail == "正在收尾" && row.clock == nil && row.mark == .spinner && row.buttons.isEmpty)
        session.status = SessionStatus("", clock: clock)
        #expect(try only(session).mark == .recording && only(session).titles == ["停止"])
        session.isFinishing = true
        row = try only(session)
        #expect(row.detail == "正在收尾" && row.clock == nil && row.mark == .spinner && row.buttons.isEmpty)

        // 能暂停但没有「停止」的，还要有办法不要它了。
        #expect(try only(Sample.session(Sample.export, "ocr.vision", SessionStatus("2 / 9"))).titles == ["暂停", "取消"])
        #expect(try only(Sample.session(Sample.export, "ocr.vision", SessionStatus("2 / 9", paused: true))).detail == "2 / 9，已暂停")
        #expect(try only(Sample.session(Sample.export, "ocr.vision", SessionStatus("2 / 9", paused: true))).titles == ["继续", "取消"])
        #expect(try only(Sample.session(Sample.read, "ocr.vision", SessionStatus("3 / 8 段"))).titles == ["取消"])
    }

    @Test func 后台的事按状态分组并说明原因() throws {
        func activity(_ state: Activity.State, _ control: ActionID? = nil) -> Activity { Activity(id: "a", title: "扫描", symbol: "folder", detail: "3 项", state: state, control: control) }
        var row = try only(activity(.deferred(.recording)))
        #expect(row.group == .running && row.detail == "因为recording" && row.mark == .none && row.buttons.isEmpty)
        row = try only(activity(.attention("读不出来"), "win.stop"))
        #expect(row.group == .running && row.detail == "读不出来" && row.mark == .warning)
        #expect(row.buttons == [.init("停止", .action("win.stop", from: .settings))])
        #expect(try only(activity(.running, "clip.pause"), of: "clip.history").buttons == [.init("暂停记录", .action("clip.pause", from: .menu))])
        row = try only(activity(.paused, "clip.resume"), of: "clip.history")
        #expect(row.group == .standing && row.detail == "已暂停" && row.buttons == [.init("继续", symbol: "play.fill", .action("clip.resume", from: .menu))])
        // 组件给设置起了名字的，用它的。
        #expect(try only(activity(.listening, "win.stop")).buttons == [.init("停止", .action("win.stop", from: .settings))])
    }

    @Test func 一直开着又没有可用控制的_给关闭() throws {
        func listening(_ control: ActionID?) -> Activity { Activity(id: "a", title: "监听", symbol: "", state: .listening, control: control) }
        for control in [nil, "win.key", "没有这个"] as [ActionID?] {
            #expect(try only(listening(control)).buttons == [.init("关闭", .closeComponent("win.snap"))])
        }
        #expect(try only(listening(nil), of: "rec.common").buttons.isEmpty)       // 公共部分没有自己的开关
    }

    @Test func 同一件事只列一次_保持项没有副文字时给数量() {
        let watch = Activity(id: "watch", title: "记录剪贴板", symbol: "clipboard", state: .listening, control: "clip.pause")
        let rows = Sample.rows(activities: [("clip.history", watch)], holdings: [
            Holding(title: "剪贴板历史", symbol: "clipboard", count: 0, action: "clip.pause", detail: "正在记录"),
            Holding(title: "显示隐藏的贴图", symbol: "eye", count: 2, action: "win.show"),
            Holding(title: "来路不明", symbol: "", count: 1, action: "没有这个"),
        ])
        #expect(rows.map(\.title) == ["记录剪贴板", "显示隐藏的贴图"])
        #expect(rows[1].detail == "2" && rows[1].owner == "win.snap")
    }

    @Test func 有汇总行的组件不再逐条列没保存的_没有汇总的照旧一条一行() {
        func draft(_ id: ComponentID, _ title: String) -> (component: ComponentID, item: UnsavedItem) { (id, UnsavedItem(id: ContentSource().current, title: title, save: {})) }
        let drafts = [draft("clip.history", "丙"), draft("ocr.vision", "甲"), draft("ocr.vision", "乙"), draft("win.snap", "贴图 1"), draft("win.snap", "贴图 2")]
        let pins = Holding(title: "2 张贴图", symbol: "pin", count: 0, action: "win.closeAll")
        #expect(Sample.rows(holdings: [pins], unsaved: drafts).map(\.title) == ["2 张贴图", "丙", "甲", "乙"])
        #expect(Sample.rows(unsaved: drafts).map(\.title) == ["丙", "甲", "乙", "贴图 1", "贴图 2"])
        // 汇总行没列出来（监听那一行已经说了）的不算有，否则没保存的就无处可见。
        let watch = Activity(id: "watch", title: "记录剪贴板", symbol: "clipboard", state: .listening, control: "clip.pause")
        #expect(Sample.rows(activities: [("clip.history", watch)], holdings: [Holding(title: "剪贴板历史", symbol: "", count: 0, action: "clip.pause")], unsaved: [drafts[0]])
            .map(\.title) == ["记录剪贴板", "丙"])
    }

    @Test func 没停干净的在最前_它的别的行都收起() {
        let rows = Sample.rows(
            sessions: [Sample.session(Sample.read, "ocr.vision", SessionStatus("在做")), Sample.session(Sample.record, "rec.video", SessionStatus("02:14"))],
            unreleased: ["rec.video": .stopping, "win.snap": .failed("麦克风没有释放")],
            activities: [("win.snap", Activity(id: "a", title: "监听", symbol: "", state: .listening))],
            holdings: [Holding(title: "贴图", symbol: "", count: 1, action: "win.show")],
            unsaved: [("win.snap", UnsavedItem(id: ContentSource().current, title: "图", save: {}))])
        #expect(rows.map(\.title) == ["窗口布局", "视频", "OCR"])
        #expect(rows.map(\.detail) == ["麦克风没有释放", "正在停止", "在做"])
        #expect(rows.map(\.mark) == [.warning, .spinner, .spinner])
        #expect(rows[0].buttons == [.init("重试", .retryRelease("win.snap"))] && rows[1].buttons.isEmpty)
    }

    @Test func 次序照目录_与字典次序无关() {
        let all: [ComponentID: Unreleased] = ["win.snap": .failed("a"), "ocr.vision": .failed("b"), "rec.video": .failed("c"), "clip.history": .failed("d")]
        for _ in 0..<20 { #expect(Sample.rows(unreleased: all).map(\.owner) == ["rec.video", "ocr.vision", "clip.history", "win.snap"]) }
    }
}

/// 一直在跑、停不停得干净由脚本决定。
final class Worker: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "w.work", title: "OCR", enabledByDefault: true, actions: [
        ActionDescriptor(id: "w.go", title: "识别", controls: [.finish]),
        ActionDescriptor(id: "w.recover", title: "恢复片段…", entries: [.menu, .settings]),
    ], data: [.init(kind: .recovery, title: "片段", recover: "w.recover")])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func control(_ control: SessionControl, session: InvocationID) { runner.control(control) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
final class Neighbor: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "w.pin", title: "贴图", enabledByDefault: true, actions: [ActionDescriptor(id: "w.pinIt", title: "钉住")])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}

/// 接在真实的路由、运行时与账本上。
@MainActor @Suite(.serialized) struct 占用者与停止 {
    let bench: Bench
    init() { Worker.script = Script(); Neighbor.script = Script(); bench = Bench(plugin: "w", Worker.self, Neighbor.self) }
    private var rows: [ActivityRow] {
        let catalog = bench.router.catalog
        var unreleased: [ComponentID: Unreleased] = [:]
        for id in catalog.components.map(\.id) {
            switch bench.runtime.state(of: id) {
            case .stopping: unreleased[id] = .stopping
            case .releaseFailed(let reason): unreleased[id] = .failed(reason)
            default: break
            }
        }
        return ActivitySnapshot.rows(sessions: bench.router.sessions, unreleased: unreleased, activities: bench.router.activities,
                                     holdings: bench.router.holdings, catalog: catalog) { "\($0)" }
    }
    private var occupants: Set<ComponentID> { ActivitySnapshot.occupants(in: bench.ledger.entries()) }

    @Test func 会话在跑时关组件_行消失_旧编号的控制不起作用() async throws {
        Worker.script.perform = { call, _ throws(ActionError) in
            call.report(SessionStatus("1 / 2"))
            do { try await Task.sleep(for: .seconds(60)) } catch { throw .cancelled }
            return .empty
        }
        let task = try bench.router.start(Invocation(action: "w.go", source: .menu))
        #expect(await eventually { rows.first?.detail == "1 / 2" })
        let old = try #require(rows.first)
        try await bench.runtime.disable(["w.work"])
        #expect(await task.value == .failure(.cancelled) && rows.isEmpty)
        try bench.runtime.enable(["w.work"])
        let next = try bench.router.start(Invocation(action: "w.go", source: .menu))
        #expect(await eventually { rows.first?.detail == "1 / 2" })
        guard case .control(let control, let id) = old.buttons.first?.button else { Issue.record("应当有「停止」"); return }
        bench.router.control(control, session: id); bench.router.cancel(id)
        #expect(Worker.script.controls.isEmpty && rows.map(\.id) != [old.id] && rows.count == 1)
        bench.router.cancel(try #require(bench.router.sessions.first).id)
        _ = await next.value
    }

    /// 从菜单发起：路由认得 `.settings` 是下一步（F04）的事，开没开启的检查各入口相同。
    @Test func 组件关着时恢复片段_直接发起被拒_照按钮先开启就成() async throws {
        func button() -> StorageRow.Button? {
            StorageSnapshot.rows(usage: ["w.work": [.recovery: 1]], enabled: bench.runtime.switches.enabled, catalog: bench.router.catalog).first?.button
        }
        #expect(button() == .action("w.recover"))
        try await bench.runtime.disable(["w.work"])
        guard case .enableThenAction(let component, let recover) = button() else { Issue.record("应当先开启"); return }
        await #expect(throws: ActionError.disabled("w.work")) { try await bench.run(recover) }
        try bench.runtime.enable([component])
        #expect(button() == .action(recover))
        try await bench.run(recover)
        #expect(Worker.script.created == 1)
    }

    @Test func 没停干净能定位并重试_期间不能另起一份() async throws {
        var stuck = true
        Worker.script.shutdown = { () throws(ActionError) in if stuck { throw .failed(.release, "麦克风没有释放") } }
        try await bench.run("w.go")
        await #expect(throws: ActionError.failed(.release, "麦克风没有释放")) { try await bench.runtime.disable(["w.work"]) }
        #expect(rows.map(\.owner) == ["w.work"] && rows[0].detail == "麦克风没有释放")
        #expect(rows[0].buttons.map(\.button) == [.retryRelease("w.work")])
        #expect(throws: ActionError.busy("w.work", nil)) { try bench.runtime.enable(["w.work"]) }
        await #expect(throws: ActionError.self) { try await bench.runtime.release("w.work") }
        #expect(rows.count == 1 && Worker.script.created == 1)
        stuck = false
        try await bench.runtime.release("w.work")
        #expect(rows.isEmpty)
        try bench.runtime.enable(["w.work"])
        try await bench.run("w.go")
        #expect(Worker.script.created == 2 && Neighbor.script.created == 0)       // 没用到的组件始终没有实例
    }

    @Test func 几方共用一份占用_逐个放手_最后一个放手才没有() async throws {
        var owners: [ComponentID: Owner] = [:]
        Worker.script.perform = { _, owner in owners["w.work"] = owner; return .empty }
        Neighbor.script.perform = { _, owner in owners["w.pin"] = owner; return .empty }
        try await bench.run("w.go"); try await bench.run("w.pinIt")
        let image = bench.ledger.hold(label: "图像", bytes: 100, for: try #require(owners["w.pin"]))
        #expect(occupants.isEmpty)                                                // 只占内存
        let first = bench.ledger.hold(label: "采集", for: try #require(owners["w.work"]))
        let second = try first.shared(with: try #require(owners["w.pin"]))
        #expect(bench.ledger.entries().count == 2 && occupants == ["w.work", "w.pin"])
        first.release()
        #expect(occupants == ["w.pin"])
        second.release(); image.release()
        #expect(occupants.isEmpty && bench.ledger.entries().isEmpty)
    }

    @Test func 清理没成功_算在最后一方名下_重试成功后消失() async throws {
        struct Broken: Error {}
        let broken = Flag(true)
        var owner: Owner?
        Worker.script.perform = { owner = $1; return .empty }
        try await bench.run("w.go")
        bench.ledger.hold(label: "采集", for: try #require(owner)) { if broken.value { throw Broken() } }.release()
        #expect(occupants == ["w.work"])
        broken.value = false
        #expect(bench.ledger.retryCleanup(of: "w.work") && occupants.isEmpty)
    }
}
private final class Flag: @unchecked Sendable { var value: Bool; init(_ value: Bool) { self.value = value } }
