import AppKit
import AVFoundation
import CommandRouting
import Contracts
import Foundation
import Speech
import SwiftUI
@testable import Popdo
import Testing

/// 录制：收到「结束」才返回，取消即停。
@MainActor private final class Recorder: Component {
    static var log: [String] = [], reportsStart = true, stalls = false
    nonisolated static let manifest = ComponentManifest(id: "demo.recorder", title: "录制", enabledByDefault: true, actions: [
        ActionDescriptor(id: "demo.record", title: "录屏", symbol: "record.circle", onRepeat: .reveal, controls: [.pause, .resume, .finish]),
        ActionDescriptor(id: "demo.stop", title: "停止录屏", symbol: "stop.circle", role: .control(.finish)),
        ActionDescriptor(id: "demo.listen", title: "听写", symbol: "mic", controls: [.reveal]),
    ])
    private var calls: [InvocationID: (call: Invocation, finish: AsyncStream<Void>.Continuation)] = [:]
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        let (finished, finish) = AsyncStream<Void>.makeStream()
        calls[call.id] = (call, finish)
        if Self.reportsStart { call.report(SessionStatus("录制中", fraction: 0.4)) }
        for await _ in finished { Self.log.append("saved"); return .empty }
        Self.log.append("cancelled")
        throw .cancelled
    }
    func control(_ control: SessionControl, session: InvocationID) {
        Self.log.append("\(control)")
        switch control {
        case .finish: if !Self.stalls { calls[session]?.finish.yield() }   // stalls：收尾卡住
        case .pause: calls[session]?.call.report(SessionStatus("已暂停", paused: true))
        default: break
        }
    }
    func shutdown() async throws(ActionError) {}
}

