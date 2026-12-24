import AppKit
@testable import CaptureEditor
@testable import CapturePin
@testable import CaptureShot
import Contracts
import CoreText
import ExternalRequests
import Hotkeys
@testable import MacToolkit
@testable import OCRCommon
@testable import OCRVision
import PluginRuntime
@testable import Selection
import StillCapture
import Testing
import TranslateCommon
@testable import TranslatePanel
@testable import TranslateSystem

/// 不向系统占任何键。
@MainActor private final class Keys: HotkeyRegistrar {
    let reserved: Set<KeyCombo> = []
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {}
    func unregister(_ combo: KeyCombo) {}
}
/// 系统翻译的替身，不会弹出下载语言包的窗。
private struct Local: SystemTranslator {
    func supported() async -> [LanguageID] { ["en", "zh-Hans"] }
    func status(from: LanguageID, to: LanguageID) async -> PackStatus { from == to ? .unsupported : .installed }
    func detect(_ text: String) async -> LanguageID? { "en" }
    func translate(_ segments: [String], from: LanguageID, to: LanguageID, allowsDownload: Bool, on stage: any TranslationStage) async throws(TranslationFailure) -> [String] { segments.map { "译：\($0)" } }
}
/// 不显示的校对窗与翻译窗。
@MainActor private final class Unshown: ReviewPresenting, PanelSurface {
    let close_: () -> Void
    private(set) var isClosed = false
    init(_ close: @escaping () -> Void) { close_ = close }
    var window: NSWindow? { nil }
    func show() {}
    func bringForward() {}
    func mount(_ view: NSView) -> @MainActor () -> Void { {} }
    func stepAside() -> @MainActor () -> Void { {} }
    func close() { isClosed = true; close_() }
}
/// 1200×800 像素的一块白，不碰真实屏幕。自家窗口排除不了，贴图得靠幕布收起。
private struct Blank: StillCapture {
    func checkAccess() throws(ActionError) {}
    func canExcludeOwnWindows() async throws(ActionError) -> Bool { false }
    func windows(on display: ScreenTarget.Display) async throws(ActionError) -> [WindowCandidate] { [] }
    func capture(_ target: ScreenTarget) async throws(ActionError) -> CapturedFrame {
        guard case .display(let display) = target else { throw .stale }
        return CapturedFrame(image: picture([], display.pixelWidth, display.pixelHeight), scale: display.scale)
    }
}
/// 白底黑字，一行 80 点高。
private func picture(_ lines: [String], _ width: Int = 900, _ height: Int = 220) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(.white); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for (index, line) in lines.enumerated() {
        context.textPosition = CGPoint(x: 40, y: CGFloat(height) - 80 - CGFloat(index) * 80)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: [.font: CTFontCreateWithName("Menlo" as CFString, 32, nil)])), context)
    }
    return context.makeImage()!
}

/// 正式的编辑、识字、翻译、贴图与截图接在一起。识别是真的系统识别；翻译引擎、网络、屏幕画面与剪贴板的名字是替身。一扇窗都不上屏。
@MainActor @Suite(.serialized) final class 几个功能接着用 {
    private let folder = temporaryFolder(), board = NSPasteboard(name: .init("MacToolkitTests-\(UUID().uuidString)"))
    private let wire = ProviderBench.Wire(), reviewer = ProviderBench.Reviewer(), app: Composition
    /// 贴图靠幕布不上屏。只有确知一张都不该露面时才拉开。
    private let lift: () -> Void
    private var reviews: [ReviewModel] = [], panels: [(model: PanelModel, surface: Unshown)] = [], selection: ActiveSelection?

