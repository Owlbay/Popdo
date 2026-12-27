import ActivityLedger
import AppKit
@testable import CapturePin
import Contracts
import Foundation
import PluginRuntime
@testable import Popdo
import SwiftUI
import Testing

/// 什么都由测试摆的组件：会话、常驻监听、留着的内容、停不停得干净。
@MainActor private final class Desk: Component {
    nonisolated static let manifest = ComponentManifest(id: "run.desk", title: "台子", enabledByDefault: true, actions: [
        ActionDescriptor(id: "run.record", title: "录屏", symbol: "record.circle", controls: [.reveal, .pause, .resume, .finish], effects: [.startsLiveCapture]),
        ActionDescriptor(id: "run.pause", title: "暂停记录", entries: [.menu, .settings], failureTitle: "没有暂停"),
        ActionDescriptor(id: "run.show", title: "显示"),
        ActionDescriptor(id: "run.drop", title: "全丢掉"), ActionDescriptor(id: "run.again", title: "显示"), ActionDescriptor(id: "run.other", title: "显示"),
    ], optional: [Capability.unsaved.id])
    static var created = 0, reads = 0, controls: [SessionControl] = [], calls: [EntryID] = [], acted: [ActionID] = []
    static var status = SessionStatus("", clock: SessionClock(runningSince: .now)), drafts: [UnsavedItem] = [], doing: [Activity] = [], kept: [Holding] = [], error: ActionError?, stuck: String?
    static var hold: Hold?
    static func reset() { created = 0; reads = 0; controls = []; calls = []; acted = []; drafts = []; doing = []; kept = []; error = nil; stuck = nil; hold = nil }
    private let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context; Self.created += 1 }
    var unsaved: [UnsavedItem] { Self.reads += 1; return Self.drafts }
    var activities: [Activity] { Self.doing }
    var holdings: [Holding] { Self.kept }
    func control(_ control: SessionControl, session: InvocationID) { Self.controls.append(control) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        if call.action == "run.drop" { try await context.service(.unsaved).settle(); Self.drafts = []; return .empty }
        guard call.action == "run.record" else {
            Self.calls.append(call.source); Self.acted.append(call.action)
            if let error = Self.error { throw error }
            if Self.hold == nil { Self.hold = context.owner.ledger.hold(label: "后台", for: context.owner) }
            return .empty
        }
        call.report(Self.status)
        do { try await Task.sleep(for: .seconds(60)) } catch { throw .cancelled }
        return .empty
    }
    func shutdown() async throws(ActionError) { Self.hold = nil; if let stuck = Self.stuck { throw .failed(.release, stuck) } }
}
@MainActor private final class Idle: Component {
    nonisolated static let manifest = ComponentManifest(id: "run.idle", title: "闲着", enabledByDefault: true, actions: [ActionDescriptor(id: "run.idle.go", title: "走")])
    static var created = 0
    init(context: ComponentContext) throws(ActionError) { Self.created += 1 }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 不显示任何窗口：页面放进永不上屏的窗口里排版，提示窗换成记账的。
@MainActor @Suite(.serialized) final class 正在运行页 {
    private let folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk()
    private var asked: [String] = []
    init() { Desk.reset(); Idle.created = 0; desk.windows = { [] }; desk.isActive = false }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch() throws -> (app: Composition, model: RunningModel) {
        let registrations = [Registration.hostDialogs, .hostPermissions, .hostShortcuts, .hostData, .hostSettings, .hostRunning,
                             Registration(plugin: "run", components: [Desk.self, Idle.self])]
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"),
                              permissions: NoPermissions(), focus: desk.focus, registrations: registrations,
                              plugins: Composition.plugins(from: [PluginManifest(id: "run", title: "跑", symbol: "star", components: [])], registrations))
        app.dialogs.present = { [unowned self] alert, _ in asked.append("\(alert.messageText)|\(alert.informativeText)"); return .alertFirstButtonReturn }
        app.pluginCenter.start()
        return (app, RunningModel(center: app.center, runtime: app.runtime, ledger: app.ledger, features: app.pluginCenter))
    }
    /// 让组件有实例，才问得到它的状态。
    private func wake(_ app: Composition) async throws { _ = try await app.center.start(Invocation(action: "run.show", source: .menu)).value.get(); Desk.calls = []; Desk.acted = [] }
    private func press(_ title: String, _ model: RunningModel) async throws {
        let row = try #require(model.rows.first { $0.buttons.contains { $0.title == title } }, "没有「\(title)」")
        await model.press(row.buttons.first { $0.title == title }!.button, in: row)
    }

