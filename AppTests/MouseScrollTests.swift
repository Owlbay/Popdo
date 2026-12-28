import ActivityLedger
import AppKit
import Contracts
@testable import MouseScroll
@testable import Popdo
import LiveCapture
import ScrollEvents
import SwiftUI
import Testing

/// 系统设置里的授权，由测试改；请求时不弹窗。
@MainActor private final class Trust: PermissionAccess {
    var granted: Set<Permission> = [.accessibility], asked: Set<Permission> = []
    private(set) var requests = 0, opened: [Permission] = []
    func isGranted(_ permission: Permission) -> Bool { granted.contains(permission) }
    func wasAsked(_ permission: Permission) -> Bool { asked.contains(permission) }
    func request(_ permission: Permission, reason: String) async -> Bool { requests += 1; asked.insert(permission); return false }
    func openSettings(_ permission: Permission) { opened.append(permission) }
}
/// 滚动事件服务的替身，不装拦截器：状态由测试报，收不收得了尾由测试定。与正式的一样同时只服务一个，占用记在账上。
@MainActor private final class Wheel: ScrollEventsService {
    final class Session: ScrollSession, @unchecked Sendable {   // 只在主线程上碰
        private var hold: Hold?
        private(set) var policy: ScrollPolicy, isCancelled = false, clears = 0
        var finishes = true { didSet { settle() } }
        let onChange: @MainActor (ScrollState) -> Void
        init(_ policy: ScrollPolicy, _ hold: Hold, _ onChange: @escaping @MainActor (ScrollState) -> Void) { self.policy = policy; self.hold = hold; self.onChange = onChange }
        var isGone: Bool { isCancelled && hold == nil }
        func update(_ policy: ScrollPolicy) { self.policy = policy; clears += 1 }      // 正式的换规则时连带清余量
        func clear() { clears += 1 }
        func cancel() { isCancelled = true; settle() }
        func finish() async -> Bool { await MainActor.run { isGone } }
        private func settle() { if isCancelled, finishes { hold?.release(); hold = nil } }
        /// 滚一格，看反不反、平不平滑。
        var decision: ScrollDecision {
            policy.decide(ScrollSample(pixels: .init(vertical: 10), lines: .init(vertical: 1), seconds: 1, target: ScrollTarget(pid: 42, bundleID: "test.notes", isKnown: true)))
        }
        var flips: Bool { !decision.flip.isEmpty }
    }
    /// 开了以后依次报的。
    var opening: [ScrollState] = [.starting, .running]
    private(set) var begins = 0, session: Session?
    func begin(_ policy: ScrollPolicy, for owner: Owner, onChange: @escaping @MainActor (ScrollState) -> Void) throws(ActionError) -> any ScrollSession {
        try owner.checkActive()
        if let session, !session.isGone { throw .busy(owner.component, nil) }
        begins += 1
        let session = Session(policy, owner.ledger.hold(label: "滚轮替身", for: owner), onChange), states = opening
        self.session = session
        Task { for state in states where !session.isCancelled { onChange(state) } }
        return session
    }
    func report(_ state: ScrollState) { session?.onChange(state) }
    var others: [String] = []
    func rivals() -> [String] { others }
    /// 应用崩了或被强制退出：拦截器随进程消失，谁也没来得及收尾。
    func die() { session = nil }
}

/// 实时采集的替身：停在准备条上，直到取消。不采屏，也不显示取景层。
@MainActor private final class Waiting: LiveCaptureService, LivePreparation {
    var countdown = LiveCountdown.off
    let canReveal = false
    private(set) var prepared = 0
    func prepare(_ plan: LivePlan, for call: Invocation) async throws(ActionError) -> any LivePreparation { prepared += 1; return self }
    func outcome() async throws(ActionError) -> LiveOutcome {
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)) }
        throw .cancelled
    }
    func reveal() {}
}