/// 像贴图：藏着几样东西，点一下全部显示。
@MainActor private final class Holder: Component {
    static var count = 0, isStopping = false
    nonisolated static let manifest = ComponentManifest(id: "demo.holder", title: "收纳", enabledByDefault: true, actions: [
        ActionDescriptor(id: "demo.hide", title: "隐藏"), ActionDescriptor(id: "demo.show", title: "显示隐藏的", role: .whileLive),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    var holdings: [Holding] { Self.count == 0 ? [] : [Holding(title: "显示隐藏的", symbol: "eye.slash", count: Self.count, action: "demo.show")] }
    func availability(of action: ActionID) -> ActionError? { action == "demo.show" && (Self.isStopping || Self.count == 0) ? .stale : nil }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { if call.action == "demo.show" { Self.count = 0 }; return .empty }
    func shutdown() async throws(ActionError) {}
}

@MainActor @Suite(.serialized, .ownsScreen) struct 菜单里的活动任务 {
    let center = CommandRouter.stub(Recorder.self)
    init() { Recorder.log = []; Recorder.reportsStart = true; Recorder.stalls = false }
    /// 打开一次菜单，返回其中的项目。
    func open(_ menu: StatusMenu) throws -> NSMenu { let items = try #require(menu.item.menu); menu.menuNeedsUpdate(items); return items }

    @Test func 排在最前_带状态_可暂停可停止() async throws {
        let menu = StatusMenu(center: center, shortcut: { _ in nil }); defer { menu.remove() }
        var items = try open(menu)
        #expect(items.titles == ["全部工具"] && items.tools?.titles == ["听写", "录屏"])   // 没有活动任务就没有这一段，也没有可停的
        let task = try center.start(Invocation(action: "demo.record", source: .hotkey))
        #expect(await eventually { center.sessions.first?.status != nil })
        items = try open(menu)
        #expect(items.titles == ["录屏 录制中 · 40%", "暂停录屏", "停止录屏", "-", "全部工具"])
        #expect(items.tools?.titles == ["听写"])                           // 录屏和它的停止都在上面了，不重复
        #expect(items.entries.allSatisfy { $0.image != nil && $0.subtitle == nil && $0.indentationLevel == 0 })
        try items.choose("暂停录屏")
        items = try open(menu)
        #expect(items.titles == ["录屏 已暂停", "继续录屏", "停止录屏", "-", "全部工具"])
        try items.choose("录屏 已暂停")                                   // 点状态行回到它的界面
        try items.choose("停止录屏")
        #expect(await task.value.isSuccess && Recorder.log == ["pause", "reveal", "finish", "saved"])
        #expect(try open(menu).titles == ["全部工具"])
    }

    @Test func 两个任务同时进行_各成一段_标题分得清停的是哪个() async throws {
        let menu = StatusMenu(center: center, shortcut: { _ in nil }); defer { menu.remove() }
        let listen = try center.start(Invocation(action: "demo.listen", source: .menu))
        #expect(await eventually { center.sessions.first?.status != nil })
        #expect(try open(menu).tools?.titles == ["录屏"])                 // 听写能另开一个，但已是活动行，同样不重复
        let record = try center.start(Invocation(action: "demo.record", source: .menu))
        #expect(await eventually { center.sessions.count == 2 && center.sessions.allSatisfy { $0.status != nil } })
        #expect(try open(menu).titles == ["听写 录制中 · 40%", "取消听写", "-", "录屏 录制中 · 40%", "暂停录屏", "停止录屏"])   // 都在上面了，没有剩下的可列
        try open(menu).choose("取消听写")
        #expect(await !listen.value.isSuccess && center.sessions.map(\.action.id) == ["demo.record"])
        #expect(try open(menu).tools?.titles == ["听写"])
        try open(menu).choose("停止录屏")
        #expect(await record.value.isSuccess)
    }

    @Test func 正在保持的状态各占一行_带数量_组件正在停止时不列() async throws {
        let center = CommandRouter.stub(Holder.self), menu = StatusMenu(center: center, shortcut: { _ in nil }); defer { menu.remove() }
        Holder.count = 3
        #expect(try open(menu).titles == ["全部工具"])                    // 没有实例就不问，也不为此创建
        _ = try await center.start(Invocation(action: "demo.hide", source: .menu)).value.get()
        let items = try open(menu)
        #expect(items.titles == ["显示隐藏的", "-", "全部工具"] && items.items[0].badge?.itemCount == 3 && items.items[0].image != nil)
        #expect(items.tools?.titles == ["隐藏"])
        Holder.isStopping = true; defer { Holder.isStopping = false }
        #expect(try open(menu).titles == ["全部工具"])
        Holder.isStopping = false
        try open(menu).choose("显示隐藏的")
        #expect(await eventually { Holder.count == 0 })
        #expect(try open(menu).titles == ["全部工具"])
    }

    @Test func 停止之后菜单给出取消_卡在收尾也能中止() async throws {
        let menu = StatusMenu(center: center, shortcut: { _ in nil }); defer { menu.remove() }
        Recorder.stalls = true
        let task = try center.start(Invocation(action: "demo.record", source: .menu))
        #expect(await eventually { center.sessions.first?.status != nil })
        try open(menu).choose("停止录屏")
        let items = try open(menu)
        #expect(items.titles.prefix(3) == ["录屏 正在收尾", "取消录屏", "-"])
        #expect(center.sessions.count == 1 && Recorder.log == ["finish"])
        try items.choose("取消录屏")
        #expect(await !task.value.isSuccess && Recorder.log == ["finish", "cancelled"] && center.sessions.isEmpty)
    }

    @Test func 留在屏幕上的旧菜单不能停止新任务() async throws {
        let menu = StatusMenu(center: center, shortcut: { _ in nil }); defer { menu.remove() }
        let old = try center.start(Invocation(action: "demo.record", source: .menu))
        #expect(await eventually { center.sessions.first?.status != nil })
        let stale = try open(menu), stop = try #require(stale.titles.firstIndex(of: "停止录屏"))
        let item = stale.items[stop]
        center.cancel(try #require(center.sessions.first).id); _ = await old.value
        let new = try center.start(Invocation(action: "demo.record", source: .menu))
        #expect(await eventually { center.sessions.first?.status != nil })
        _ = item.target?.perform(item.action, with: item)
        #expect(Recorder.log == ["cancelled"] && center.sessions.count == 1)
        _ = try center.start(Invocation(action: "demo.stop", source: .menu))
        #expect(await new.value.isSuccess && Recorder.log == ["cancelled", "finish", "saved"])
    }

    @Test func 还没开始的只能取消_不支持结束的也是取消() async throws {
        let menu = StatusMenu(center: center, shortcut: { _ in nil }); defer { menu.remove() }
        Recorder.reportsStart = false
        let preview = try center.start(Invocation(action: "demo.record", source: .menu))
        let items = try open(menu)
        #expect(items.titles.prefix(3) == ["录屏 尚未开始", "取消录屏", "-"])
        try items.choose("取消录屏"); #expect(await !preview.value.isSuccess)
        Recorder.reportsStart = true
        let listening = try center.start(Invocation(action: "demo.listen", source: .menu))
        #expect(await eventually { center.sessions.first?.status != nil })
        try open(menu).choose("取消听写"); #expect(await !listening.value.isSuccess && !Recorder.log.contains("finish"))
    }

    @Test func 菜单和发起它的面板都没了_仍能从搜索停止() async throws {
        let menu = StatusMenu(center: center, shortcut: { _ in nil })
        try open(menu).choose("录屏")
        #expect(await eventually { center.sessions.first?.status != nil })
        menu.remove()
        let panel = SearchPanel(center: center, sources: [CommandSource(center: center, shortcut: { _ in nil })]); defer { panel.dismiss() }
        panel.present()
        try #require(panel.field.currentEditor() as? NSTextView).insertText("停止", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(panel.model.rows.map(\.item.title) == ["停止录屏"] && panel.model.selected?.item.origin == "测试")
        press(36, "\r", in: panel)
        #expect(await eventually { center.sessions.isEmpty && Recorder.log == ["finish", "saved"] })
        panel.present(); #expect(!panel.model.rows.contains { $0.item.title == "停止录屏" })
    }
}
extension Result { fileprivate var isSuccess: Bool { if case .success = self { true } else { false } } }

/// 需要从未授予的权限。
@MainActor private final class Asking: Component {
    nonisolated static let reason = "自动测试授权说明，会立即消失", speech = "自动测试另一项授权说明，会立即消失"
    static var performed = 0
    nonisolated static let manifest = ComponentManifest(id: "demo.asking", title: "授权", enabledByDefault: true, actions: [
        ActionDescriptor(id: "asking.go", title: "执行", permissions: [.microphone]),
        ActionDescriptor(id: "asking.again", title: "再执行", permissions: [.microphone]),
        ActionDescriptor(id: "asking.speech", title: "听写", permissions: [.speechRecognition]),
        ActionDescriptor(id: "asking.capture", title: "采集", permissions: [.screenCapture]),
    ], permissions: [.microphone: reason, .speechRecognition: speech, .screenCapture: reason])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { Self.performed += 1; return .empty }
    func shutdown() async throws(ActionError) {}
}

/// 只查状态，不弹窗。
@MainActor @Suite struct 授权状态 {
    @Test func 系统说得出是否问过就以它为准_说不出的看自己记的() {
        let defaults = UserDefaults.fresh
        var answered = false
        let permissions = SystemPermissions(system: .init(isGranted: { _ in false }, request: { _ in false },
                                                          wasAsked: { $0 == .microphone ? answered : nil }), defaults: defaults, focus: FakeDesk().focus, open: { _ in })
        for permission in [Permission.microphone, .screenCapture] { defaults.set(true, forKey: "host.askedPermission.\(permission)") }
        #expect(!permissions.wasAsked(.microphone) && permissions.wasAsked(.screenCapture) && !permissions.wasAsked(.accessibility))
        for permission in [Permission.microphone, .screenCapture] { defaults.removeObject(forKey: "host.askedPermission.\(permission)") }
        answered = true
        #expect(permissions.wasAsked(.microphone) && !permissions.wasAsked(.screenCapture))
    }

    @Test func 真实查询里麦克风与语音识别由系统说() {
        let system = SystemPermissions.System.real, speech = SFSpeechRecognizer.authorizationStatus()
        #expect(Permission.allCases.filter { system.wasAsked($0) != nil } == [.microphone, .speechRecognition])
        #expect(system.wasAsked(.microphone) == (AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined))
        #expect(system.wasAsked(.speechRecognition) == (speech != .notDetermined) && system.isGranted(.speechRecognition) == (speech == .authorized))
    }

    @Test func 语音识别_受限按没给_也不算没问过() {
        let all: [SFSpeechRecognizerAuthorizationStatus] = [.notDetermined, .denied, .restricted, .authorized]
        #expect(all.map(SystemPermissions.isGranted) == [false, false, false, true])
        #expect(all.map(SystemPermissions.wasAnswered) == [false, true, true, true])
    }
}

@MainActor @Suite(.serialized, .ownsScreen) final class 授权提示 {
    let desk = FakeDesk(), defaults: UserDefaults, permissions: SystemPermissions, center: CommandRouter, actionFocus: ActionFocus
    private(set) var opened: [URL] = [], failures: [ActionError] = []
    var granted: Set<Permission> = []
    /// 向系统请求的那一刻要做的事；一律当作没有允许。
    var onSystemRequest: (Permission) async -> Void = { _ in }
    /// 系统记着的麦克风答复。
    var isMicrophoneAnswered = false
    init() {
        defaults = .fresh
        @MainActor final class Box { weak var suite: 授权提示? }
        let box = Box()
        permissions = SystemPermissions(system: .init(isGranted: { box.suite?.granted.contains($0) == true },
                                                      request: { await box.suite?.onSystemRequest($0); return false },
                                                      wasAsked: { $0 == .microphone ? box.suite?.isMicrophoneAnswered : nil }),
                                        defaults: defaults, focus: desk.focus, open: { box.suite?.opened.append($0) })
        center = .stub(Asking.self, permissions: permissions)
        actionFocus = ActionFocus(center: center, focus: desk.focus)
        Asking.performed = 0
        box.suite = self
        center.onFailure = { [unowned self] in
            failures.append($1)
            FailureNotice.show($0, $1, catalog: center.catalog, permissions: permissions, openPlugins: {}, focus: desk.focus)
        }
    }
    func run(_ action: ActionID = "asking.go") throws -> Task<Result<Content, ActionError>, Never> { try center.start(Invocation(action: action, source: .menu)) }

    @Test func 拒绝后只有一个窗_焦点交还() async throws {
        let task = try run()
        try await click("以后", in: Asking.reason)
        #expect(await task.value.failure == .needsPermission(.microphone) && failures.isEmpty && opened.isEmpty && Asking.performed == 0)
        #expect(await eventually { desk.given == [desk.a] } && !desk.focus.isListening)
        #expect(sheets("麦克风").isEmpty)
    }

    @Test func 去系统设置后不再弹窗_也不抢回焦点() async throws {
        isMicrophoneAnswered = true                                       // 问过之后才指路去系统设置；自己没记过也一样
        let task = try run()
        try await click("打开系统设置", in: Asking.reason)
        #expect(await task.value.failure == .needsPermission(.microphone) && failures.isEmpty)
        #expect(opened.map(\.absoluteString) == ["x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"])
        #expect(!desk.focus.isListening && desk.given.isEmpty && sheets("麦克风").isEmpty)
    }

    @Test func 自己记着问过而系统还没问_仍由系统弹窗_不去系统设置() async throws {
        defaults.set(true, forKey: "host.askedPermission.microphone")
        let task = try run()
        try await click("继续", in: Asking.reason)
        #expect(await task.value.failure == .needsPermission(.microphone) && opened.isEmpty && failures.isEmpty)
    }

    @Test func 等系统答复时动作已取消_不再打开系统设置() async throws {
        isMicrophoneAnswered = true
        let (answers, answer) = AsyncStream<Void>.makeStream()
        defer { answer.finish(); cancelAll() }
        var asked = 0
        onSystemRequest = { _ in asked += 1; await Task { for await _ in answers { break } }.value }   // 取消打断不了系统的窗
        let task = try run()
        try await click("打开系统设置", in: Asking.reason)
        #expect(await eventually { asked == 1 })
        cancelAll()
        #expect(await task.value.failure == .cancelled)
        answer.yield()
        #expect(await eventually { !desk.focus.isListening } && opened.isEmpty)
    }

    @Test func 说明窗开着时另一个动作要同一权限_不叠第二个窗() async throws {
        defer { cancelAll() }                                             // 断言失败时也不把窗留在用户屏幕上
        let first = try run()
        #expect(await eventually { !sheets(Asking.reason).isEmpty })
        let second = try run("asking.again")
        // 先看它是否结束，不直接等：真叠了第二个窗时没人点，会一直等下去。
        try #require(await eventually { center.sessions.map(\.action.id) == ["asking.go"] })
        #expect(await second.value.failure == .needsPermission(.microphone))
        #expect(sheets(Asking.reason).count == 1 && failures.isEmpty)
        cancelAll()
        #expect(await first.value.failure == .cancelled)
        #expect(await eventually { sheets(Asking.reason).isEmpty })
    }
    func cancelAll() { center.sessions.forEach { center.cancel($0.id) } }

    @Test func 说明窗开着时另一个动作要别的权限_等前一个关掉再说明() async throws {
        defer { cancelAll() }
        let first = try run(), second = try run("asking.speech"), third = try run("asking.speech")
        #expect(await eventually { !sheets(Asking.reason).isEmpty })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(sheets(Asking.speech).isEmpty && center.sessions.count == 3)   // 都在等，没有当成拒绝
        center.cancel(try #require(center.sessions.last).id)              // 排队时可以取消，窗不会再出来
        #expect(await third.value.failure == .cancelled)
        try await click("以后", in: Asking.reason)
        #expect(await first.value.failure == .needsPermission(.microphone))
        try await click("以后", in: Asking.speech)
        #expect(await second.value.failure == .needsPermission(.speechRecognition) && failures.isEmpty)
        #expect(await eventually { sheets("自动测试").isEmpty && desk.given == [desk.a] } && Asking.performed == 0)
    }

    @Test func 排队期间那项权限已经给了_不再说明() async throws {
        defer { cancelAll() }
        let first = try run(), second = try run("asking.speech")
        #expect(await eventually { !sheets(Asking.reason).isEmpty })
        granted = [.speechRecognition]
        try await click("以后", in: Asking.reason)
        _ = await first.value
        try #require(await eventually { center.sessions.isEmpty })
        #expect(await second.value.failure == nil && Asking.performed == 1 && sheets(Asking.speech).isEmpty)
    }

    @Test func 首次授权先交还焦点再请求系统_结束时不再还一次() async throws {
        var givenWhenAsked: [NSRunningApplication]?
        onSystemRequest = { [unowned self] _ in givenWhenAsked = desk.given }
        let task = try run("asking.capture")
        #expect(await eventually { !sheets(Asking.reason).isEmpty } && desk.given.isEmpty)
        try await click("继续", in: Asking.reason)
        #expect(await task.value.failure == .needsPermission(.screenCapture) && failures.isEmpty && opened.isEmpty)
        #expect(givenWhenAsked == [desk.a] && desk.given == [desk.a] && !desk.focus.isListening)
    }

    /// 麦克风的系统窗要等用户答完才返回，这期间说明窗早已收起。
    @Test func 系统的窗还开着时又要同一权限_不重开说明窗也不再问() async throws {
        let (answers, answer) = AsyncStream<Void>.makeStream()
        defer { answer.finish(); cancelAll() }
        var asked = 0
        onSystemRequest = { _ in asked += 1; for await _ in answers { break } }
        let first = try run()
        try await click("继续", in: Asking.reason)
        #expect(await eventually { asked == 1 && sheets(Asking.reason).isEmpty })
        let second = try run("asking.again")
        try #require(await eventually { center.sessions.map(\.action.id) == ["asking.go"] })
        #expect(await second.value.failure == .needsPermission(.microphone) && asked == 1 && sheets(Asking.reason).isEmpty)
        answer.yield()
        #expect(await first.value.failure == .needsPermission(.microphone) && opened.isEmpty && failures.isEmpty)
    }

    @Test func 点过继续才算问过_查询不弹窗() async throws {
        #expect(!permissions.wasAsked(.screenCapture))
        var task = try run("asking.capture")
        try await click("以后", in: Asking.reason)
        _ = await task.value
        #expect(!permissions.wasAsked(.screenCapture))                   // 只看了说明，还没向系统请求
        task = try run("asking.capture")
        try await click("继续", in: Asking.reason)
        _ = await task.value
        #expect(permissions.wasAsked(.screenCapture) && !permissions.isGranted(.screenCapture) && !permissions.wasAsked(.accessibility))
        #expect(sheets("自动测试").isEmpty)
    }

    @Test func 首次授权时设置还开着_不交还() async throws {
        let settings = PopdoSettingsWindow(focus: desk.focus, autosaveName: "") { [SidebarEntry("a", "测试", symbol: "gear", section: .general) { EmptyView() }] }
        settings.present(); defer { settings.window?.close() }
        let task = try run("asking.capture")
        try await click("继续", in: Asking.reason)
        #expect(await task.value.failure == .needsPermission(.screenCapture) && desk.given.isEmpty)
    }

    @Test func 第一次只说用途_问过之后指路并带示意行() throws {
        let first = SystemPermissions.explanation(.screenCapture, reason: "用途", opensSettings: false)
        #expect(first.messageText == "允许录屏" && first.informativeText == "用途" && first.accessoryView == nil)
        #expect(first.buttons.map(\.title) == ["继续", "以后"] && first.buttons[1].keyEquivalent == "\u{1B}")
        let again = SystemPermissions.explanation(.screenCapture, reason: "用途", opensSettings: true)
        #expect(again.messageText == "允许录屏" && again.informativeText == "用途\n在「录屏与系统录音」里打开。")
        #expect(again.buttons.map(\.title) == ["打开系统设置", "以后"] && again.buttons[1].keyEquivalent == "\u{1B}")
        let sample = try #require(again.accessoryView)
        #expect(sample.accessibilityLabel() == "在系统设置里把 Popdo 的开关打开" && sample.hitTest(NSPoint(x: 200, y: 26)) == nil)
        for permission in Permission.allCases {
            let alert = SystemPermissions.explanation(permission, reason: "", opensSettings: true)
            #expect(alert.messageText == "允许\(permission.shortName)" && alert.informativeText == "在「\(permission.nameInSettings)」里打开。")
        }
    }

    @Test func 截图的授权说明就是清单里的用途() throws {
        let shot = try #require(Composition.plugins.flatMap(\.components).first { $0.id == "capture.shot" })
        let alert = SystemPermissions.explanation(.screenCapture, reason: try #require(shot.permissions[.screenCapture]), opensSettings: false)
        #expect(alert.informativeText == "截图时才读取屏幕")
    }

    @Test func 说明窗按Esc等于以后() async throws {
        defer { cancelAll() }
        let task = try run("asking.capture")
        try await answer(Asking.reason, 53, "\u{1B}")
        #expect(await task.value.failure == .needsPermission(.screenCapture) && !permissions.wasAsked(.screenCapture) && opened.isEmpty)
    }
}
extension Result { var failure: Failure? { if case .failure(let error) = self { error } else { nil } } }

/// 选完文件接着做事，做什么由测试决定。
@MainActor private final class Opener: Component {
    static var work: (Invocation) async throws(ActionError) -> Void = { _ throws(ActionError) in }
    nonisolated static let manifest = ComponentManifest(id: "demo.opener", title: "打开", enabledByDefault: true, actions: [
        ActionDescriptor(id: "opener.once", title: "打开图片"), ActionDescriptor(id: "opener.long", title: "持续", controls: [.finish]),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await Self.work(call); return .empty }
    func shutdown() async throws(ActionError) {}
}

/// 不显示窗口：窗口都是替身，看得见看不见由测试说了算。
@MainActor @Suite struct 窗口里再开窗口的焦点 {
    @Test(arguments: [false, true]) func 只有第一扇经过动作_两扇都关掉才交还(closesSecondFirst: Bool) {
        let desk = FakeDesk(), windows = [UnseenWindow(), UnseenWindow()]
        desk.windows = { windows }
        let action = desk.focus.hold()
        windows[0].isShown = true
        action.end()
        windows[1].isShown = true                                         // 编辑窗口里再开一扇，不经过动作
        let order = closesSecondFirst ? [1, 0] : [0, 1]
        windows[order[0]].close(); #expect(desk.given.isEmpty && desk.focus.isListening)
        desk.activate(desk.b); desk.activate(.current)
        windows[order[1]].close(); #expect(desk.given == [desk.b] && !desk.focus.isListening)
    }
}

@MainActor @Suite(.serialized, .ownsScreen) struct 动作期间的焦点 {
    let desk = FakeDesk(), center = CommandRouter.stub(Opener.self), actionFocus: ActionFocus
    init() { actionFocus = ActionFocus(center: center, focus: desk.focus) }
    func run(_ action: ActionID) async throws { _ = try await center.start(Invocation(action: action, source: .menu)).value.get() }
    /// 真实的文件面板，出现后立即取消。
    static func usePanel(_ focus: FocusKeeper) async {
        let panel = NSSavePanel(), task = Task { await Prompt.show(panel, focus: focus) }
        #expect(await eventually { panel.isVisible })
        task.cancel(); _ = await task.value
    }

    func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    @Test func 选完文件接着开窗口_中途不交还焦点_关掉窗口才交还() async throws {
        let window = makeWindow(); defer { window.close() }
        Opener.work = { [desk] _ throws(ActionError) in
            #expect(desk.focus.isListening)
            await Self.usePanel(desk.focus)
            #expect(desk.given.isEmpty)
            window.orderFront(nil)
        }
        try await run("opener.once")
        #expect(desk.given.isEmpty && window.isVisible)
        desk.activate(desk.b); desk.activate(.current)                    // 开着期间去过另一个应用
        window.close(); #expect(desk.given == [desk.b] && !desk.focus.isListening)
    }

    @Test func 先后留下两个窗口_全部关掉才交还() async throws {
        let windows = [makeWindow(), makeWindow()]; defer { windows.forEach { $0.close() } }
        for window in windows {
            Opener.work = { _ throws(ActionError) in window.orderFront(nil) }
            try await run("opener.once")
        }
        windows[0].close(); #expect(desk.given.isEmpty && desk.focus.isListening)
        windows[1].close(); #expect(desk.given == [desk.a] && !desk.focus.isListening)
    }

    @Test func 动作打开的窗口里又开一扇_先关原来那扇_全部关掉才交还() async throws {
        let first = makeWindow(), second = makeWindow(); defer { first.close(); second.close() }
        Opener.work = { _ throws(ActionError) in first.orderFront(nil) }
        try await run("opener.once")
        second.orderFront(nil)
        first.close(); #expect(desk.given.isEmpty && desk.focus.isListening)
        second.close(); #expect(desk.given == [desk.a] && !desk.focus.isListening)
    }

    @Test func 没有留下窗口就在结束时交还一次() async throws {
        Opener.work = { [desk] _ throws(ActionError) in await Self.usePanel(desk.focus); await Self.usePanel(desk.focus) }
        try await run("opener.once")
        #expect(desk.given == [desk.a] && !desk.focus.isListening)
    }

    // MARK: 搜索面板正在用时

    func makePanel() -> SearchPanel { SearchPanel(center: center, sources: [CommandSource(center: center, shortcut: { _ in nil })]) }
    func isTyping(in panel: SearchPanel) async -> Bool { await eventually { panel.isVisible && NSApp.keyWindow === panel } }

    @Test func 动作结束时搜索面板开着_不交还_收起后才还() async throws {
        let panel = makePanel(), gate = AsyncStream<Void>.makeStream(); defer { panel.dismiss() }
        Opener.work = { _ throws(ActionError) in for await _ in gate.stream {} }
        let task = try center.start(Invocation(action: "opener.once", source: .menu))
        panel.present(); try #require(await isTyping(in: panel))
        gate.continuation.finish(); _ = await task.value
        #expect(desk.given.isEmpty && panel.isVisible && NSApp.keyWindow === panel)
        panel.dismiss()
        #expect(await eventually { desk.given == [desk.a] } && !desk.focus.isListening)
    }

    @Test func 从面板执行动作_动作打开的窗口关掉才交还() async throws {
        let panel = makePanel(), window = makeWindow(); defer { panel.dismiss(); window.close() }
        Opener.work = { _ throws(ActionError) in panel.present() }
        try await run("opener.once"); try #require(await isTyping(in: panel))
        Opener.work = { _ throws(ActionError) in try? await Task.sleep(for: .milliseconds(20)); window.orderFront(nil) }
        try #require(panel.field.currentEditor() as? NSTextView).insertText("打开图片", replacementRange: NSRange(location: NSNotFound, length: 0))
        press(36, "\r", in: panel)
        #expect(await eventually { window.isVisible && center.sessions.isEmpty } && !panel.isVisible && desk.given.isEmpty)
        window.close(); #expect(desk.given == [desk.a] && !desk.focus.isListening)
    }

    @Test func 面板开着时用户点了别的应用_不再切回原应用() async throws {
        let panel = makePanel(); defer { panel.dismiss() }
        Opener.work = { _ throws(ActionError) in panel.present() }
        try await run("opener.once"); try #require(await isTyping(in: panel))
        panel.resignKey(); desk.activate(desk.b)                          // 先失去键盘，前台随后才变
        #expect(await eventually { !desk.focus.isListening } && desk.given.isEmpty && !panel.isVisible)
    }

    @Test func 设置最小化后打开搜索_面板留着_收起后才还() async throws {
        let shell = RecordingShell(), app = Composition(shell: shell, defaults: .fresh, permissions: NoPermissions(), focus: desk.focus)
        app.useSystemKeys()   // 打开设置就停在快捷键页，那一页会读系统快捷键
        let settings = app.makeSettings(autosaveName: "")
        let panel = SearchPanel(center: app.center, sources: []); defer { panel.dismiss(); settings.window?.close() }
        settings.present()
        let window = try #require(settings.window)
        window.miniaturize(nil); try #require(await eventually { window.isMiniaturized && !window.isVisible })
        shell.onCall = { panel.present() }
        _ = try await app.center.start(Invocation(action: "host.search", source: .menu)).value.get()
        #expect(await isTyping(in: panel) && desk.given.isEmpty)
        panel.dismiss()
        #expect(await eventually { desk.given == [desk.a] })
    }

    @Test func 失败时先提示再交还_中间不来回切() async throws {
        let text = "自动测试失败原因，会立即消失"
        center.onFailure = { [unowned center, desk] in FailureNotice.show($0, $1, catalog: center.catalog, permissions: NoPermissions(), openPlugins: {}, focus: desk.focus) }
        Opener.work = { _ throws(ActionError) in throw .failed(.internalError, text) }
        await #expect(throws: ActionError.self) { try await run("opener.once") }
        #expect(center.sessions.isEmpty && desk.focus.isListening && desk.given.isEmpty)
        try await click("关闭", in: text)
        #expect(await eventually { desk.given == [desk.a] } && !desk.focus.isListening)
    }

    @Test func 持续动作不占用() async throws {
        Opener.work = { [desk] _ throws(ActionError) in #expect(!desk.focus.isListening) }
        try await run("opener.long")
        #expect(desk.given.isEmpty)
    }

    @Test func 装配后宿主动作同样占用() async throws {
        let shell = RecordingShell(), app = Composition(shell: shell, defaults: .fresh, permissions: NoPermissions(), focus: desk.focus)
        shell.onCall = { [desk] in #expect(desk.focus.isListening) }
        _ = try await app.center.start(Invocation(action: "host.settings", source: .menu)).value.get()
        #expect(shell.calls == ["settings"] && !desk.focus.isListening && desk.given == [desk.a])
    }
}
