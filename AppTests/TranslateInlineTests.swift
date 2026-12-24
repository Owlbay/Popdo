import AppKit
@testable import CaptureShot
import Contracts
import CoreText
import ExternalRequests
@testable import MacToolkit
@testable import OCRVision
import Providers
@testable import Selection
import StillCapture
import Testing
import TranslateCommon
@testable import TranslatePanel
@testable import TranslateSystem

/// 1200×800 像素的白纸，正中一块写着两行字。不碰真实屏幕。
private struct Written: StillCapture {
    /// 点，从左上角数。
    static let text = CGRect(x: 100, y: 100, width: 400, height: 80), blank = CGRect(x: 100, y: 250, width: 400, height: 80)
    func checkAccess() throws(ActionError) {}
    func canExcludeOwnWindows() async throws(ActionError) -> Bool { true }
    func windows(on display: ScreenTarget.Display) async throws(ActionError) -> [WindowCandidate] { [] }
    func capture(_ target: ScreenTarget) async throws(ActionError) -> CapturedFrame {
        guard case .display(let display) = target,
              let context = CGContext(data: nil, width: display.pixelWidth, height: display.pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw .stale }
        context.setFillColor(.white); context.fill(CGRect(x: 0, y: 0, width: display.pixelWidth, height: display.pixelHeight))
        let font = CTFontCreateWithName("Menlo" as CFString, 32, nil)
        for (index, text) in ["Login failed", "Permission denied"].enumerated() {
            context.textPosition = CGPoint(x: Self.text.minX * 2 + 30, y: CGFloat(display.pixelHeight) - Self.text.minY * 2 - 60 - CGFloat(index) * 60)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font])), context)
        }
        return CapturedFrame(image: context.makeImage()!, scale: display.scale)
    }
}
/// 系统翻译的替身：不碰系统框架，也就不会弹出下载语言包的窗。
@MainActor private final class Local: SystemTranslator {
    /// 翻译时卡所在的窗口。
    private(set) var homes: [NSWindow?] = []
    func supported() async -> [LanguageID] { ["en", "ja", "zh-Hans"] }
    func status(from: LanguageID, to: LanguageID) async -> PackStatus { .installed }
    func detect(_ text: String) async -> LanguageID? { "en" }
    func translate(_ segments: [String], from: LanguageID, to: LanguageID, allowsDownload: Bool, on stage: any TranslationStage) async throws(TranslationFailure) -> [String] {
        let view = NSView(), back = stage.mount(view)
        homes.append(view.window)
        back()
        return segments.map { "本机\($0)" }
    }
}
@MainActor private final class Surface: PanelSurface {
    let model: PanelModel, events: PanelEvents
    init(_ model: PanelModel, _ events: PanelEvents) { self.model = model; self.events = events }
    var window: NSWindow? { nil }
    func mount(_ view: NSView) -> @MainActor () -> Void { {} }
    func stepAside() -> @MainActor () -> Void { {} }
    func bringForward() {}
    func close() { events.onClose() }
}

