import AppKit
@testable import CaptureShot
import Contracts
import CoreText
@testable import MacToolkit
import OCRCommon
@testable import OCRVision
@testable import Selection
import StillCapture
import Testing

/// 1200×800 像素的白纸，正中一块写着两行字。不碰真实屏幕。
private struct Written: StillCapture {
    /// 点，从左上角数。
    static let text = CGRect(x: 100, y: 100, width: 400, height: 80)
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
@MainActor private final class Unshown: ReviewPresenting {
    let onClose: () -> Void
    init(_ onClose: @escaping () -> Void) { self.onClose = onClose }
    func show() {}
    func close() {}
}
/// 正式的截图、识字与选区，识别也是真的。画面、授权、剪贴板的名字是假的。
@MainActor private final class Rig {
    let app: Composition, board = NSPasteboard(name: .init("MacToolkitTests-\(UUID().uuidString)")), folder = temporaryFolder()
    private(set) var session: ActiveSelection?
    private final class Spy: SelectionService {
        let real: any SelectionService, seen: (ActiveSelection) -> Void
        init(_ real: any SelectionService, _ seen: @escaping (ActiveSelection) -> Void) { self.real = real; self.seen = seen }
        func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession {
            let session = try await real.begin(options)
            seen(session as! ActiveSelection)
            return session
        }
    }
    init(isUnseen: Bool) throws {
        let permissions = NoPermissions(), mine: [Registration] = [.shot, .ocrVision], defaults = try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path))
        permissions.granted = [.screenCapture]
        app = Composition(shell: RecordingShell(), defaults: defaults, dataFolder: folder.appending(path: "Data"), permissions: permissions, focus: isUnseen ? FakeDesk().focus : FocusKeeper(),
                          registrations: mine + [.workload], plugins: Composition.plugins(from: Composition.pluginHeaders, mine))
        let center = SelectionCenter(capture: Written(), curtain: app.curtain, events: app.systemEvents, environment: SelectionEnvironment(
            screens: { [SelectionScreen(display: .init(id: 1, uuid: "小", pixelWidth: 1200, pixelHeight: 800, scale: 2), frame: CGRect(x: 80, y: 80, width: 600, height: 400))] },
            pointer: { .zero }, isCurrent: { _ in true }, sleep: { _ in }, windowCheck: .seconds(1), isUnseen: isUnseen))
        app.capabilities.register(.selection) { [weak self] in Spy(center.service(for: $0)) { self?.session = $0 } }
        app.capabilities.register(.selectionAccessory) { center.accessories(for: $0) }
        app.capabilities.register(.clipboard) { [board] in SystemClipboard(owner: $0, pasteboard: board) }
        app.center.onFailure = { Issue.record("不该弹窗：\($0) \($1)") }
        board.clearContents(); board.setString("旧内容", forType: .string)
        ocr = try #require(try app.runtime.activate("ocr.text").0 as? OcrComponent)
        if isUnseen { ocr.present = { _, _, onClose in Unshown(onClose) } }
    }
    private(set) var ocr: OcrComponent!
    func end() { session?.close(); board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }
    var panel: OverlayPanel? { session?.stages.first?.panel }
    func drag(_ rect: CGRect = Written.text) {
        guard let panel else { return }
        guard panel.isVisible else {                                             // 没上屏的窗口收不到鼠标事件，直接交给选区层
            panel.overlay.send(.down(CGPoint(x: rect.minX * 2, y: rect.minY * 2))); panel.overlay.send(.dragged(CGPoint(x: rect.maxX * 2, y: rect.maxY * 2)))
            return panel.overlay.send(.up)
        }
        for (type, x, y) in [(NSEvent.EventType.leftMouseDown, rect.minX, rect.minY), (.leftMouseDragged, rect.midX, rect.midY), (.leftMouseDragged, rect.maxX, rect.maxY), (.leftMouseUp, rect.maxX, rect.maxY)] {
            panel.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: panel.frame.height - y), modifierFlags: [], timestamp: 0,
                                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
    }
    func key(_ code: UInt16, _ text: String) {
        guard let panel else { return }
        panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                         characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
    }
    func tool(_ id: String) -> ToolButton? {
        func find(_ view: NSView) -> ToolButton? { (view as? ToolButton).flatMap { $0.identifier?.rawValue == id ? $0 : nil } ?? view.subviews.lazy.compactMap(find).first }
        return panel?.overlay.toolbar.flatMap(find)
    }
    func click(_ id: String) throws { let button = try #require(tool(id)); _ = button.sendAction(button.action, to: button.target) }
    func start(_ action: ActionID) async throws -> Task<Result<Content, ActionError>, Never> {
        session = nil
        let task = try app.center.start(Invocation(action: action, source: .hotkey))
        try #require(await eventually { session != nil })
        drag()
        return task
    }
    /// 系统识别第一次要准备十几秒；两份应用同时第一次用时会直接报错，再认就好。
    func read(_ flow: () -> InlineFlow?) async -> Bool {
        guard await eventually({ flow() != nil }) else { return false }
        for _ in 0..<40 {
            // 卡比模型晚一拍，那之前回车不起作用。
            if await eventually({ flow()?.model.hasText == true && flow()?.card.primary != nil }) { return flow()!.model.rows.map(\.text) == ["Login failed", "Permission denied"] }
            if case .failed = flow()?.model.phase { flow()?.press() }
        }
        return false
    }
    var text: String? { board.string(forType: .string) }
}

