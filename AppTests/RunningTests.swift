import ActivityLedger
import AppKit
import Contracts
import Foundation
@testable import MacToolkit
import PluginRuntime
import SwiftUI
import Testing

/// 什么都由测试摆的组件：会话、常驻监听、留着的内容、停不停得干净。
@MainActor private final class Desk: Component {
    nonisolated static let manifest = ComponentManifest(id: "run.desk", title: "台子", enabledByDefault: true, actions: [
        ActionDescriptor(id: "run.record", title: "录屏", symbol: "record.circle", controls: [.reveal, .pause, .resume, .finish], effects: [.startsLiveCapture]),
        ActionDescriptor(id: "run.pause", title: "暂停记录", entries: [.menu, .settings], failureTitle: "没有暂停"),
        ActionDescriptor(id: "run.show", title: "显示"),
    ])
    static var created = 0, reads = 0, controls: [SessionControl] = [], calls: [EntryID] = []
    static var status = SessionStatus("", clock: SessionClock()), drafts: [UnsavedItem] = [], doing: [Activity] = [], kept: [Holding] = [], error: ActionError?, stuck: String?
    static var hold: Hold?
    static func reset() { created = 0; reads = 0; controls = []; calls = []; drafts = []; doing = []; kept = []; error = nil; stuck = nil; hold = nil }
    private let context: ComponentContext
    init(context: ComponentContext) throws(ActionError) { self.context = context; Self.created += 1 }
    var unsaved: [UnsavedItem] { Self.reads += 1; return Self.drafts }
    var activities: [Activity] { Self.doing }
    var holdings: [Holding] { Self.kept }
    func control(_ control: SessionControl, session: InvocationID) { Self.controls.append(control) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        guard call.action == "run.record" else {
            Self.calls.append(call.source)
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
    private func wake(_ app: Composition) async throws { _ = try await app.center.start(Invocation(action: "run.show", source: .menu)).value.get(); Desk.calls = [] }
    private func press(_ title: String, _ model: RunningModel) async throws {
        let row = try #require(model.rows.first { $0.buttons.contains { $0.title == title } }, "没有「\(title)」")
        await model.press(row.buttons.first { $0.title == title }!.button, in: row)
    }

    @Test func 定位得到这一页_打开它不创建实例() async throws {
        let (app, _) = try launch(), settings = app.makeSettings(autosaveName: "").model
        defer { app.pluginCenter.stop() }
        try #require(app.capabilities.service(.reveal, for: app.ledger.host)).reveal(.running)
        #expect(shell.calls == ["settings:running"])
        let view = NSHostingView(rootView: TapSettingsView(model: settings) { _ in }), window = UnseenWindow(view, size: CGSize(width: 820, height: 560))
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
        let view = NSHostingView(rootView: TapSettingsView(model: settings) { _ in }), window = UnseenWindow(view, size: CGSize(width: 820, height: 560))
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
        #expect(await eventually { model.rows.first?.detail == "正在停止" && model.rows.first?.buttons.isEmpty == true })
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
        #expect(asked == ["没有暂停|写不进去。"])
        try await press("显示", model)                                               // 菜单入口的失败由统一出口说，这里不再说第二遍
        #expect(await eventually { asked.count == 2 }); try await Task.sleep(for: .milliseconds(30))
        #expect(asked.last == "没有完成|写不进去。" && asked.count == 2)
        Desk.error = .cancelled
        try await press("暂停", model)
        #expect(asked.count == 2 && model.acting.isEmpty)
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

    @Test func 计时的写法() {
        #expect([0, 5.9, 134, 3599.99, 3600, 36_061].map { ClockText.text(.seconds($0)) } == ["00:00", "00:05", "02:14", "59:59", "1:00:00", "10:01:01"])
        #expect(spokenButton("停止", for: "录屏") == "停止「录屏」" && spokenButton("全部关闭…", for: "3 张贴图") == "全部关闭「3 张贴图」…")
    }
}