/// 正式的选区、截图、识字、翻译、服务配置与发送边界，识别也是真的。画面、授权、系统翻译、网络、确认框、钥匙串与剪贴板的名字是假的。
@MainActor private final class Rig {
    let app: Composition, folder = temporaryFolder(), wire = ProviderBench.Wire(), reviewer = ProviderBench.Reviewer(), local = Local()
    let board = NSPasteboard(name: .init("MacToolkitTests-\(UUID().uuidString)"))
    private(set) var session: ActiveSelection?, surfaces: [Surface] = [], failures: [ActionError] = [], panel: TranslatePanelComponent!
    private final class Spy: SelectionService {
        let real: any SelectionService, seen: (ActiveSelection) -> Void
        init(_ real: any SelectionService, _ seen: @escaping (ActiveSelection) -> Void) { self.real = real; self.seen = seen }
        func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession {
            let session = try await real.begin(options)
            seen(session as! ActiveSelection)
            return session
        }
    }
    init(isUnseen: Bool = true, hasShot: Bool = true) throws {
        let permissions = NoPermissions(), (wire, reviewer, board) = (wire, reviewer, board)
        permissions.granted = [.screenCapture]
        let outside = Registration(services: { app in
            let center = ExternalCenter(directory: app.serviceRelay, transport: wire, reviewer: reviewer, log: { _ in })
            app.serviceDirectory = app.providers.source
            app.providers.connect(center, as: app.ledger.host)
            app.capabilities.register(.external) { center.client(for: $0) }
            app.capabilities.register(.providers) { [providers = app.providers] _ in providers }
        })
        let mine: [Registration] = [.hostData, .hostSettings, .hostServices, outside, .ocrVision, .translatePanel, .translateSystem, .translateAPI, .translateVendors] + (hasShot ? [.shot] : [])
        app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"), permissions: permissions, focus: isUnseen ? FakeDesk().focus : FocusKeeper(),
                          secrets: ProviderBench.Drawer(), registrations: mine + [.workload], plugins: Composition.plugins(from: Composition.pluginHeaders, mine))
        let center = SelectionCenter(capture: Written(), curtain: app.curtain, events: app.systemEvents, environment: SelectionEnvironment(
            screens: { [SelectionScreen(display: .init(id: 1, uuid: "小", pixelWidth: 1200, pixelHeight: 800, scale: 2), frame: CGRect(x: 80, y: 80, width: 600, height: 400))] },
            pointer: { .zero }, isCurrent: { _ in true }, sleep: { _ in }, windowCheck: .seconds(1), isUnseen: isUnseen))
        app.capabilities.register(.selection) { [weak self] in Spy(center.service(for: $0)) { self?.session = $0 } }
        app.capabilities.register(.selectionAccessory) { center.accessories(for: $0) }
        app.capabilities.register(.clipboard) { SystemClipboard(owner: $0, pasteboard: board) }
        app.center.onFailure = { [weak self] in self?.failures.append($1) }
        board.clearContents(); board.setString("旧内容", forType: .string)
        PanelPreferences.update(app.vault.preferences("translate.panel", version: 1)) { $0.target = "zh-Hans" }   // 不随这台电脑的语言变
        let system = try #require(app.runtime.activate("translate.system").0 as? TranslateSystemComponent).system
        system.translator = local; system.home = { "zh-Hans" }
        panel = try #require(app.runtime.activate("translate.panel").0 as? TranslatePanelComponent)
        panel.present = { [weak self] model, _, _, events in
            let surface = Surface(model, events)
            self?.surfaces.append(surface)
            return surface
        }
    }
    func end() { session?.close(); board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }

    var overlay: OverlayPanel? { session?.stages.first?.panel }
    func drag(_ rect: CGRect = Written.text) {
        guard let overlay else { return }
        guard overlay.isVisible else {                                           // 没上屏的窗口收不到鼠标事件，直接交给选区层
            overlay.overlay.send(.down(CGPoint(x: rect.minX * 2, y: rect.minY * 2))); overlay.overlay.send(.dragged(CGPoint(x: rect.maxX * 2, y: rect.maxY * 2)))
            return overlay.overlay.send(.up)
        }
        for (type, x, y) in [(NSEvent.EventType.leftMouseDown, rect.minX, rect.minY), (.leftMouseDragged, rect.midX, rect.midY), (.leftMouseDragged, rect.maxX, rect.maxY), (.leftMouseUp, rect.maxX, rect.maxY)] {
            overlay.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: overlay.frame.height - y), modifierFlags: [], timestamp: 0,
                                                 windowNumber: overlay.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
    }
    func key(_ code: UInt16, _ text: String) {
        guard let overlay else { return }
        overlay.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: overlay.windowNumber, context: nil,
                                           characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
    }
    func tool(_ id: String = "translate.image") -> ToolButton? {
        func find(_ view: NSView) -> ToolButton? { (view as? ToolButton).flatMap { $0.identifier?.rawValue == id ? $0 : nil } ?? view.subviews.lazy.compactMap(find).first }
        return overlay?.overlay.toolbar.flatMap(find)
    }
    func press(_ button: NSButton?) throws { let button = try #require(button); _ = button.sendAction(button.action, to: button.target) }
    func start(_ action: ActionID, on rect: CGRect = Written.text) async throws -> Task<Result<Content, ActionError>, Never> {
        session = nil
        let task = try app.center.start(Invocation(action: action, source: .hotkey))
        try #require(await eventually { session != nil })
        drag(rect)
        return task
    }
    var translation: RegionTranslation? { panel.region?.translation ?? panel.inline }
    /// 截图工具栏上点「翻译」，直到卡挂上。
    func hang() async throws -> RegionTranslation {
        try #require(await eventually { tool() != nil })
        // 系统识别第一次要准备十几秒；两份应用同时第一次用时会直接报错，再点就好。
        for _ in 0..<40 {
            try press(tool())
            if await eventually({ panel.inline != nil }) { return panel.inline! }
        }
        throw ActionError.busy("ocr.text", nil)
    }
    func done() async -> Bool {
        for _ in 0..<20 where await eventually({ translation?.card.main?.face.title == "复制译文" }) { return translation!.model.pairs == Rig.pairs }
        return false
    }
    static let pairs = [TextLine("Login failed", translation: "本机Login failed"), TextLine("Permission denied", translation: "本机Permission denied")]
    static let answer = "本机Login failed\n本机Permission denied"
    var text: String? { board.string(forType: .string) }
    func isClean() async -> Bool { await eventually { app.ledger.entries().isEmpty } }
    /// 一份测过的 DeepL，设成首选。
    func addDeepL() async throws {
        var draft = ProviderDraft(.deepL, for: .translate)
        draft.secret = Secret("demo:fx")
        wire.reply = .init(text: #"{"translations":[{"detected_source_language":"EN","text":"好"}]}"#)
        draft.test = await app.providers.test(draft)
        let id = try await app.providers.save(draft)
        try app.runtime.enable(["translate.api"])
        try app.providers.setPreferred(id, for: .translate)
        wire.reply = .init(text: #"{"translations":[{"detected_source_language":"EN","text":"登录失败"},{"detected_source_language":"EN","text":"没有权限"}]}"#)
    }
}

/// 窗口都不上屏，随时能跑。
@MainActor @Suite(.serialized) struct 选区翻译装配 {
    @Test(.timeLimit(.minutes(5))) func 没装截图也能截图翻译_松手出译文_回车只写一次译文() async throws {
        let rig = try Rig(hasShot: false), change = rig.board.changeCount
        defer { rig.end() }
        let task = try await rig.start("translate.shot")
        #expect(await rig.done(), "\(rig.failures)")
        #expect(rig.board.changeCount == change && rig.wire.requests.isEmpty && rig.local.homes == [rig.overlay])   // 系统翻译借的是选区那扇窗
        rig.key(36, "\r")
        _ = try await task.value.get()
        #expect(rig.text == Rig.answer && rig.board.changeCount == change + 1 && rig.board.data(forType: .png) == nil && rig.surfaces.isEmpty)
        #expect(await rig.isClean() && rig.failures.isEmpty)
    }
    @Test(.timeLimit(.minutes(5))) func 截图工具栏的翻译_点亮_Esc先收卡_挪框撤卡_回车是译文不是图() async throws {
        let rig = try Rig(), change = rig.board.changeCount
        defer { rig.end() }
        let task = try await rig.start("capture.shot.region")
        let first = try await rig.hang()
        #expect(await rig.done())
        #expect(rig.tool()?.isOn == true)
        rig.key(53, "\u{1b}")                                                    // 先收卡，选区还在
        #expect(rig.panel.inline == nil && first.isEnded && rig.session?.stages.isEmpty == false)
        #expect(await eventually { rig.tool()?.isOn == false })

        let second = try await rig.hang()
        #expect(await rig.done())
        rig.key(124, "\u{F703}")                                                 // 挪框，卡当场撤掉
        #expect(rig.panel.inline == nil && second.isEnded && second.model.shown == nil)

        let third = try await rig.hang()
        #expect(await eventually { rig.tool()?.isOn == true })
        #expect(await rig.done())
        try rig.press(rig.tool())                                                // 再点一次「翻译」
        #expect(await eventually { third.isEnded })
        #expect(await eventually { rig.tool()?.isOn == false && rig.panel.inline == nil } && rig.session?.stages.isEmpty == false)
        _ = try await rig.hang()
        #expect(await rig.done())
        #expect(rig.board.changeCount == change)
        rig.key(36, "\r")
        _ = await task.value
        #expect(rig.text == Rig.answer && rig.board.changeCount == change + 1 && rig.board.data(forType: .png) == nil)
        #expect(await rig.isClean() && rig.surfaces.isEmpty)
    }
    @Test(.timeLimit(.minutes(5))) func 外接停在待发送_确认一次发一次() async throws {
        let rig = try Rig()
        defer { rig.end() }
        try await rig.addDeepL()
        let sent = rig.wire.requests.count, asked = rig.reviewer.asked.count, task = try await rig.start("capture.shot.region")
        let translation = try await rig.hang()
        #expect(await eventually { translation.card.main?.face.title == "发送…" })
        #expect(rig.wire.requests.count == sent && rig.reviewer.asked.count == asked)
        rig.key(36, "\r")
        #expect(await eventually { translation.card.main?.face.title == "复制译文" })
        #expect(rig.wire.requests.count == sent + 1 && rig.reviewer.asked.count == asked + 1 && rig.local.homes.isEmpty)
        #expect(translation.model.pairs.map(\.translation) == ["登录失败", "没有权限"])
        rig.session?.close()
        _ = await task.value
        #expect(await rig.isClean())
    }
    @Test(.timeLimit(.minutes(5))) func 空白的一块_不翻译_在截图里说明原因_截图还在() async throws {
        let rig = try Rig()
        defer { rig.end() }
        let task = try await rig.start("capture.shot.region", on: Written.blank)
        try #require(await eventually { rig.tool() != nil })
        try rig.press(rig.tool())
        func words(_ view: NSView) -> [String] { ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(words) }
        var said = ""
        for _ in 0..<20 where await eventually({ said = rig.overlay?.overlay.toolbar.map(words)?.joined() ?? ""; return said.contains("没有文字") }) { break }
        #expect(said.contains("没有文字") && rig.panel.inline == nil && rig.local.homes.isEmpty && rig.session?.stages.isEmpty == false)
        rig.session?.close()
        _ = await task.value
        #expect(await rig.isClean())
    }
    @Test(.timeLimit(.minutes(5))) func 在窗口中打开_选区先收起_带着译文() async throws {
        let rig = try Rig(), change = rig.board.changeCount
        defer { rig.end() }
        let task = try await rig.start("translate.shot")
        #expect(await rig.done())
        func find(_ view: NSView) -> NSButton? { (view as? NSButton).flatMap { $0.cell?.accessibilityLabel() == "在窗口中打开" ? $0 : nil } ?? view.subviews.lazy.compactMap(find).first }
        try rig.press(rig.translation.flatMap { find($0.card) })
        _ = try await task.value.get()
        #expect(rig.session?.stages.isEmpty == true && rig.surfaces.map(\.model.pairs) == [Rig.pairs] && rig.board.changeCount == change && rig.local.homes.count == 1)
        rig.surfaces.first?.close()
        #expect(await rig.isClean())
    }
    @Test func 识字关掉_两个动作都没有_文字翻译还在() async throws {
        let rig = try Rig()
        defer { rig.end() }
        func open() -> [Bool] {
            [rig.app.center.availability(of: "translate.shot", kind: .empty, from: .menu), rig.app.center.availability(of: "translate.image", kind: .image, from: .selectionToolbar),
             rig.app.center.availability(of: "translate.text", kind: .text, from: .service)].map { $0 == nil }
        }
        #expect(open() == [true, true, true])
        try await rig.app.runtime.disable(["ocr.text"])
        #expect(open() == [false, false, true])
    }
}

/// 真的显示出来：键盘在选区层里，前台不变；框里点一下不算回车。
@MainActor @Suite(.serialized, .ownsScreen) struct 选区翻译上屏 {
    @Test(.timeLimit(.minutes(5))) func 按键框选回车三步_不抢前台() async throws {
        let rig = try Rig(isUnseen: false), front = NSWorkspace.shared.frontmostApplication
        defer { rig.end() }
        let task = try await rig.start("translate.shot")
        #expect(await rig.done())
        let panel = try #require(rig.overlay), card = try #require(rig.translation?.card)
        panel.contentView?.layoutSubtreeIfNeeded()
        #expect(panel.isKeyWindow && card.window === panel && card.frame.size == CGSize(width: 470, height: 164) && NSWorkspace.shared.frontmostApplication == front)
        press(36, "\r", in: panel)
        _ = try await task.value.get()
        #expect(rig.text == Rig.answer && !panel.isVisible && NSWorkspace.shared.frontmostApplication == front)
        #expect(await rig.isClean())
    }
    @Test(.timeLimit(.minutes(5))) func 在框里点一下不是复制() async throws {
        let rig = try Rig(isUnseen: false), change = rig.board.changeCount
        defer { rig.end() }
        let task = try await rig.start("translate.shot")
        #expect(await rig.done())
        let panel = try #require(rig.overlay)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {            // 走应用的分发，本地监听才听得到
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: Written.text.midX, y: panel.frame.height - Written.text.midY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
        }
        #expect(await eventually { rig.panel.region?.isClick == true })
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.board.changeCount == change && panel.isVisible && rig.translation?.isEnded == false)
        rig.session?.close()
        _ = await task.value
    }
}