/// 窗口都不上屏，随时能跑。
@MainActor @Suite(.serialized) struct 选区识字装配 {
    @Test(.timeLimit(.minutes(3))) func 截图识字_松手出卡_回车复制文字只写一次() async throws {
        let rig = try Rig(isUnseen: true), change = rig.board.changeCount
        defer { rig.end() }
        let task = try await rig.start(OcrID.region)
        #expect(await rig.read { rig.ocr.region?.flow } && rig.board.changeCount == change)
        rig.key(36, "\r")
        _ = try await task.value.get()
        #expect(rig.text == "Login failed\nPermission denied" && rig.board.changeCount == change + 1 && rig.board.data(forType: .png) == nil && rig.ocr.windows.isEmpty)
        #expect(await eventually { rig.app.ledger.entries().isEmpty })
    }
    @Test(.timeLimit(.minutes(3))) func 截图工具栏的识字_点亮_回车是文字不是图_换工具与Esc都撤卡() async throws {
        let rig = try Rig(isUnseen: true), change = rig.board.changeCount, id = OcrID.recognize.rawValue
        defer { rig.end() }
        var said: [String] = []
        rig.ocr.voice = .init(isSeen: { $0.window != nil }, announce: { said.append($0) })
        let task = try await rig.start("capture.shot.region")
        try #require(await eventually { rig.tool(id) != nil })
        try rig.click(id)
        #expect(await rig.read { rig.ocr.inline } && rig.tool(id)?.isOn == true)
        #expect(said.first == "识别中" && said.last == "Login failed\nPermission denied")   // 挂上就念
        let first = try #require(rig.ocr.inline)
        rig.key(53, "\u{1b}")                                                    // 先收卡，选区还在
        #expect(rig.ocr.inline == nil && first.model.isClosed && rig.session?.stages.isEmpty == false)
        #expect(await eventually { rig.tool(id)?.isOn == false })

        try rig.click(id)
        #expect(await rig.read { rig.ocr.inline })
        let second = try #require(rig.ocr.inline)
        rig.key(124, "\u{F703}")                                                 // 挪框，卡当场撤掉
        #expect(rig.ocr.inline == nil && second.model.isClosed && second.model.rows.isEmpty)

        try rig.click(id)
        #expect(await rig.read { rig.ocr.inline } && rig.board.changeCount == change)
        rig.key(36, "\r")
        _ = await task.value
        #expect(rig.text == "Login failed\nPermission denied" && rig.board.changeCount == change + 1 && rig.board.data(forType: .png) == nil)
        #expect(await eventually { rig.app.ledger.entries().isEmpty } && rig.ocr.windows.isEmpty)
    }
    @Test(.timeLimit(.minutes(3))) func 从截图工具栏转去校对_选区先收起_带着结果() async throws {
        let rig = try Rig(isUnseen: true), change = rig.board.changeCount
        defer { rig.end() }
        let task = try await rig.start("capture.shot.region")
        try #require(await eventually { rig.tool(OcrID.recognize.rawValue) != nil })
        try rig.click(OcrID.recognize.rawValue)
        #expect(await rig.read { rig.ocr.inline })
        rig.ocr.inline?.review()
        _ = await task.value
        #expect(rig.session?.stages.isEmpty == true && rig.ocr.windows.count == 1 && rig.ocr.windows[0].model.rows.count == 2 && rig.board.changeCount == change)
        (rig.ocr.windows[0].view as? Unshown)?.onClose()
        #expect(await eventually { rig.app.ledger.entries().isEmpty })
    }
}

/// 真的显示出来：键盘在选区层里，前台不变；校对窗口拿得到键盘。
@MainActor @Suite(.serialized, .ownsScreen) struct 选区识字接入 {
    @Test(.timeLimit(.minutes(3))) func 按键框选回车三步_不抢前台() async throws {
        let rig = try Rig(isUnseen: false), front = NSWorkspace.shared.frontmostApplication
        defer { rig.end() }
        let task = try await rig.start(OcrID.region)
        #expect(await rig.read { rig.ocr.region?.flow })
        let panel = try #require(rig.panel), card = try #require(rig.ocr.region?.flow?.card)
        panel.contentView?.layoutSubtreeIfNeeded()
        #expect(panel.isKeyWindow && card.window === panel && card.frame.size == CGSize(width: 470, height: 123) && NSWorkspace.shared.frontmostApplication == front)
        press(36, "\r", in: panel)
        _ = try await task.value.get()
        #expect(rig.text == "Login failed\nPermission denied" && !panel.isVisible && NSWorkspace.shared.frontmostApplication == front && rig.app.ledger.entries().isEmpty)
    }
    @Test(.timeLimit(.minutes(3))) func 在框里点一下不是复制_转去校对后窗口拿到键盘() async throws {
        let rig = try Rig(isUnseen: false), change = rig.board.changeCount
        defer { rig.ocr.windows.forEach { ($0.view as? ReviewController)?.window.close() }; rig.end() }
        let task = try await rig.start(OcrID.region)
        #expect(await rig.read { rig.ocr.region?.flow })
        let panel = try #require(rig.panel)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {            // 走应用的分发，本地监听才听得到
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: Written.text.midX, y: panel.frame.height - Written.text.midY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
        }
        #expect(await eventually { rig.ocr.region?.isClick == true })
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.board.changeCount == change && panel.isVisible)
        rig.ocr.region?.flow?.review()
        _ = try await task.value.get()
        let controller = try #require(rig.ocr.windows.first?.view as? ReviewController)
        #expect(await eventually { controller.window.isKeyWindow } && !panel.isVisible && controller.model.rows.count == 2)
    }
}