    init() async throws {
        let permissions = NoPermissions()
        permissions.granted = [.screenCapture]
        app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"),
                          permissions: permissions, focus: FakeDesk().focus, registrar: Keys(), secrets: ProviderBench.Drawer())
        lift = app.curtain.draw()
        let external = ExternalCenter(directory: app.serviceRelay, transport: wire, reviewer: reviewer)
        app.providers.connect(external, as: app.ledger.host)
        app.capabilities.register(.external) { external.client(for: $0) }
        app.capabilities.register(.clipboard) { [board] in SystemClipboard(owner: $0, pasteboard: board) }
        app.capabilities.register(.notices) { _ in Silent() }
        let screens = SelectionCenter(capture: Blank(), curtain: app.curtain, events: app.systemEvents, environment: SelectionEnvironment(
            screens: { [SelectionScreen(display: .init(id: 1, uuid: "小", pixelWidth: 1200, pixelHeight: 800, scale: 2), frame: CGRect(x: 80, y: 80, width: 600, height: 400))] },
            pointer: { .zero }, isCurrent: { _ in true }, sleep: { _ in }, windowCheck: .seconds(1), isUnseen: true))
        app.capabilities.register(.selection) { [weak self] in Spy(screens.service(for: $0)) { self?.selection = $0 } }
        app.center.onFailure = { Issue.record("不该弹窗：\($0) \($1)") }
        app.runtime.askUnsaved = { Dictionary(uniqueKeysWithValues: $0.map { ($0.item.id, .discard) }) }
        PanelPreferences.update(app.vault.preferences("translate.panel", version: 1)) { $0.target = "zh-Hans" }   // 不随这台电脑的语言变
        await 识字装配.warm.value
    }
    isolated deinit { selection?.close(); board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }

    @MainActor private final class Silent: Notices {
        func show(_ notice: Notice, onButton: (@MainActor () -> Void)?) {}
        func dismiss(key: String) {}
    }
    @MainActor private final class Spy: SelectionService {
        let real: any SelectionService, seen: (ActiveSelection) -> Void
        init(_ real: any SelectionService, _ seen: @escaping (ActiveSelection) -> Void) { self.real = real; self.seen = seen }
        func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession {
            let session = try await real.begin(options)
            seen(session as! ActiveSelection)
            return session
        }
    }

    private func run(_ action: ActionID, from entry: EntryID = .menu, _ input: Content = .empty) async throws {
        _ = try await app.center.start(Invocation(action: action, source: entry, input: input)).value.get()
    }
    /// 先建好组件、换掉开窗的那一步，再让它做事。
    private func wake<C: Component>(_ type: C.Type) throws -> C { try #require(try app.runtime.activate(C.manifest.id).0 as? C) }
    private func wakeOcr() throws {
        try wake(OcrComponent.self).present = { [weak self] model, _, onClose in self?.reviews.append(model); return Unshown(onClose) }
    }
    /// 真机上贴图的屏幕在这里换到够不着的地方：万一哪里改坏了露了面，也不会弹到用户眼前。
    private func wakePin() throws -> PinComponent {
        let pin = try wake(PinComponent.self), far = PinScreen(id: 9, scale: 2, frame: CGRect(x: 40000, y: 40000, width: 800, height: 600), visible: CGRect(x: 40000, y: 40000, width: 800, height: 600))
        pin.environment = PinEnvironment(screens: { [far] }, pointer: { .zero }, isPressed: { false }, toFront: {})
        return pin
    }
    private func choose(_ title: String, on pin: PinComponent.Pin) throws {
        let item = try #require(pin.panel.fill().first { $0.title == title })
        _ = try #require(item.target).perform(item.action, with: item)
    }
    /// 用当前工具从一处拖到另一处。
    private func draw(on editor: EditorController, from start: CGPoint, to end: CGPoint) {
        for (type, point) in [(.leftMouseDown, start), (.leftMouseDragged, end), (.leftMouseUp, end)] as [(NSEvent.EventType, CGPoint)] {
            let event = NSEvent.mouseEvent(with: type, location: editor.view.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: editor.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            switch type { case .leftMouseDown: editor.view.mouseDown(with: event); case .leftMouseDragged: editor.view.mouseDragged(with: event); default: editor.view.mouseUp(with: event) }
        }
    }
    /// 系统识别第一次要准备十几秒。
    private func settled(_ done: () -> Bool) async -> Bool {
        for _ in 0..<40 where await !eventually(done) {}
        return done()
    }
    private func holders() -> [ComponentID] { app.ledger.entries().flatMap(\.holders).map(\.component).sorted() }

    /// A24。
    @Test(.timeLimit(.minutes(3))) func 剪贴板导入_遮挡_识字_改字_翻译_钉住_来源全关_贴图还能复制() async throws {
        #expect(!app.runtime.isOn("clipboard.history"))
        let editing = try wake(EditorComponent.self), pinning = try wakePin(), system = try wake(TranslateSystemComponent.self).system
        editing.willShow = { $0.bringForward = {} }
        system.translator = Local(); system.home = { "zh-Hans" }
        try wake(TranslatePanelComponent.self).present = { [weak self] model, _, _, events in
            let surface = Unshown(events.onClose)
            self?.panels.append((model, surface))
            return surface
        }
        try wakeOcr()
        board.clearContents(); board.setData(try #require(NSBitmapImageRep(cgImage: picture(["Account 8842 5501", "Login failed"])).representation(using: .png, properties: [:])), forType: .png)

        try await run("capture.editor.openClipboard")
        let editor = try #require(editing.editors.first)
        editor.canvas.select(.redact)
        draw(on: editor, from: CGPoint(x: 10, y: 25), to: CGPoint(x: 880, y: 105))
        #expect(editor.canvas.document.marks.map(\.title) == ["遮挡"])

        editor.handOff(try #require(editor.canvas.offers.first { $0.id == OcrID.recognize }))
        try #require(await eventually { reviews.count == 1 })
        let review = reviews[0]
        try #require(await settled { review.phase == .ready }, "\(review.phase)")
        #expect(review.rows.map(\.text) == ["Login failed"])                                   // 遮住的那一行认不出来
        review.setText("Login failed again", of: review.rows[0].id)
        #expect(await eventually { review.translation != nil })
        review.translate()
        try #require(await eventually { panels.count == 1 })
        let (panel, surface) = panels[0]
        #expect(await eventually { panel.shown == "译：Login failed again" && panel.canPin }, "\(panel.phase)")
        panel.pin()
        try #require(await eventually { pinning.pins.count == 1 })
        let pin = pinning.pins[0], lines = [TextLine("Login failed again", translation: "译：Login failed again")]
        guard case .lines(let pinned) = pin.content else { Issue.record("不是双语"); return }
        #expect(pinned.map(\.text) == lines.map(\.text) && pinned.map(\.translation) == lines.map(\.translation))

        try await app.runtime.disable(["capture.editor", "ocr.text", "translate.system", "translate.model", "translate.api"])
        #expect(editor.isClosed && review.isClosed && surface.isClosed && pinning.pins.count == 1)
        #expect(await eventually { app.ledger.entries().isEmpty })                              // 来源的图一份都没留下
        let before = board.changeCount
        try choose("复制", on: pin)
        #expect(await eventually { board.changeCount == before + 1 && board.string(forType: .string) == "Login failed again\n译：Login failed again" })
        #expect(wire.requests.isEmpty && reviewer.asked.isEmpty && !pin.panel.isVisible)
        try await app.runtime.disable(["capture.pin"])
        #expect(await eventually { app.ledger.entries().isEmpty })
    }

    /// A30：各放各的，最后一方放掉才回收。
    @Test(.timeLimit(.minutes(3))) func 识字与贴图共用一张图_依次关掉来源_识字_贴图_最后账上为空() async throws {
        let pinning = try wakePin()
        try wakeOcr()
        let image = try ImageRef(copying: picture(["Login failed"]), scale: 1, owner: app.ledger.host)
        try await run("capture.pin.pin", from: .intake, .image(image))
        try await run(OcrID.recognize, from: .pinMenu, .image(image))
        try #require(await settled { reviews.first?.phase == .ready })
        #expect(app.ledger.entries().count == 1 && holders() == ["capture.pin", "host", "ocr.text"])   // 只有一份像素
        image.release()
        #expect(holders() == ["capture.pin", "ocr.text"])
        try await app.runtime.disable(["ocr.text"])
        #expect(app.ledger.entries().count == 1 && holders() == ["capture.pin"])
        try choose("复制", on: try #require(pinning.pins.first))
        #expect(await eventually { board.data(forType: .png).flatMap(NSBitmapImageRep.init(data:))?.pixelsWide == 900 })
        #expect(await eventually { app.ledger.entries().first?.holders.count == 1 })                   // 复制用的那份放掉
        try choose("关闭", on: try #require(pinning.pins.first))
        #expect(pinning.pins.isEmpty && app.ledger.entries().isEmpty)                                  // 不等停用，关掉就放
        try await app.runtime.disable(["capture.pin"])
    }

    /// A40：关整个截图功能时编辑里有没保存的，用户点了取消，四个都原样留着。长截图默认关着，这里也开了用过。
    @Test func 有未保存的内容时关截图又取消_四个组件的状态与实例都不变() async throws {
        let ids: [ComponentID] = ["capture.shot", "capture.editor", "capture.pin", "capture.scroll"]
        try app.runtime.enable(Set(ids))
        let editing = try wake(EditorComponent.self); editing.willShow = { $0.bringForward = {} }
        _ = try wakePin()
        for id in ids { _ = try app.runtime.activate(id) }
        board.clearContents(); board.setData(try #require(NSBitmapImageRep(cgImage: picture(["一"])).representation(using: .png, properties: [:])), forType: .png)
        try await run("capture.editor.openClipboard")
        let editor = try #require(editing.editors.first)
        editor.canvas.select(.redact); draw(on: editor, from: CGPoint(x: 10, y: 25), to: CGPoint(x: 880, y: 105))
        #expect(editing.unsaved.count == 1)
        func snapshot() -> [String] { ids.map { "\($0) \(app.runtime.state(of: $0)) \(app.runtime.liveInstance(of: $0).map { "\(ObjectIdentifier($0))" } ?? "没有")" } }
        let before = snapshot(); var asked: [ComponentID] = []
        app.runtime.askUnsaved = { asked += $0.map(\.component); return nil }
        await app.pluginCenter.setPlugin("capture", on: false)
        #expect(asked == ["capture.editor"] && snapshot() == before && before.allSatisfy { $0.contains("live") })
        #expect(!editor.isClosed && editing.unsaved.count == 1 && editor.canvas.document.marks.count == 1)
        app.runtime.askUnsaved = { Dictionary(uniqueKeysWithValues: $0.map { ($0.item.id, .discard) }) }
        await app.pluginCenter.setPlugin("capture", on: false)
        #expect(ids.allSatisfy { app.runtime.state(of: $0) == .off } && editor.isClosed)
    }

    /// A29：截图开始时就藏着的，截完不会跟着露面。
    @Test func 截图前已隐藏的贴图_截完仍隐藏() async throws {
        let pinning = try wakePin()
        try await run("capture.pin.pin", from: .intake, .text("一"))
        try await run("capture.pin.hideAll")
        lift()
        let pin = try #require(pinning.pins.first)
        #expect(!app.curtain.isDrawn && !pin.panel.isVisible)
        let task = try app.center.start(Invocation(action: "capture.shot.region", source: .hotkey))
        try #require(await eventually { selection?.stages.first != nil })
        #expect(app.curtain.isDrawn)
        let overlay = try #require(selection?.stages.first?.panel.overlay)
        overlay.send(.down(CGPoint(x: 200, y: 200))); overlay.send(.dragged(CGPoint(x: 800, y: 600))); overlay.send(.up)
        func copy(_ view: NSView) -> NSButton? { (view as? NSButton).flatMap { $0.identifier?.rawValue == "copy" ? $0 : nil } ?? view.subviews.lazy.compactMap(copy).first }
        try #require(await eventually { overlay.toolbar.flatMap(copy) != nil })
        let button = try #require(overlay.toolbar.flatMap(copy))
        _ = button.sendAction(button.action, to: button.target)
        try await task.value.get().release()
        #expect(board.data(forType: .png) != nil && !app.curtain.isDrawn && pin.hidden && !pin.panel.isVisible)
        try await app.runtime.disable(["capture.shot", "capture.pin"])
        #expect(app.ledger.entries().isEmpty)
    }

    /// A29：没声明外发能力就领不到它，所以截图、编辑、贴图怎么写都发不出去。
    @Test func 截图_编辑_贴图的清单里没有外发() {
        let manifests = Composition.registrations.flatMap(\.components).map { $0.manifest }.filter { ["capture.shot", "capture.editor", "capture.pin"].contains($0.id) }
        #expect(manifests.count == 3)
        for manifest in manifests {
            #expect(!manifest.declaredCapabilities.contains(Capability.external.id) && !manifest.actions.contains { $0.effects.contains(.sendsNetwork) }, "\(manifest.id)")
        }
    }
}
