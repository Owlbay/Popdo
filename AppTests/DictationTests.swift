import AppKit
import CommandRouting
import Contracts
import ExternalRequests
import Hotkeys
import Look
@testable import MacToolkit
import Providers
import SpeechCommon
@testable import SpeechDictation
@testable import SpeechInsert
import SwiftUI
import Testing

/// 收音替身：由测试喂样本。
@MainActor private final class Capture: AudioCapture {
    private(set) var samples: (@Sendable ([Int16]) -> Void)?, stops = 0
    func start(device: String?, samples: @escaping @Sendable ([Int16]) -> Void, lost: @escaping @Sendable () -> Void) async throws(CaptureFailure) { self.samples = samples }
    func stop() async { if samples != nil { stops += 1 }; samples = nil }
}
/// 识别替身：由测试给最终结果。
@MainActor private final class Engine: SpeechEngine {
    final class Work: SpeechTask { func append(_ samples: [Int16]) {}; func finish() {}; func cancel() {} }
    let languages = ["zh-CN"]
    var support = SpeechSupport.ready, update: @MainActor (SpeechUpdate) -> Void = { _ in }, begun = 0
    func support(_ language: String) -> SpeechSupport { support }
    func begin(_ language: String, update: @escaping @MainActor (SpeechUpdate) -> Void) throws(ActionError) -> any SpeechTask { begun += 1; self.update = update; return Work() }
}
/// 只记下显示了什么，不开窗口。
@MainActor private final class Surface: PanelSurface {
    var send: (PanelCommand) -> Void = { _ in }, state = PanelState()
    func show(_ state: PanelState) { self.state = state }
    func bringForward() {}
    func keyReleased() async -> Bool { true }
}
/// 写进别的应用这一步只记账。
@MainActor private final class Target: TextInsertion {
    var block: InsertionBlock?, inserted: [String] = [], live = 0
    func capture() async -> InsertionTicket { live += 1; return InsertionTicket(appName: "文本编辑") }
    func check(_ ticket: InsertionTicket) async -> InsertionBlock? { block }
    func insert(_ text: String, into ticket: InsertionTicket) async throws(ActionError) -> InsertionOutcome { inserted.append(text); return .inserted }
    func discard(_ ticket: InsertionTicket) { live -= 1 }
}
/// 正在用的应用：先是文本编辑，由测试切走。读得到输入框，写进来只记账。
@MainActor private final class Desk: TextTargetProbe {
    private static let control = ElementRef(raw: "正文" as CFString)
    let isTrusted = true, canPostKeys = true, isSecureInputOn = false
    private(set) var front: FrontApp? = FrontApp(pid: 501, bundleID: "com.apple.TextEdit", name: "文本编辑"), reads = 0, writes = 0
    private var changed: (pid_t) -> Void = { _ in }
    func switchTo(_ app: FrontApp) { front = app; changed(app.pid) }
    func frontChanges(_ body: @escaping @MainActor (pid_t) -> Void) -> Subscription { changed = body; return Subscription { [weak self] in self?.changed = { _ in } } }
    func read(_ app: FrontApp) async -> Reading {
        reads += 1
        return .focus(Focus(window: ElementRef(raw: "窗口" as CFString), control: Self.control, role: "AXTextArea", caret: Caret(location: 3, count: 10), takesSelectedText: true, takesValue: true))
    }
    func caret(of control: ElementRef) async -> Caret? { Caret(location: 3, count: 10) }
    func setSelectedText(_ text: String, on control: ElementRef) async { writes += 1 }
    func type(_ pieces: [String], to pid: pid_t) { writes += 1 }
}
/// 内存里的系统注册表，由测试按下、松开。
@MainActor private final class Keys: HotkeyRegistrar {
    let reserved: Set<KeyCombo> = []
    private(set) var handlers: [KeyCombo: @MainActor (Bool) -> Void] = [:]
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) { handlers[combo] = handler }
    func unregister(_ combo: KeyCombo) { handlers[combo] = nil }
}
@MainActor private final class Grants: PermissionAccess {
    var granted: Set<Permission> = [.microphone, .speechRecognition], asked: Set<Permission> = []
    private(set) var requests: [Permission] = [], opened: [Permission] = []
    func isGranted(_ permission: Permission) -> Bool { granted.contains(permission) }
    func wasAsked(_ permission: Permission) -> Bool { asked.contains(permission) }
    func request(_ permission: Permission, reason: String) async -> Bool { requests.append(permission); asked.insert(permission); return false }
    func openSettings(_ permission: Permission) { opened.append(permission) }
}
/// 翻译组件的替身，只收下文字。
@MainActor private final class Translate: Component {
    static let manifest = ComponentManifest(id: "translate.panel", title: "翻译", enabledByDefault: false, actions: [
        ActionDescriptor(id: "translate.text", title: "翻译", symbol: "translate", accepts: [.text], entries: [.resultPanel]),
    ])
    static var calls: [(EntryID, String)] = []
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        if case .text(let text) = call.input { Self.calls.append((call.source, text)) }
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}