    @Test func 定位得到这一页_打开它不创建实例() async throws {
        let (app, _) = try launch(), settings = app.makeSettings(autosaveName: "").model
        defer { app.pluginCenter.stop() }
        try #require(app.capabilities.service(.reveal, for: app.ledger.host)).reveal(.running)
        #expect(shell.calls == ["settings:running"])
        let view = NSHostingView(rootView: PopdoSettingsView(model: settings) { _ in }), window = UnseenWindow(view, size: CGSize(width: 820, height: 560))
        defer { window.contentView = nil }
        settings.open("running")
        #expect(settings.current?.id == "running" && settings.current?.title == "正在运行")
        for _ in 0..<10 { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(5)) }
        #expect(Desk.created == 0 && Idle.created == 0)
        settings.close()
    }

    @Test func 页面显示时才跟着变_换页与关窗都不再读() async throws {
        let (app, _) = try launch(), settings = app.makeSettings(autosaveName: "").model
        defer { app.pluginCenter.stop() }
        try await wake(app)
        let view = NSHostingView(rootView: PopdoSettingsView(model: settings) { _ in }), window = UnseenWindow(view, size: CGSize(width: 820, height: 560))
        defer { window.contentView = nil }
        func grows(_ change: () -> Void) async throws -> Bool {
            for _ in 0..<10 { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(5)) }
            let before = Desk.reads
            change()
            for _ in 0..<10 { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(5)) }
            return Desk.reads > before
        }
        let changes: [() -> Void] = [{ app.center.changes.send() }, { app.ledger.hold(label: "图", bytes: 1, for: app.ledger.host).release() },
                                     { NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window) }]
        settings.open("running")
        for change in changes { #expect(try await grows(change)) }
        settings.open("permissions")
        for change in changes { #expect(try await !grows(change)) }
        settings.open("running"); #expect(try await grows(changes[0]))
        settings.close()
        for change in changes { #expect(try await !grows(change)) }
    }

    @Test func 停下之后_行不再变_连已经排上的那次重算也不做() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop() }
        try await wake(app)
        model.start(); #expect(model.rows.isEmpty)
        Desk.doing = [Activity(id: "watch", title: "记录", symbol: "", detail: "复制时", state: .listening)]
        let before = Desk.reads
        for _ in 0..<5 { app.center.changes.send() }
        #expect(await eventually { model.rows.map(\.title) == ["记录"] } && Desk.reads == before + 1)       // 同一轮里只算一次
        #expect(model.rows[0].symbol == "star")                                                              // 没写图标时用功能的
        Desk.doing = []; app.center.changes.send(); model.stop()
        app.center.changes.send(); app.ledger.hold(label: "图", for: app.ledger.host).release()
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.rows.count == 1)
        model.start(); #expect(model.rows.isEmpty)
        model.stop()
    }

    @Test func 会话的停止与取消认准那一个() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        model.start()
        let task = try app.center.start(Invocation(action: "run.record", source: .menu))
        #expect(await eventually { model.rows.first?.mark == .recording && model.rows.first?.clock != nil })
        try await press("停止", model)
        #expect(Desk.controls == [.finish])
        #expect(await eventually { model.rows.first?.detail == "正在收尾" && model.rows.first?.buttons.isEmpty == true })
        app.center.cancel(try #require(app.center.sessions.first).id)
        _ = await task.value
        #expect(await eventually { model.rows.isEmpty })
    }

    @Test func 没保存的打开是那一份_又改过的也认得_关掉的不叫() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        try await wake(app)
        var opened: [String] = []
        let first = ContentSource(), second = ContentSource()
        func draft(_ source: ContentSource, _ title: String) -> UnsavedItem { UnsavedItem(id: source.current, title: title, save: {}, reveal: { opened.append(title) }) }
        Desk.drafts = [draft(first, "甲"), draft(second, "乙")]
        model.start()
        #expect(model.rows.map(\.title) == ["甲", "乙"] && model.rows.allSatisfy { $0.detail == "没有保存" && $0.buttons.map(\.title) == ["打开"] })
        let row = model.rows[1]
        await model.press(row.buttons[0].button, in: row); #expect(opened == ["乙"])
        second.advance(); Desk.drafts = [draft(first, "甲"), draft(second, "乙")]     // 改内容不发变化，行上还是旧编号
        await model.press(row.buttons[0].button, in: row); #expect(opened == ["乙", "乙"])
        Desk.drafts = [draft(first, "甲")]
        await model.press(row.buttons[0].button, in: row); #expect(opened == ["乙", "乙"])
    }

    @Test func 组件自己的动作照给出的入口发起_失败只说一次() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        try await wake(app)
        Desk.doing = [Activity(id: "watch", title: "记录", symbol: "clipboard", state: .listening, control: "run.pause")]
        Desk.kept = [Holding(title: "3 张贴图", symbol: "pin", count: 3, action: "run.show", detail: "1 张隐藏")]
        model.start()
        #expect(model.rows.map(\.group) == [.standing, .kept])
        try await press("暂停", model); try await press("显示", model)
        #expect(Desk.calls == [.settings, .menu] && asked.isEmpty)
        Desk.error = .failed(.internalError, "写不进去")
        try await press("暂停", model)
        #expect(asked == ["没有暂停|写不进去"])
        try await press("显示", model)                                               // 菜单入口的失败由统一出口说，这里不再说第二遍
        #expect(await eventually { asked.count == 2 }); try await Task.sleep(for: .milliseconds(30))
        #expect(asked.last == "没有完成|写不进去" && asked.count == 2)
        Desk.error = .cancelled
        try await press("暂停", model)
        #expect(asked.count == 2 && model.acting.isEmpty)
    }

    @Test func 两个按钮字相同也各是各的_旁白名换了字照样带上行名() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        try await wake(app)
        Desk.kept = [Holding(title: "贴图", symbol: "pin", count: 3, action: "run.show", more: ["run.again"])]
        model.start()
        let buttons = try #require(model.rows.first).buttons
        #expect(buttons.map(\.title) == ["显示", "显示"] && Set(buttons.map(\.button)).count == 2)
        let page = Offstage(RunningPage(model: model), width: 636, height: 560)
        func shown() -> [Offstage.Element] { page.elements.filter { $0.role == NSAccessibility.Role.button.rawValue && $0.label == "显示「贴图」" } }
        #expect(shown().count == 2)
        // 编号重复要到画好之后再变才画错：第二个按钮换了动作，按下去得是新的那个。
        Desk.kept[0].more = ["run.other"]; model.read()
        #expect(model.rows.first?.buttons.last?.button == .action("run.other", from: .menu))
        for _ in 0..<10 { page.view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(5)) }
        try #require(shown().count == 2)
        shown()[1].press()
        #expect(await eventually { !Desk.acted.isEmpty && model.acting.isEmpty } && Desk.acted == ["run.other"], "\(Desk.acted)")
        #expect(spokenButton("清除…", for: "视频") == "清除「视频」…" && spokenButton("Clear...", for: "视频") == "Clear「视频」…" && spokenButton("停止", for: "录屏") == "停止「录屏」")
    }

    /// 说明已在计时后面念过，给鼠标看的悬停说明再念就是两遍。
    @Test func 会话的说明旁白只念一遍() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        Desk.status = SessionStatus("目录", paused: true, clock: SessionClock(elapsed: .seconds(12))); defer { Desk.status = SessionStatus("", clock: SessionClock(runningSince: .now)) }
        _ = try app.center.start(Invocation(action: "run.record", source: .menu)); defer { for session in app.center.sessions { app.center.cancel(session.id) } }
        #expect(await eventually { app.center.sessions.first?.status != nil }); model.start()
        let detail = try #require(model.rows.first?.detail), page = Offstage(RunningPage(model: model), width: 636, height: 560)
        #expect(page.words.filter { $0.contains(detail) } == ["00:12，\(detail)"], "\(page.words)")
    }

    @Test func 关不干净留一行重试_重试成了才消失_期间没有第二份() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        try await wake(app)
        Desk.doing = [Activity(id: "watch", title: "记录", symbol: "", state: .listening)]
        Desk.stuck = "麦克风没有释放"
        model.start()
        try await press("关闭", model)
        #expect(await eventually { model.rows.map(\.id) == [.release("run.desk")] })
        #expect(model.rows[0].title == "台子" && model.rows[0].detail == "麦克风没有释放" && asked.isEmpty)
        #expect(await !app.pluginCenter.open(["run.desk"]) && Desk.created == 1)      // 旧的没放干净，开不了第二份
        try await press("重试", model)
        #expect(await eventually { model.rows.map(\.detail) == ["麦克风没有释放"] })
        Desk.stuck = nil
        try await press("重试", model)
        #expect(await eventually { model.rows.isEmpty } && Desk.created == 1 && Idle.created == 0)
        #expect(!app.runtime.isOn("run.desk"))
    }

    /// 最窄时一行放不下：折成两行，看得到开头。
    @Test func 停不下来的原因折成两行() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        try await wake(app)
        Desk.doing = [Activity(id: "watch", title: "记录", symbol: "", state: .listening)]
        Desk.stuck = "Still in use: work in progress, a very long name here"
        model.start()
        try await press("关闭", model)
        #expect(await eventually { model.rows.map(\.id) == [.release("run.desk")] })
        func height(_ width: CGFloat) throws -> CGFloat {
            let page = Offstage(RunningPage(model: model), width: width, height: 560)
            return try #require(page.elements.first { ($0.value as? String ?? $0.label) == Desk.stuck && $0.role == NSAccessibility.Role.staticText.rawValue }, "\(page.texts)").frame.height
        }
        #expect(try height(900) < 20)
        #expect(try height(640 - SidebarView.width) > 26)
        Desk.stuck = nil
    }

    @Test func 侧栏的运行中跟着账本变_关窗后不再跟() async throws {
        let (app, _) = try launch(), center = app.pluginCenter
        func isActive() throws -> Bool { center.isActive(try #require(center.row("run.desk"))) }
        try await wake(app)
        #expect(await eventually { (try? isActive()) == true })
        Desk.hold = nil                                                              // 后台工作结束，不经过会话
        let deadline = ContinuousClock.now + .milliseconds(500)
        while try isActive(), .now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(try !isActive())
        center.stop()
        try await wake(app); try await Task.sleep(for: .milliseconds(50))
        #expect(try !isActive())
    }

    @Test func 组件自己要丢内容_用的是关闭功能那一套询问() async throws {
        let (app, _) = try launch(); defer { app.pluginCenter.stop() }
        try await wake(app)
        func drop() async throws { _ = try await app.center.start(Invocation(action: "run.drop", source: .menu)).value.get() }
        Desk.drafts = [UnsavedItem(id: ContentSource().current, title: "甲", save: {})]
        app.dialogs.present = { [unowned self] alert, _ in asked.append(alert.messageText); return NSApplication.ModalResponse(alert.buttons.first { $0.title == (self.asked.count == 1 ? "取消" : "不保存") }?.tag ?? 0) }
        await #expect(throws: ActionError.cancelled) { try await drop() }
        #expect(asked == ["保存「甲」？"] && Desk.drafts.count == 1)
        try await drop()
        #expect(asked.count == 2 && Desk.drafts.isEmpty && app.runtime.state(of: "run.desk") == .live)
        // 有几项时进逐项处理的窗，窗上写的是这个组件。这里不让它显示。
        Desk.drafts = [UnsavedItem(id: ContentSource().current, title: "甲", save: {}), UnsavedItem(id: ContentSource().current, title: "乙", save: {})]
        var occasion: UnsavedOccasion?
        app.runtime.askUnsaved = { _ in occasion = PluginCenterDialogs.occasion; return nil }
        await #expect(throws: ActionError.cancelled) { try await drop() }
        #expect(occasion == .closing("台子") && Desk.drafts.count == 2)
    }

    /// 拉着幕布，贴图从头到尾不上屏幕。
    @Test func 贴图占一行_显示与全部关闭() async throws {
        let registrations = [Registration.hostDialogs, .hostPermissions, .hostShortcuts, .hostData, .hostSettings, .hostRunning, .pin]
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"),
                              permissions: NoPermissions(), focus: desk.focus, registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        app.dialogs.present = { [unowned self] alert, _ in asked.append(alert.messageText); return NSApplication.ModalResponse(alert.buttons.first { $0.title == "不保存" }?.tag ?? 0) }
        let lift = app.curtain.draw(), model = RunningModel(center: app.center, runtime: app.runtime, ledger: app.ledger, features: app.pluginCenter)
        app.pluginCenter.start(); model.start()
        defer { lift(); model.stop(); app.pluginCenter.stop() }
        for text in ["一", "二", "三"] { _ = try await app.center.start(Invocation(action: "capture.pin.pin", source: .intake, input: .text(text))).value.get() }
        let component = try #require(app.runtime.liveInstance(of: "capture.pin") as? PinComponent)
        /// 整页只有这一行才给，多出一行就是 nil。
        func row() -> ActivityRow? { model.rows.count == 1 ? model.rows[0] : nil }
        #expect(await eventually { row()?.title == "3 张贴图" } && component.unsaved.count == 3)      // 都没保存，也不逐张列
        #expect(row()?.detail == nil && row()?.buttons.map(\.title) == ["全部关闭…"] && row()?.symbol == "pin" && row()?.group == .kept)
        _ = try await app.center.start(Invocation(action: "capture.pin.hideAll", source: .menu)).value.get()
        component.unsaved.dropFirst().forEach { $0.reveal() }
        #expect(await eventually { row()?.detail == "1 张隐藏" && row()?.buttons.map(\.title) == ["显示", "全部关闭…"] })
        try await press("显示", model)
        #expect(await eventually { row()?.detail == nil } && component.pins.allSatisfy { !$0.hidden })
        component.close(component.pins[0]); component.close(component.pins[0])
        #expect(await eventually { row()?.title == "1 张贴图" })
        try await press("全部关闭…", model)
        #expect(asked.count == 1 && asked[0].hasPrefix("保存「贴图") && component.pins.isEmpty)
        #expect(await eventually { model.rows.isEmpty })
    }

    @Test func 计时的写法() {
        #expect([0, 5.9, 134, 3599.99, 3600, 36_061].map { ClockText.text(.seconds($0)) } == ["00:00", "00:05", "02:14", "59:59", "1:00:00", "10:01:01"])
        #expect(spokenButton("停止", for: "录屏") == "停止「录屏」" && spokenButton("全部关闭…", for: "3 张贴图") == "全部关闭「3 张贴图」…")
        #expect(spokenButton("重试", for: "剪贴板历史") == "重试「剪贴板历史」" && spokenButton("完成", for: "录屏") == "完成「录屏」")   // 英文另写成整句，中文与别的按钮一样
    }
}