/// 用正式的登记表走一遍「鼠标」的各处接线。不显示任何窗口；滚动事件、授权、按键与钥匙串都是替身，绝不碰真的滚轮。
@MainActor @Suite(.serialized) final class 鼠标滚动接入 {
    private let id: ComponentID = "mouse.scroll", folder = temporaryFolder(), desk = FakeDesk(), trust = Trust(), wheel = Wheel(), live = Waiting()
    private var failures: [ActionError] = [], asked: [String] = []
    /// 首次打开那一问选哪一项；nil 是点「取消」。
    private var wanted: String? = "只反转方向"
    private let question = "想让鼠标滚轮怎么变？"
    init() { desk.windows = { [] }; desk.isActive = false }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// 用同一份偏好再装配一次，即重新打开应用。
    private func launch(recovering: Bool = false) throws -> Composition {
        let app = Composition(shell: RecordingShell(), recovering: recovering, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"),
                              permissions: trust, focus: desk.focus)
        app.capabilities.register(.scrollEvents) { [wheel] _ in wheel }
        app.capabilities.register(.liveCapture) { [live] _ in live }
        app.dialogs.present = { [unowned self] alert, _ in answer(alert) }
        app.center.onFailure = { [unowned self] in failures.append($1) }   // 正式的会真的弹出来
        app.resumer.start()         // 整个 `app.launch()` 还会接系统服务，这里只要恢复这一样
        return app
    }
    /// 像用户那样选一项，点「打开」。
    private func answer(_ alert: NSAlert) -> NSApplication.ModalResponse {
        asked.append(alert.messageText)
        guard alert.messageText == question else { return .alertFirstButtonReturn }
        guard let details = alert.accessoryView as? NSHostingView<QuestionDetails>, let options = details.rootView.question.choice?.options,
              let option = options.first(where: { $0.title == wanted }), let button = alert.buttons.first(where: { $0.title == "打开" }) else { return .cancel }
        details.rootView.picked.id = option.id
        return .init(rawValue: button.tag)
    }
    private func component(_ app: Composition) -> MouseScrollComponent? { app.runtime.liveInstance(of: id) as? MouseScrollComponent }
    private func state(_ app: Composition) -> ScrollState? { component(app)?.state }
    private func saved(_ app: Composition) -> MouseScrollSettings { .load(from: app.vault.preferences(id, version: 1)) }
    /// 像用户那样打开开关，等开启后的那次对齐做完。
    private func enable(_ app: Composition) async throws {
        #expect(await app.pluginCenter.open([id]))
        #expect(await eventually { self.component(app) != nil && app.center.sessions.isEmpty })
    }
    private func start(_ app: Composition) async throws {
        try await enable(app)
        try #require(await eventually { self.state(app) == .running })
    }
    private func trustChanged(_ app: Composition, to isTrusted: Bool) {
        trust.granted = isTrusted ? [.accessibility] : []
        app.capabilities.service(.permissionCenter, for: app.ledger.host)?.changes.send()
    }
    /// 菜单「全部工具」里的那一行；没有时为 nil。
    private func menu(_ app: Composition) -> (row: NSMenuItem, menu: NSMenu, content: MenuContent)? {
        let menu = NSMenu(), content = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime)
        content.menuNeedsUpdate(menu)
        return menu.entries.first { $0.title == "调整鼠标滚动" }.map { ($0, menu, content) }
    }
    private func isTicked(_ app: Composition) -> Bool { menu(app)?.row.state == .on }
    /// 像用户那样点菜单里的那一行，等它做完。
    private func click(_ app: Composition) async throws {
        let (row, menu, content) = try #require(menu(app))
        _ = try #require(row.target).perform(row.action, with: row)
        #expect(await eventually { app.center.sessions.isEmpty })
        withExtendedLifetime((menu, content)) {}
    }
    /// 「正在运行」页上的那几行。
    private func running(_ app: Composition) -> [Line] {
        let model = RunningModel(center: app.center, runtime: app.runtime, ledger: app.ledger, features: app.pluginCenter)
        model.read()
        return model.rows.filter { $0.owner == id }.map { Line(model: model, row: $0) }
    }
    @MainActor private struct Line {
        let model: RunningModel, row: ActivityRow
        var detail: String? { row.detail }
        var buttons: [String] { row.buttons.map(\.title) }
        func press() async throws { await model.press(try #require(row.buttons.first).button, in: row) }
    }
    /// 功能页的内容，放在从不显示的窗口里。
    private func page(_ app: Composition, _ body: (Offstage) async throws -> Void) async throws {
        let model = app.makeSettings(autosaveName: "").model
        app.pluginCenter.start(); app.shortcuts.start()
        let page = Offstage(PopdoSettingsView(model: model) { _ in }.shortcutControls(app.shortcuts), width: 820, height: 760)
        defer { model.close(); page.window.contentView = nil; app.pluginCenter.stop(); app.shortcuts.stop() }
        model.open("mouse")
        try await body(page)
    }
    private func press(_ label: String, _ page: Offstage) throws { try #require(page.elements.last { $0.label == label && $0.role == NSAccessibility.Role.button.rawValue }, "\(page.texts)").press() }

    // MARK: 开与关

    @Test func 默认关_关着时没有实例_没开过会话() async throws {
        let app = try launch()
        for _ in 0..<50 { await Task.yield() }
        #expect(!app.runtime.isOn(id) && component(app) == nil && wheel.begins == 0 && menu(app) == nil && trust.requests == 0)
    }
    @Test func 第一次打开选只反转_有一个会话_菜单打勾() async throws {
        let app = try launch()
        try await start(app)
        #expect(wheel.begins == 1 && wheel.session?.flips == true && saved(app).flips && !saved(app).smooths && saved(app).wasAsked && asked == [question] && trust.requests == 0)
        #expect(isTicked(app) && running(app).map(\.buttons) == [["暂停"]])
        await app.pluginCenter.setComponent(id, on: false)
        #expect(wheel.session?.isGone == true && app.ledger.entries().isEmpty && menu(app) == nil && component(app) == nil)
    }
    @Test(arguments: [("只平滑", false, true), ("只反转方向", true, false), ("平滑和反转", true, true)]) func 首次询问选哪样_设置与裁决就是哪样_再开不问(_ title: String, _ flips: Bool, _ smooths: Bool) async throws {
        let app = try launch()
        wanted = title
        try await start(app)
        #expect(saved(app).flips == flips && saved(app).smooths == smooths && saved(app).wasAsked && !saved(app).isPaused)
        #expect(wheel.session?.decision == ScrollDecision(flip: flips ? [.vertical, .horizontal] : [], animate: smooths) && isTicked(app))
        await app.pluginCenter.setComponent(id, on: false)
        try await start(app)
        #expect(asked == [question] && wheel.begins == 2)
        try await app.runtime.disable([id])
    }
    @Test func 首次询问点取消_不打开_下次再问() async throws {
        let app = try launch()
        wanted = nil
        #expect(await !app.pluginCenter.open([id]))
        #expect(!app.runtime.isOn(id) && component(app) == nil && wheel.begins == 0 && trust.requests == 0 && MouseScrollSettings.saved(in: app.vault.preferences(id, version: 1)) == nil)
        wanted = "只平滑"
        try await start(app)
        #expect(asked == [question, question] && saved(app).smooths)
        try await app.runtime.disable([id])
    }
    /// 只能反转那时存下的：开着反转，没问过。
    @Test func 以前只反转的人_不出询问_保持只反转() async throws {
        let app = try launch()
        MouseScrollSettings.update(in: app.vault.preferences(id, version: 1)) { $0.flips = true }
        try await start(app)
        #expect(asked.isEmpty && saved(app).flips && !saved(app).smooths && wheel.session?.decision == ScrollDecision(flip: [.vertical, .horizontal]))
        try await app.runtime.disable([id])
    }
    @Test func 菜单点一下暂停_再点恢复_反转方向没变() async throws {
        let app = try launch()
        try await start(app)
        try await click(app)
        #expect(wheel.session?.isGone == true && !isTicked(app) && saved(app).flips && saved(app).isPaused && running(app).isEmpty)
        try await click(app)
        #expect(await eventually { self.state(app) == .running })
        #expect(wheel.begins == 2 && isTicked(app) && saved(app).flips && !saved(app).isPaused && trust.requests == 0 && failures.isEmpty)
        try await app.runtime.disable([id])
    }
    @Test func 正在运行页点暂停也一样() async throws {
        let app = try launch()
        try await start(app)
        try await running(app)[0].press()
        #expect(await eventually { self.wheel.session?.isGone == true } && saved(app).isPaused && !isTicked(app))
        try await app.runtime.disable([id])
    }
    @Test(arguments: [false, true]) func 重新打开应用后照上次的样子_没有请求授权(_ isPaused: Bool) async throws {
        let first = try launch()
        try await start(first)
        if isPaused { try await click(first) }
        #expect(await first.prepareToQuit() == nil && first.ledger.entries().isEmpty && wheel.session?.isGone == true)
        let begins = wheel.begins, again = try launch()
        #expect(await eventually { self.component(again) != nil && again.center.sessions.isEmpty })
        if isPaused { for _ in 0..<50 { await Task.yield() } } else { #expect(await eventually { self.state(again) == .running }) }
        #expect(wheel.begins == begins + (isPaused ? 0 : 1) && isTicked(again) != isPaused && menu(again) != nil && trust.requests == 0)
        try await again.runtime.disable([id])
    }
    @Test func 反转关着时菜单和搜索里没有这一行() async throws {
        let app = try launch()
        try await start(app)
        try await page(app) { page in
            #expect(await eventually { page.texts.contains("反转方向") })
            // 键帽由设置区自己摆，只有一处。
            #expect(await eventually { page.texts.filter { $0 == "「调整鼠标滚动」的快捷键" }.count == 1 }, "\(page.texts)")
            page.elements.first { $0.label == "反转方向" && $0.role != NSAccessibility.Role.staticText.rawValue }?.press()
            #expect(await eventually { page.texts.contains("反转和平滑都关着，滚轮保持原样") })
        }
        #expect(await eventually { self.menu(app) == nil })
        #expect(CommandSource(center: app.center, shortcut: app.shortcut).rows("调整鼠标滚动").isEmpty)
        #expect(await eventually { self.wheel.session?.isGone == true } && running(app).isEmpty)
        try await app.runtime.disable([id])
    }

    // MARK: 长截图与录制

    /// 从菜单开始一次采集，停在准备条上；返回的动作把它取消，并等它结束。
    private func capture(_ action: ActionID, _ app: Composition) async throws -> () async -> Void {
        let prepared = live.prepared, task = try app.center.start(Invocation(action: action, source: .menu))
        #expect(await eventually { self.live.prepared == prepared + 1 })
        return { task.cancel(); _ = await task.value }
    }
    @Test func 长截图时只反转_余量清掉_菜单写明原因_结束后恢复平滑() async throws {
        let app = try launch()
        wanted = "平滑和反转"; trust.granted.insert(.screenCapture)
        try app.runtime.enable(["capture.scroll"])
        try await start(app)
        let clears = try #require(wheel.session?.clears)
        #expect(wheel.session?.decision.animate == true)
        let finish = try await capture("capture.scroll.start", app)
        #expect(wheel.session?.decision == ScrollDecision(flip: [.vertical, .horizontal]) && wheel.session?.clears == clears + 1)
        #expect(isTicked(app) && menu(app)?.row.badge?.stringValue == "长截图结束后继续")
        let line = try #require(running(app).first)
        #expect(running(app).count == 1 && line.detail == "长截图结束后继续" && line.buttons == ["暂停"])
        await finish()
        #expect(wheel.session?.decision == ScrollDecision(flip: [.vertical, .horizontal], animate: true) && wheel.begins == 1)
        #expect(isTicked(app) && menu(app)?.row.badge == nil && running(app).first?.detail != "长截图结束后继续")
        try await app.runtime.disable([id, "capture.scroll"])
    }
    @Test func 没开平滑时长截图_行尾不写原因() async throws {
        let app = try launch()
        trust.granted.insert(.screenCapture)
        try app.runtime.enable(["capture.scroll"])
        try await start(app)
        let clears = wheel.session?.clears, finish = try await capture("capture.scroll.start", app)
        #expect(wheel.session?.flips == true && wheel.session?.clears == clears && isTicked(app) && menu(app)?.row.badge == nil)
        await finish()
        try await app.runtime.disable([id, "capture.scroll"])
    }
    @Test(arguments: [("record.video", "record.video.start"), ("record.gif", "record.gif.start")] as [(ComponentID, ActionID)]) func 录制时照常平滑(_ recorder: ComponentID, _ action: ActionID) async throws {
        let app = try launch()
        wanted = "平滑和反转"; trust.granted.insert(.screenCapture)
        try app.runtime.enable([recorder])
        try await start(app)
        let clears = wheel.session?.clears, finish = try await capture(action, app)
        #expect(app.center.sessions.contains { $0.component == recorder } && wheel.session?.decision == ScrollDecision(flip: [.vertical, .horizontal], animate: true))
        #expect(wheel.session?.clears == clears && menu(app)?.row.badge == nil)
        await finish()
        try await app.runtime.disable([id, recorder])
    }
    @Test func 平滑停了_常驻那条还在_菜单仍打勾_按钮有用() async throws {
        let app = try launch()
        wanted = "只平滑"
        try await start(app)
        wheel.report(.passthrough(.post))
        // 「正在运行」页把要处理的排在常驻的前面。
        #expect(running(app).map(\.buttons) == [["打开系统设置"], ["暂停"]] && running(app).first?.detail == "平滑停了，系统没有放行" && isTicked(app))
        try await #require(running(app).first).press()
        #expect(await eventually { self.trust.opened == [.accessibility] })
        wheel.report(.passthrough(.clock))
        #expect(running(app).map(\.buttons) == [["重新开始"], ["暂停"]] && running(app).first?.detail == "平滑停了，方向不受影响" && isTicked(app))
        try await #require(running(app).first).press()
        #expect(await eventually { self.state(app) == .running } && wheel.begins == 2 && running(app).count == 1 && failures.isEmpty)
        try await app.runtime.disable([id])
    }

    @Test func 服务没说就不说平滑停了_说了才有_好了就消失() async throws {
        let app = try launch()
        wanted = "平滑和反转"
        try await start(app)
        #expect(running(app).map(\.buttons) == [["暂停"]] && isTicked(app))
        wheel.report(.passthrough(.mark))
        #expect(running(app).map(\.buttons) == [["重新开始"], ["暂停"]] && running(app).first?.detail == "平滑停了，方向不受影响" && isTicked(app))
        wheel.report(.running)
        #expect(running(app).map(\.buttons) == [["暂停"]] && isTicked(app) && wheel.begins == 1)
        try await app.runtime.disable([id])
    }

    // MARK: 没有正常退出

    /// 装配好，等启动后的那次恢复做完。
    private func relaunch() async throws -> Composition {
        let app = try launch()
        #expect(await eventually { self.component(app) != nil && app.center.sessions.isEmpty })
        for _ in 0..<50 { await Task.yield() }
        return app
    }
    @Test func 一次没有正常退出_直接恢复_连续两次先不开始_点继续后开始_正常关闭后清零() async throws {
        do {
            let app = try launch()
            try await start(app)
            #expect(saved(app).crashes == 1)
            wheel.die()
        }
        do {
            let app = try await relaunch()
            #expect(state(app) == .running && wheel.begins == 2 && isTicked(app) && running(app).map(\.buttons) == [["暂停"]])
            wheel.die()
        }
        let app = try await relaunch()
        #expect(wheel.begins == 2 && wheel.session == nil && menu(app) != nil && !isTicked(app) && failures.isEmpty)
        #expect(running(app).map(\.buttons) == [["继续"]] && running(app).first?.detail == "连续两次没有正常退出，先不调整滚动")
        try await page(app) { page in
            #expect(await eventually { page.texts.contains("连续两次没有正常退出，先不调整滚动") }, "\(page.texts)")
        }
        try await #require(running(app).first).press()
        #expect(await eventually { self.state(app) == .running } && wheel.begins == 3 && isTicked(app) && running(app).map(\.buttons) == [["暂停"]])
        #expect(await app.prepareToQuit() == nil && saved(app).crashes == 0 && app.ledger.entries().isEmpty)
        // 正常退出以后，从头数起。
        let again = try await relaunch()
        #expect(state(again) == .running && saved(again).crashes == 1)
        await again.pluginCenter.setComponent(id, on: false)
        #expect(saved(again).crashes == 0)
    }
    @Test func 恢复模式里没有会话_次数不变() async throws {
        do {
            let app = try launch()
            try await start(app)
            wheel.die()
        }
        let app = try launch(recovering: true)
        for _ in 0..<50 { await Task.yield() }
        #expect(component(app) == nil && wheel.begins == 1 && saved(app).crashes == 1 && menu(app) == nil)
        try await page(app) { _ in for _ in 0..<50 { await Task.yield() } }
        #expect(component(app) == nil && wheel.begins == 1 && saved(app).crashes == 1)
        #expect(await app.prepareToQuit() == nil && saved(app).crashes == 1)
    }

    // MARK: 同类工具

    @Test func 有同类时设置页单独一条_暂停时两条都在_关掉它就没有() async throws {
        let app = try launch(), line = "「甲工具」等 2 个应用可能也在改滚动。方向或手感不对时，先关掉其中一个。"
        try await start(app)
        wheel.others = ["甲工具", "乙工具"]
        try await click(app)
        try await page(app) { page in
            #expect(await eventually { page.texts.contains(line) && page.texts.contains("已暂停") }, "\(page.texts)")
        }
        wheel.others = []
        try await page(app) { page in
            #expect(await eventually { page.texts.contains("已暂停") } && !page.texts.contains(line))
        }
        try await app.runtime.disable([id])
    }

    // MARK: 授权

    /// 权限名跟系统版本走，不写死。
    private var warning: String { "鼠标需要「\(Permission.accessibility.shortName)」权限" }

    @Test func 没授权也照开_显示现有的缺权限写法_菜单那一行还在() async throws {
        let app = try launch()
        trust.granted = []
        try await enable(app)
        #expect(trust.requests == 1 && wheel.begins == 0 && menu(app) != nil && !isTicked(app) && running(app).isEmpty && app.runtime.isOn(id))
        try await page(app) { page in
            #expect(await eventually { page.texts.contains(self.warning) }, "\(page.texts)")
            #expect(page.texts.filter { $0 == warning }.count == 1)      // 宿主画了，设置区不再画一遍
            try press("去允许「\(Permission.accessibility.shortName)」", page)
            #expect(await eventually { self.trust.opened == [.accessibility] })
            trustChanged(app, to: true); app.pluginCenter.permissionsChanged()      // 正式的在回到本应用时读一次
            #expect(await eventually { !page.texts.contains(self.warning) && self.state(app) == .running })
        }
        #expect(wheel.begins == 1 && trust.requests == 1)
        try await app.runtime.disable([id])
    }
    @Test func 开着时授权被撤_菜单点一下能暂停_没有请求授权() async throws {
        let app = try launch()
        try await start(app)
        trust.granted = []
        try await click(app)
        #expect(wheel.session?.isGone == true && saved(app).isPaused && trust.requests == 0 && failures.isEmpty)
        try await app.runtime.disable([id])
    }
    @Test func 停着又没授权_点一下请求一次_不再弹第二次() async throws {
        let app = try launch()
        try await start(app)
        try await click(app)
        trustChanged(app, to: false)
        try await click(app)
        #expect(trust.requests == 1 && wheel.begins == 1 && failures.isEmpty && asked == [question] && menu(app) != nil && !saved(app).isPaused)
        // 用户去系统设置给了，自己就开始。
        trustChanged(app, to: true)
        #expect(await eventually { self.state(app) == .running } && wheel.begins == 2 && isTicked(app))
        try await app.runtime.disable([id])
    }
    @Test func 授权了系统仍没有放行_打开系统设置真的打开_菜单不打勾() async throws {
        let app = try launch()
        wheel.opening = [.starting, .refused(.blocked)]
        try await enable(app)
        #expect(await eventually { self.running(app).first?.detail == "系统没有放行" })
        #expect(running(app).map(\.buttons) == [["打开系统设置"]] && menu(app) != nil && !isTicked(app))
        try await running(app)[0].press()
        #expect(await eventually { self.trust.opened == [.accessibility] })
        try await page(app) { page in
            #expect(await eventually { page.texts.contains("系统没有放行，在系统设置里把 Popdo 关掉再打开") }, "\(page.texts)")
            try press("打开系统设置", page)
            #expect(await eventually { self.trust.opened.count == 2 })
        }
        #expect(trust.requests == 0)
        try await app.runtime.disable([id])
    }
    @Test func 只放行了部分应用_没有去允许_改成全部后一次通知就恢复() async throws {
        let app = try launch(), line = "要对全部应用放行，在系统设置里允许 Popdo 控制全部应用"
        wheel.opening = [.starting, .refused(.partial)]
        try await enable(app)
        #expect(await eventually { self.running(app).first?.detail == "要对全部应用放行" })
        #expect(running(app).map(\.buttons) == [["打开系统设置"]] && !isTicked(app))
        try await running(app)[0].press()
        #expect(await eventually { self.trust.opened == [.accessibility] })
        try await page(app) { page in
            #expect(await eventually { page.texts.contains(line) }, "\(page.texts)")
            #expect(!page.texts.contains { $0.hasPrefix("去允许") } && !page.texts.contains(warning))
            try press("打开系统设置", page)
            #expect(await eventually { self.trust.opened.count == 2 })
            // 宿主的答复一直是真。
            wheel.opening = [.starting, .running]
            trustChanged(app, to: true)
            #expect(await eventually { self.state(app) == .running && !page.texts.contains(line) })
        }
        #expect(isTicked(app) && wheel.begins == 2 && trust.requests == 0)
        try await app.runtime.disable([id])
    }

    // MARK: 收尾

    @Test func 收不了尾时报释放失败_重试成功后消失() async throws {
        let app = try launch(), center = app.pluginCenter
        center.start(); defer { center.stop() }      // 界面开着时才跟着变
        try await start(app)
        wheel.session?.finishes = false
        await center.setComponent(id, on: false)
        guard case .releaseFailed = center.row(id)?.state else { Issue.record("\(String(describing: center.row(id)?.state))"); return }
        // 滚轮已经还给系统，只是线程还没退出。
        #expect(wheel.session?.isCancelled == true && !app.ledger.entries(of: id).isEmpty && running(app).count == 1)
        wheel.session?.finishes = true
        await center.retryRelease(id)
        #expect(center.row(id)?.state == .off && app.ledger.entries().isEmpty && running(app).isEmpty)
    }
    @Test func 重置设置_清除数据时都先收尾_账本为空() async throws {
        let app = try launch(), center = app.pluginCenter
        try await start(app)
        let first = wheel.session
        await center.resetPreferences(id)
        #expect(first?.isGone == true && !app.vault.hasSaved(id) && app.runtime.isOn(id))
        // 回到默认就是两项都关，不替他再打开。
        #expect(await eventually { self.component(app) != nil && app.center.sessions.isEmpty } && wheel.begins == 1 && menu(app) == nil && app.ledger.entries().isEmpty)
        MouseScrollSettings.update(in: app.vault.preferences(id, version: 1)) { $0.flips = true }
        _ = try await app.center.start(Invocation(action: "mouse.scroll.sync", source: .settings)).value.get()
        #expect(await eventually { self.state(app) == .running })
        let second = wheel.session
        try await app.runtime.stop([id])      // 清除数据走的就是这一步
        #expect(second?.isGone == true && app.ledger.entries().isEmpty && component(app) == nil)
    }
}