/// 正式的登记、路由、权限、快捷键中心、服务配置与发送边界接在一起走整条路。
/// 收音、识别、网络、确认框、写别的应用、剪贴板是替身，不显示任何窗口。
@MainActor @Suite(.serialized) final class 听写整路 {
    private static let key = KeyCombo(46, [.control, .command]), id = DictationComponent.manifest.id, start = DictationComponent.start
    private let folder = temporaryFolder(), shell = RecordingShell(), keys = Keys(), grants = Grants(), engine = Engine(), target = Target()
    private let wire = ProviderBench.Wire(), reviewer = ProviderBench.Reviewer(), board = NSPasteboard(name: .init("MacToolkitTests-\(UUID().uuidString)"))
    private let app: Composition
    private var surface = Surface(), captures: [Capture] = [], ticks: AsyncStream<Void>.Continuation?, fronts = 0, front: () -> Void = {}

    init() throws {
        Translate.calls = []
        let wire = wire, reviewer = reviewer, target = target, board = board
        let outside = Registration(services: { app in
            let center = ExternalCenter(directory: app.serviceRelay, transport: wire, reviewer: reviewer)
            app.serviceDirectory = app.providers.source
            app.providers.connect(center, as: app.ledger.host)
            app.capabilities.register(.external) { center.client(for: $0) }
            app.capabilities.register(.providers) { [providers = app.providers] _ in providers }
            app.capabilities.register(.clipboard) { SystemClipboard(owner: $0, pasteboard: board) }
            app.capabilities.register(.textInsertion) { _ in target }
        })
        let registrations: [Registration] = [.hostData, .hostSettings, .hostDialogs, .hostPermissions, .hostShortcuts, .hostServices, .microphone, outside, .speechDictation, .speechExternal,
                                             Registration(plugin: "translate", components: [Translate.self])]
        app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"),
                          permissions: grants, registrar: keys, secrets: ProviderBench.Drawer(), registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        // 已在浮条上交代过的失败不再弹窗，走的是正式的失败出口。
        app.dialogs.present = { alert, _ in Issue.record("不该弹窗：\(alert.messageText)"); return .cancel }
    }
    isolated deinit { board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }

    // MARK: 工具

