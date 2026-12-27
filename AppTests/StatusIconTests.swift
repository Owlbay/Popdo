import AppKit
import Contracts
import Foundation
@testable import Popdo
import Testing

/// 会话开着不走，报什么由测试给。三个动作可以同时进行；长截图借用正式的编号，结束动词按它查。
/// 录屏也借用正式的编号，标题故意写成别的字：图标、菜单、提示窗说的是正在进行的那件事，不是动作名、组件名。
@MainActor private final class Reel: Component {
    static var report: [ActionID: @MainActor (SessionStatus) -> Void] = [:], ends: [ActionID: AsyncStream<Void>.Continuation] = [:], controls: [SessionControl] = []
    nonisolated static let manifest = ComponentManifest(id: "record.video", title: "假组件名", enabledByDefault: true, actions: [
        ActionDescriptor(id: "record.video.start", title: "假动作名", symbol: "video", onRepeat: .reveal, controls: [.reveal, .pause, .resume, .finish]),
        ActionDescriptor(id: "reel.dictate", title: "听写", symbol: "mic", controls: [.finish]),
        ActionDescriptor(id: "capture.scroll.start", title: "长截图", symbol: "scroll", controls: [.reveal, .finish]),
        ActionDescriptor(id: "reel.gif", title: "录动图…"),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    /// 占着席位的会话；有就让截图与录动图失败。
    static var seat: InvocationID?
    /// 有准备条可回的会话。
    static var prepares: InvocationID?
    func canReveal(_ session: InvocationID) -> Bool { session == Self.prepares }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        if call.action == "reel.gif" { throw .busy("record.video", Self.seat) }
        let (ended, end) = AsyncStream<Void>.makeStream()
        Self.report[call.action] = call.report; Self.ends[call.action] = end
        for await _ in ended {}
        if Task.isCancelled { throw .cancelled }
        return .empty
    }
    func control(_ control: SessionControl, session: InvocationID) { Self.controls.append(control) }
    func shutdown() async throws(ActionError) {}
}

/// 是不是截图看动作归谁，所以单独一个组件，借用正式的编号。
@MainActor private final class Shooter: Component {
    nonisolated static let manifest = ComponentManifest(id: "capture.shot", title: "截图", enabledByDefault: true, actions: [ActionDescriptor(id: "capture.shot.region", title: "区域截图")])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { throw .busy("record.video", Reel.seat) }
    func shutdown() async throws(ActionError) {}
}

/// 正式的装配加两个假组件。不往菜单栏放图标，不弹窗，不录任何东西。
@MainActor @Suite(.serialized) final class 菜单栏活动状态 {
    private let folder = temporaryFolder(), desk = FakeDesk(), app: Composition, menu = NSMenu()
    private lazy var content = MenuContent(center: app.center, shortcut: { _ in nil }, runtime: app.runtime)
    private var icon: StatusIcon?, asked: [NSAlert] = [], needsAttention = false
    private let start = ContinuousClock.now