    /// 开启并把外界换成替身。每次重开都是新实例。
    private func enable() throws {
        try app.runtime.enable([Self.id])
        let (instance, _) = try app.runtime.activate(Self.id)
        surface = Surface()
        (instance as! DictationComponent).environment = DictationEnvironment(
            capture: { [unowned self] in captures.append(Capture()); return captures.last! }, engine: engine,
            ticks: { [unowned self] in let (stream, out) = AsyncStream<Void>.makeStream(); ticks = out; return stream },
            wait: { try? await Task.sleep(for: $0) }, preferredLanguages: { ["zh-Hans-CN"] },
            frontChanges: { [unowned self] in fronts += 1; front = $0; return Subscription { [weak self] in self?.fronts -= 1 } }, surface: { [surface] in surface })
    }
    private func bind(hold: Bool) throws { try app.hotkeys.bind(Self.start, to: HotkeyBinding(Self.key, hold: hold)) }
    private func press(_ isDown: Bool) { keys.handlers[Self.key]?(isDown) }
    private var state: PanelState { surface.state }
    private var tip: Tip? { if case .notice(let tip, _) = state.strip { tip } else { nil } }
    private var listening: PanelState.Listening? { if case .listening(let state) = state.strip { state } else { nil } }
    private var isIdle: Bool { app.center.sessions.isEmpty }
    private var held: [String] { app.ledger.entries(of: Self.id).map(\.label) }
    private var copied: String? { board.string(forType: .string) }
    /// 等第 `count` 次收音打开，喂一秒样本。
    private func speak(_ count: Int = 1) async throws {
        try #require(await eventually { self.captures.count == count && self.captures.last?.samples != nil }, "\(captures.count) \(state.strip)")
        captures.last?.samples?(Array(repeating: 8000, count: 16_000))
        try #require(await eventually { self.listening != nil })
    }
    private func menu() -> [String] {
        let menu = NSMenu()
        MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime).menuNeedsUpdate(menu)
        return (menu.items + menu.items.flatMap { $0.submenu?.items ?? [] }).map(\.title)
    }
    private func dictate(_ text: String) async throws {
        let count = captures.count
        try app.center.start(Invocation(action: Self.start, source: .menu))
        try await speak(count + 1)
        surface.send(.stop)
        try #require(await eventually { if case .transcribing = self.state.strip { true } else { false } })
        engine.update(.final(text))
        try #require(await eventually { self.isIdle && self.state.review?.text.contains(text) == true })
    }
    /// 加一个测过的 whisper.cpp 并设为首选。
    private func addService(tested: Bool = true) async throws -> ServiceID {
        wire.reply.text = #"{"text":"周四下午三点交付"}"#
        var draft = ProviderDraft(.whisper, for: .transcribe)
        draft.values[.address] = "http://127.0.0.1:8080"
        if tested { draft.test = await app.providers.test(draft) }
        let id = try await app.providers.save(draft)
        if tested { try app.providers.setPreferred(id, for: .transcribe) }
        return id
    }

    // MARK: 三条整路

    @Test func 按住说话_松开收尾_改过再复制() async throws {
        try enable(); try bind(hold: true)
        press(true)
        try await speak()
        #expect(listening?.isHold == true && listening?.key == Self.key.displayText)
        #expect(menu().first?.wholeMatch(of: /听写 \d\d:\d\d/) != nil && menu().dropFirst().first == "停止听写")
        press(false)
        #expect(await eventually { self.app.center.sessions.first?.isFinishing == true })
        #expect(menu().starts(with: ["听写 正在收尾", "取消听写"]) && !menu().contains("停止听写"))
        engine.update(.final("周四下午三点交付"))
        #expect(await eventually { self.state.review?.text == "周四下午三点交付" && self.isIdle })
        surface.send(.edit("周四下午四点交付"))
        surface.send(.deliver)
        #expect(await eventually { self.state.isEmpty })
        #expect(copied == "周四下午四点交付" && held.isEmpty && wire.requests.isEmpty)
    }

    @Test func 点按_到时自动停_外接确认后只发一次() async throws {
        _ = try await addService(); try enable(); try bind(hold: false)
        let sent = wire.requests.count, asked = reviewer.asked.count
        press(true); press(false)
        try await speak()
        #expect(listening?.isHold == false)
        for _ in 0..<45 { ticks?.yield() }
        #expect(await eventually { self.state.review?.text == "周四下午三点交付" && self.isIdle }, "\(state)")
        #expect(captures.count == 1 && captures[0].stops == 1 && engine.begun == 0)
        #expect(wire.requests.count == sent + 1 && reviewer.asked.count == asked + 1 && reviewer.asked.last?.isTest == false)
        #expect(wire.requests.last?.url?.absoluteString == "http://127.0.0.1:8080/inference" && held.isEmpty)
    }

    @Test func 插入目标失效后_只能复制() async throws {
        try enable()
        try app.vault.preferences(Self.id, version: 1).save(DictationSettings(insertsIntoOtherApps: true))
        try await dictate("三点")
        #expect(state.review?.primary == "插入到「文本编辑」")
        target.block = .changed
        front()
        #expect(await eventually { self.state.review?.target == nil })
        #expect(state.review?.primary == "复制" && state.review?.note?.text == "输入位置已改变，文字还在这里")
        surface.send(.deliver)
        #expect(await eventually { self.state.isEmpty })
        #expect(copied == "三点" && target.inserted.isEmpty && target.live == 0)
    }

    /// A37：插入能力是正式的，只有「别的应用」是假的。
    @Test(arguments: [true, false]) func 按住说话时切到别的应用_停在校对_不写进新应用(switches: Bool) async throws {
        let desk = Desk()
        app.capabilities.register(.textInsertion) { SystemTextInsertion(owner: $0, probe: desk) { _ in } }
        try app.vault.preferences(Self.id, version: 1).save(DictationSettings(insertsIntoOtherApps: true))
        try enable(); try bind(hold: true)
        press(true)
        try await speak()
        #expect(await eventually { desk.reads > 0 })
        if switches { desk.switchTo(FrontApp(pid: 502, bundleID: "com.apple.Notes", name: "备忘录")) }
        press(false)
        #expect(await eventually { self.app.center.sessions.first?.isFinishing == true })
        engine.update(.final("三点交付"))
        #expect(await eventually { self.state.review?.text == "三点交付" && self.isIdle })
        // 没切走时还是原来那个应用，切走了就只剩复制；两种都要等用户点。
        #expect(state.review?.primary == (switches ? "复制" : "插入到「文本编辑」") && desk.writes == 0)
        guard switches else { return }
        #expect(state.review?.target == nil && state.review?.note?.text == "输入位置已改变，文字还在这里")
        surface.send(.deliver)
        #expect(await eventually { self.state.isEmpty })
        #expect(copied == "三点交付" && desk.writes == 0 && held.isEmpty)
    }

    // MARK: 经正式交接的几个按钮

    @Test func 翻译_没有那个组件时不出现_有了经正式路由交出去() async throws {
        try enable()
        try await dictate("你好")
        #expect(state.review?.canTranslate == false)
        try app.runtime.enable([Translate.manifest.id])
        #expect(await eventually { self.state.review?.canTranslate == true })
        surface.send(.edit("你好啊")); surface.send(.translate)
        #expect(await eventually { Translate.calls.count == 1 })
        #expect(Translate.calls[0].0 == .resultPanel && Translate.calls[0].1 == "你好啊" && state.review?.text == "你好啊")
        try await app.runtime.disable([Translate.manifest.id])
        #expect(await eventually { self.state.review?.canTranslate == false })
    }

    @Test func 重录_面板上的丢掉这段_提示上的只再录一次() async throws {
        try enable()
        try await dictate("不要了")
        surface.send(.redo)
        try await speak(2)
        #expect(state.review == nil && listening?.isHold == false && app.center.sessions.count == 1)
        surface.send(.stop)
        #expect(await eventually { self.app.center.sessions.first?.isFinishing == true })
        engine.update(.final(""))
        #expect(await eventually { self.tip == .noSound && self.isIdle })
        surface.send(.act)
        try await speak(3)
        surface.send(.cancel)
        #expect(await eventually { self.isIdle && self.held.isEmpty })
    }

    @Test func 重新发送_被路由拒绝时提示与录音都在_之后还能发() async throws {
        _ = try await addService(); try enable()
        wire.reply.error = URLError(.networkConnectionLost)
        try app.center.start(Invocation(action: Self.start, source: .menu))
        try await speak()
        surface.send(.stop)
        #expect(await eventually { self.tip?.button == "重新发送…" && self.isIdle })
        let failed = tip, sent = wire.requests.count
        // 拿掉听写必需的剪贴板，路由就会拒绝。
        app.capabilities.register(.clipboard, status: { .missing(Capability.clipboard.id) }) { [board] in SystemClipboard(owner: $0, pasteboard: board) }
        surface.send(.act)
        #expect(await eventually { self.tip == failed })
        #expect(held == ["听写录音"] && wire.requests.count == sent)
        app.capabilities.register(.clipboard) { [board] in SystemClipboard(owner: $0, pasteboard: board) }
        wire.reply.error = nil
        surface.send(.act)
        #expect(await eventually { self.state.review?.text == "周四下午三点交付" && self.isIdle })
        #expect(wire.requests.count == sent + 1 && wire.requests[sent].httpBody == wire.requests[sent - 1].httpBody && captures.count == 1 && held.isEmpty)
    }

    // MARK: 按钮带去的地方

    @Test func 没有权限只提示_去允许走按需权限() async throws {
        try enable()
        for permission in [Permission.microphone, .speechRecognition] {
            grants.granted = Set([.microphone, .speechRecognition]).subtracting([permission])
            _ = await (try app.center.start(Invocation(action: Self.start, source: .menu))).value
            #expect(tip == .denied(permission) && grants.requests.last == permission && captures.isEmpty)
            let count = grants.requests.count
            surface.send(.act)
            #expect(grants.opened.last == permission && grants.requests.count == count && state.isEmpty)   // 问过没给的去系统设置，不再弹
        }
    }

    @Test func 更换与选麦克风停在那一行_添加服务与服务设置停在转写那一组() async throws {
        try enable()
        func fail(_ expected: Tip) async throws {
            _ = await (try app.center.start(Invocation(action: Self.start, source: .menu))).value
            #expect(tip == expected && captures.isEmpty)
            surface.send(.act)
            #expect(state.isEmpty)
        }
        engine.support = .unsupported
        try await fail(.unsupported)
        #expect(shell.calls == ["settings:speech"] && app.pluginCenter.landing == SettingsLanding(page: "speech", anchor: "language"))
        engine.support = .ready
        let id = try await addService()
        var draft = try #require(app.providers.draft(of: id))
        draft.values[.address] = "http://127.0.0.1:9090"   // 改过地址就要重新测试
        try await app.providers.save(draft)
        try await fail(.blocked(service: "whisper.cpp", reason: "要先测试"))
        #expect(shell.calls.last == "settings:services" && app.pluginCenter.landing == SettingsLanding(page: "services", anchor: "transcribe"))
        app.pluginCenter.landing = nil
        try await app.providers.remove(id)
        try await fail(.noService)
        #expect(shell.calls.count == 3 && app.pluginCenter.landing == SettingsLanding(page: "services", anchor: "transcribe"))
    }

    // MARK: 设置页与开关

    private func page() -> NSHostingView<AnyView> {
        app.shortcuts.start(); app.pluginCenter.start()
        let view = NSHostingView(rootView: AnyView(FeaturePage(model: app.pluginCenter, shortcuts: app.shortcuts, id: "speech").frame(width: 636, height: 620).shortcutControls(app.shortcuts)))
        view.frame = CGRect(x: 0, y: 0, width: 636, height: 620); view.layoutSubtreeIfNeeded()
        return view
    }
    private func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] { (view as? View).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) } }
    private func top(_ view: NSView, in page: NSView) -> CGFloat { let frame = view.convert(view.bounds, to: page); return page.isFlipped ? frame.minY : page.bounds.height - frame.maxY }

    @Test func 按键方式与快捷键同一张卡_排在后面_改的是同一个绑定() async throws {
        try enable(); try bind(hold: true)
        let view = page(); defer { app.shortcuts.stop(); app.pluginCenter.stop() }
        #expect(await eventually { view.layoutSubtreeIfNeeded(); return self.views(NSSegmentedControl.self, in: view).count == 1 && !self.views(ChoiceButton.self, in: view).isEmpty })
        let picker = try #require(views(NSSegmentedControl.self, in: view).first), service = try #require(views(ChoiceButton.self, in: view).first)
        #expect((0..<picker.segmentCount).map { picker.label(forSegment: $0) } == ["按住说话", "点按开始和停止"] && picker.selectedSegment == 0 && picker.isEnabled)
        let place = try #require(app.registered.first { $0.plugin == "speech" }?.settings.first)
        guard case .afterActions = place.slot else { Issue.record("没排在快捷键后面"); return }
        #expect(top(picker, in: view) < top(service, in: view))
        picker.selectedSegment = 1; picker.sendAction(picker.action, to: picker.target)
        #expect(app.hotkeys.bindings[Self.start] == HotkeyBinding(Self.key, hold: false))
        app.shortcuts.setHold(Self.start, true)   // 快捷键页改的，这里跟着变
        #expect(await eventually { view.layoutSubtreeIfNeeded(); return picker.selectedSegment == 0 })
        app.hotkeys.clear(Self.start)
        #expect(await eventually { view.layoutSubtreeIfNeeded(); return !picker.isEnabled })
    }

    @Test func 开着_关掉_再开_各处出现与消失都对_关掉后什么都不占() async throws {
        let commands = CommandSource(center: app.center, shortcut: app.shortcut), view = page()
        defer { app.shortcuts.stop(); app.pluginCenter.stop() }
        /// 菜单、搜索、快捷键页、全局键是否都有听写。设置页关着也在，只有开关不同。
        func check(_ isOn: Bool, _ step: String) async {
            #expect(menu().contains("听写") == isOn, "\(step)")
            #expect(commands.rows("听写").contains { $0.title == "听写" } == isOn, "\(step)")
            #expect((app.shortcuts.row(Self.start)?.status == .active) == isOn && keys.handlers.keys.contains(Self.key) == isOn && (app.shortcut(Self.start) != nil) == isOn, "\(step)")
            #expect(app.pluginCenter.row(Self.id)?.isOn == isOn, "\(step)")
            #expect(await eventually { view.layoutSubtreeIfNeeded(); return self.views(NSSegmentedControl.self, in: view).count == 1 }, "\(step)")
        }
        try app.vault.preferences(Self.id, version: 1).save(DictationSettings(insertsIntoOtherApps: true))
        try enable(); try bind(hold: true)
        await check(true, "开着")
        // 三个阶段各关一次：正在收音、正在转写、面板开着。
        for stage in 0..<3 {
            let count = captures.count
            try app.center.start(Invocation(action: Self.start, source: .menu))
            try await speak(count + 1)
            #expect(!held.isEmpty)
            if stage > 0 { surface.send(.stop); #expect(await eventually { self.app.center.sessions.first?.isFinishing == true }) }
            if stage > 1 { engine.update(.final("字")); #expect(await eventually { self.state.review != nil && self.isIdle && self.fronts == 1 }) }
            try await app.runtime.disable([Self.id])
            #expect(isIdle && held.isEmpty && state.isEmpty && captures.last?.samples == nil && fronts == 0 && target.live == 0, "\(stage) \(held)")
            engine.update(.final("迟到"))
            #expect(app.runtime.liveInstance(of: Self.id) == nil && surface.state.isEmpty)
            await check(false, "关掉 \(stage)")
            try enable()
            await check(true, "再开 \(stage)")
        }
        try await dictate("再开也能用")
        surface.send(.copy)
        #expect(await eventually { self.state.isEmpty })
        #expect(copied == "再开也能用")
    }
}