    init() throws {
        desk.windows = { [] }; desk.isActive = false
        Reel.report = [:]; Reel.ends = [:]; Reel.controls = []; Reel.seat = nil; Reel.prepares = nil
        let registrations = [Registration.hostDialogs, Registration(plugin: "record", components: [Reel.self]), Registration(plugin: "capture", components: [Shooter.self])]
        app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder,
                          permissions: NoPermissions(), focus: desk.focus, registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    @discardableResult private func begin(_ action: ActionID, _ status: SessionStatus? = nil) async throws -> InvocationID {
        let call = Invocation(action: action, source: .menu)
        try app.center.start(call)
        #expect(await eventually { Reel.report[action] != nil })
        if let status { Reel.report[action]?(status) }
        return call.id
    }
    private func end(_ action: ActionID) async {
        Reel.ends[action]?.finish(); Reel.ends[action] = nil; Reel.report[action] = nil
        #expect(await eventually { !app.center.sessions.contains { $0.action.id == action } })
    }
    private func running(_ seconds: Double) -> SessionStatus { SessionStatus("", clock: SessionClock(elapsed: .seconds(seconds), runningSince: start)) }
    private func paused(_ seconds: Double) -> SessionStatus { SessionStatus("", paused: true, clock: SessionClock(elapsed: .seconds(seconds))) }
    /// 开始之后又过了这么久时的图标。
    private func look(after seconds: Double = 0, needsAttention: Bool = false) -> StatusIcon {
        StatusIcon(sessions: app.center.sessions, needsAttention: needsAttention, now: start + .seconds(seconds))
    }
    private func wait(after seconds: Double = 0) -> Duration? { StatusIcon.untilNextSecond(app.center.sessions, now: start + .seconds(seconds)) }
    private func open() -> [String] { content.menuNeedsUpdate(menu); return menu.titles }

    // MARK: 图标

    @Test func 计时_红点加时长_只在整秒变() async throws {
        #expect(look().mark == .idle && look().time.isEmpty && look().label == "Popdo 菜单" && wait() == nil)
        try await begin("record.video.start")
        #expect(look().mark == .idle && wait() == nil)                    // 还在预览，没有在录
        Reel.report["record.video.start"]?(running(133))
        #expect(look(after: 1.5).mark == .recording && look(after: 1.5).time == "02:14" && look(after: 1.5).label == "正在录屏，2 分 14 秒")
        #expect(look(after: 1.99) == look(after: 1) && look(after: 2).time == "02:15")
        #expect(wait(after: 1.25) == .seconds(0.75) && wait(after: 1) == .seconds(1))
        #expect(look(after: 3600 - 133).time == "1:00:00" && look(after: 3600 - 133).label == "正在录屏，1 小时")
    }
    @Test func 暂停_时长停住_不用定时器() async throws {
        try await begin("record.video.start", paused(134.6))
        for seconds in [0, 50.0] { #expect(look(after: seconds).mark == .paused && look(after: seconds).time == "02:14" && look(after: seconds).label == "录屏已暂停，2 分 14 秒") }
        #expect(wait() == nil)
    }
    @Test func 没有计时的不算() async throws {
        try await begin("capture.scroll.start", SessionStatus("1360 × 4300"))
        #expect(look() == StatusIcon(sessions: [], needsAttention: false) && wait() == nil)
    }
    @Test func 几个在计时_取排在最前的_它结束就换下一个() async throws {
        try await begin("capture.scroll.start", SessionStatus("1360 × 4300"))
        try await begin("record.video.start", paused(134)); try await begin("reel.dictate", running(8))
        #expect(look().label == "录屏已暂停，2 分 14 秒")
        #expect(wait() == .seconds(1))                                    // 菜单里另一行还在走
        await end("record.video.start")
        #expect(look().mark == .recording && look().time == "00:08" && look().label == "正在听写，8 秒")
    }
    /// 三种收尾：路由转交了「停止」、组件报了收尾、组件只报了停住的时钟。
    @Test func 收尾中不亮红点_在录的不被它挡住() async throws {
        let id = try await begin("record.video.start", running(134))
        app.center.control(.finish, session: id)
        #expect(look().mark == .idle && look().time.isEmpty && wait() == nil && open().prefix(3) == ["录屏 正在收尾", "取消录屏", "-"])
        await end("record.video.start")

        try await begin("reel.dictate", SessionStatus("正在转写", clock: SessionClock(elapsed: .seconds(8)), isFinishing: true))
        #expect(look().mark == .idle && wait() == nil)
        try await begin("record.video.start", running(2))
        #expect(look().time == "00:02" && look().label == "正在录屏，2 秒")
        Reel.report["record.video.start"]?(SessionStatus("正在生成视频", clock: SessionClock(elapsed: .seconds(3))))
        #expect(look().mark == .idle && wait() == nil && open().prefix(5) == ["听写 正在收尾", "取消听写", "-", "录屏 正在收尾", "取消录屏"])
    }
    @Test func 需要处理同时存在_图形让给录制_旁白两样都念() async throws {
        #expect(look(needsAttention: true).mark == .attention && look(needsAttention: true).label == "Popdo 菜单，需要处理")
        try await begin("record.video.start", running(134))
        #expect(look(needsAttention: true).mark == .recording && look(needsAttention: true).time == "02:14" && look(needsAttention: true).label == "正在录屏，2 分 14 秒，需要处理")
        Reel.report["record.video.start"]?(paused(134))
        #expect(look(needsAttention: true).mark == .paused && look(needsAttention: true).label == "录屏已暂停，2 分 14 秒，需要处理")
        await end("record.video.start")
        #expect(look(needsAttention: true).mark == .attention)
    }
    @Test func 念的时长() {
        for (seconds, text) in [(0, "0 秒"), (9.9, "9 秒"), (60, "1 分"), (134, "2 分 14 秒"), (3605, "1 小时 5 秒"), (7384, "2 小时 3 分 4 秒")] { #expect(StatusIcon.spoken(.seconds(seconds)) == text) }
    }
    @Test func 画到按钮上_图形_时长与旁白名() async throws {
        let button = NSButton(frame: CGRect(x: 0, y: 0, width: 120, height: 24))
        StatusMenu.draw(look(), on: button)
        #expect(button.image?.isTemplate == true && button.title.isEmpty && button.accessibilityLabel() == "Popdo 菜单")
        try await begin("record.video.start", running(134))
        StatusMenu.draw(look(), on: button)
        let image = button.image, width = button.fittingSize.width
        #expect(image?.isTemplate == false && image?.size == CGSize(width: 18, height: 18) && button.title == "02:14" && button.accessibilityLabel() == "正在录屏，2 分 14 秒")
        for seconds in 1...9 {                                            // 等宽：换数字不改宽度；图形不重画
            StatusMenu.draw(look(after: Double(seconds)), on: button, isNew: false)
            #expect(button.fittingSize.width == width && button.image === image)
        }
        Reel.report["record.video.start"]?(paused(134))
        StatusMenu.draw(look(), on: button)
        #expect(button.image?.isTemplate == true && button.image?.size == CGSize(width: 33, height: 18) && button.accessibilityLabel() == "录屏已暂停，2 分 14 秒")
    }

    // MARK: 跟着会话变

    @Test func 开始_暂停_继续_结束时图标跟着变_结束后没有定时器() async throws {
        let ticker = StatusTicker(center: app.center, needsAttention: { [unowned self] in needsAttention }) { [unowned self] in icon = $0; content.refreshClocks() }
        defer { ticker.stop() }
        #expect(icon?.mark == .idle && ticker.timer == nil)
        try await begin("record.video.start")
        #expect(ticker.timer == nil)
        Reel.report["record.video.start"]?(SessionStatus("", clock: SessionClock(elapsed: .seconds(8.8), runningSince: .now)))
        #expect(icon?.mark == .recording && icon?.time == "00:08" && ticker.timer?.isValid == true)
        #expect(open().prefix(4) == ["录屏 00:08", "暂停录屏", "停止录屏", "-"])
        #expect(await eventually { icon?.time == "00:09" } && ticker.timer?.isValid == true)   // 没有人再报告，自己走
        #expect(menu.items[0].title == "录屏 00:09" && menu.items[0].attributedTitle?.string == "录屏 00:09")   // 开着的菜单一起走

        let last = ticker.timer
        Reel.report["record.video.start"]?(paused(9))
        #expect(icon?.mark == .paused && icon?.time == "00:09" && ticker.timer == nil && last?.isValid == false)
        #expect(open().prefix(4) == ["录屏 00:09，已暂停", "继续录屏", "停止录屏", "-"])
        Reel.report["record.video.start"]?(SessionStatus("", clock: SessionClock(elapsed: .seconds(9), runningSince: .now)))
        #expect(icon?.mark == .recording && ticker.timer != nil)

        needsAttention = true; ticker.refresh()
        #expect(icon?.mark == .recording)
        await end("record.video.start")
        #expect(icon?.mark == .attention && icon?.time.isEmpty == true && ticker.timer == nil)
        #expect(open().first == "搜索")
    }

    /// 录屏先按下，但还停在准备条上，听写先开始计时。
    @Test func 按开始计时的先后_不按按下的先后() async throws {
        let ticker = StatusTicker(center: app.center, needsAttention: { false }) { [unowned self] in icon = $0 }
        defer { ticker.stop() }
        try await begin("record.video.start")
        try await begin("reel.dictate", running(8))
        #expect(icon?.label.hasPrefix("正在听写") == true)
        Reel.report["record.video.start"]?(running(0))
        #expect(app.center.sessions.map(\.action.id) == ["record.video.start", "reel.dictate"] && icon?.label.hasPrefix("正在听写") == true)
        await end("reel.dictate")
        #expect(icon?.label.hasPrefix("正在录屏") == true && ticker.timer != nil)

        // 停下来没录到，再录一遍：从这一遍算起，排到后来的听写后面。
        Reel.report["record.video.start"]?(SessionStatus("正在生成视频", clock: SessionClock(elapsed: .seconds(3))))
        #expect(icon?.mark == .idle && ticker.timer == nil)
        try await begin("reel.dictate", running(1))
        Reel.report["record.video.start"]?(running(0))                            // 上一遍迟到的状态，不算
        #expect(app.center.sessions.first { $0.action.id == "record.video.start" }?.isWindingUp == true)
        Reel.report["record.video.start"]?(SessionStatus("", clock: SessionClock(runningSince: .now)))
        #expect(icon?.label.hasPrefix("正在听写") == true)
        await end("reel.dictate")
        #expect(icon?.mark == .recording && open().dropFirst().prefix(2) == ["暂停录屏", "停止录屏"])
    }

    // MARK: 菜单行

    @Test func 状态行_操作行带任务名_长截图是完成() async throws {
        try await begin("reel.dictate"); try await begin("capture.scroll.start", SessionStatus("1360 × 4300")); try await begin("record.video.start", paused(134))
        #expect(open().prefix(10) == ["听写 尚未开始", "取消听写", "-", "长截图 1360 × 4300", "完成长截图", "-", "录屏 02:14，已暂停", "继续录屏", "停止录屏", "-"])
        Reel.report["reel.dictate"]?(SessionStatus("正在听", clock: SessionClock(elapsed: .seconds(8), runningSince: .now)))
        #expect(open().prefix(3) == ["听写 00:08", "停止听写", "-"])
        try menu.choose("继续录屏"); try menu.choose("停止录屏"); try menu.choose("完成长截图"); try menu.choose("长截图 1360 × 4300")
        #expect(Reel.controls == [.resume, .finish, .finish, .reveal])
        menu.update(); #expect(!menu.items[0].isEnabled)                  // 听写没有声明可以回去
    }

    // MARK: 冲突提示

    private func failure(_ action: ActionID) async throws -> ActionError? {
        do { _ = try await app.center.start(Invocation(action: action, source: .hotkey)).value.get(); return nil } catch { return error as? ActionError }
    }
    @Test func 席位被占时说正在录屏_按钮回到那个会话() async throws {
        var reply = NSApplication.ModalResponse.cancel
        app.dialogs.present = { [unowned self] alert, _ in asked.append(alert); return reply }
        Reel.seat = try await begin("record.video.start", running(3))
        #expect(try await failure("capture.shot.region") == .busy("record.video", Reel.seat))
        #expect(await eventually { asked.count == 1 && !desk.focus.isListening })
        let alert = try #require(asked.first)
        #expect(alert.messageText == "正在录屏" && alert.informativeText == "停止后才能截图" && alert.buttons.map(\.title) == ["回到录屏", "取消"])
        #expect(alert.buttons.map(\.keyEquivalent) == ["\r", "\u{1B}"] && Reel.controls.isEmpty)

        reply = NSApplication.ModalResponse(rawValue: alert.buttons[0].tag)
        _ = try await failure("reel.gif")
        #expect(await eventually { Reel.controls == [.reveal] })
        #expect(asked.last?.informativeText == "停止后才能录动图")
    }
    @Test func 停在准备条上说正在准备_按钮回到准备条_重新录的也一样() async throws {
        app.dialogs.present = { [unowned self] alert, _ in asked.append(alert); return NSApplication.ModalResponse(rawValue: alert.buttons[0].tag) }
        Reel.seat = try await begin("record.video.start"); Reel.prepares = Reel.seat
        _ = try await failure("capture.shot.region")
        #expect(await eventually { Reel.controls == [.reveal] })
        #expect(asked.last?.messageText == "正在准备录屏" && asked.last?.informativeText == "结束后才能截图" && asked.last?.buttons.map(\.title) == ["回到录屏", "取消"])
        Reel.report["record.video.start"]?(running(3)); Reel.report["record.video.start"]?(SessionStatus("正在生成视频", clock: SessionClock(elapsed: .seconds(3))))
        _ = try await failure("reel.gif")
        #expect(await eventually { Reel.controls == [.reveal, .reveal] })
        #expect(asked.last?.messageText == "正在准备录屏" && asked.last?.informativeText == "结束后才能录动图")
    }
    @Test func 回不去_已经结束_还没开始的_照旧只说一句() async throws {
        app.dialogs.present = { [unowned self] alert, _ in asked.append(alert); return .cancel }
        Reel.seat = try await begin("reel.dictate", running(3))           // 没有声明 `.reveal`
        _ = try await failure("capture.shot.region")
        #expect(await eventually { asked.count == 1 })
        Reel.seat = InvocationID()                                        // 刚好结束了
        _ = try await failure("capture.shot.region")
        #expect(await eventually { asked.count == 2 })
        Reel.seat = try await begin("record.video.start")                        // 没有准备条可回，如正弹着授权询问
        _ = try await failure("capture.shot.region")
        #expect(await eventually { asked.count == 3 })
        Reel.report["record.video.start"]?(SessionStatus("正在生成视频", clock: SessionClock(elapsed: .seconds(3))))   // 在收尾
        _ = try await failure("capture.shot.region")
        #expect(await eventually { asked.count == 4 } && Reel.controls.isEmpty)
        for alert in asked { #expect(alert.messageText == "没截到图" && alert.informativeText == "先结束正在进行的「视频」" && alert.buttons.map(\.title) == ["关闭"]) }
    }
}
