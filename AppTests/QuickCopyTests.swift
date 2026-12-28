import AppKit
import Contracts
import CoreText
import Look
import OCRCommon
@testable import OCRVision
import PluginRuntime
@testable import Popdo
@testable import Selection
import StillCapture
import Testing

/// 屏幕正中 800×200 像素的一块里写着两行字，其余是白的。不碰真实屏幕。
private struct Written: StillCapture {
    static func region(on display: ScreenTarget.Display) -> CGRect { CGRect(x: (display.pixelWidth - 800) / 2, y: (display.pixelHeight - 200) / 2, width: 800, height: 200) }
    func checkAccess() throws(ActionError) {}
    func canExcludeOwnWindows() async throws(ActionError) -> Bool { true }
    func windows(on display: ScreenTarget.Display) async throws(ActionError) -> [WindowCandidate] { [] }
    func capture(_ target: ScreenTarget) async throws(ActionError) -> CapturedFrame {
        guard case .display(let display) = target,
              let context = CGContext(data: nil, width: display.pixelWidth, height: display.pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw .stale }
        context.setFillColor(.white); context.fill(CGRect(x: 0, y: 0, width: display.pixelWidth, height: display.pixelHeight))
        let region = Self.region(on: display), font = CTFontCreateWithName("Menlo" as CFString, 32, nil)
        for (index, text) in ["Login failed", "Permission denied"].enumerated() {
            context.textPosition = CGPoint(x: region.minX + 30, y: CGFloat(display.pixelHeight) - region.minY - 70 - CGFloat(index) * 70)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font])), context)
        }
        return CapturedFrame(image: context.makeImage()!, scale: display.scale)
    }
}
@MainActor private final class Notes: Notices {
    var shown: [Notice] = []
    func show(_ notice: Notice, onButton: (@MainActor () -> Void)?) { shown.append(notice) }
    func dismiss(key: String) {}
}
/// 一开始选就说没有权限，不出任何窗口。
@MainActor private final class Refusing: SelectionService {
    func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession { throw .needsPermission(.screenCapture) }
}
@MainActor private final class NoDesk: OcrDesk {
    func recognizeOnDevice(_ image: ImageRef, progress: @escaping (Int, Int) -> Void) async throws(ActionError) -> Recognition { throw .cancelled }
    func openReview(_ image: ImageRef, origin: OcrOrigin, result: Recognition?) throws(ActionError) { image.release() }
}

/// 不显示任何窗口。
@MainActor @Suite final class 取字登记 {
    private let folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func 正式登记表里领得到_各项服务也接上了() async throws {
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder,
                              permissions: NoPermissions(), focus: FakeDesk().focus)
        app.capabilities.register(.selection) { _ in Refusing() }
        let quick = try app.capabilities.context(for: app.ledger.host, manifest: OcrComponent.manifest).service(.ocrQuickCopy)
        // 走到了框选这一步，说明不缺选区与剪贴板。
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { try await quick.run(Invocation(action: OcrID.quickCopy, source: .menu), desk: NoDesk()) }
        // 功能页与快捷键页的三行：照画板 LangSetOcr 的次序，取字默认不绑键、也不给建议键。
        app.shortcuts.start()
        defer { app.shortcuts.stop() }
        #expect(OcrComponent.manifest.actions.compactMap { app.shortcuts.row($0.id)?.title } == ["截图 OCR", "框选取字并复制", "框选公式转 LaTeX", "识别剪贴板图片"])
        #expect(app.center.catalog.action(OcrID.quickCopy)?.suggestedKey == nil && app.shortcut(OcrID.quickCopy) == nil)
    }
}

/// 真的选区层、鼠标事件与系统识别；画面、提示与剪贴板的名字是假的。
@MainActor @Suite(.serialized, .ownsScreen) struct 取字接入 {
    private let app: Composition, board = NSPasteboard(name: .init("PopdoTests-\(UUID().uuidString)")), notes = Notes(), permissions = NoPermissions()
    init() {
        permissions.granted = [.screenCapture]
        let mine: [Registration] = [.ocrVision, .ocrQuickCopy]
        app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: temporaryFolder(), permissions: permissions, focus: FocusKeeper(),
                          registrations: mine + [Registration(services: { [board, notes] app in
            let center = SelectionCenter(capture: Written(), curtain: app.curtain, events: app.systemEvents)
            app.capabilities.register(.selection) { center.service(for: $0) }
            app.capabilities.register(.clipboard) { SystemClipboard(owner: $0, pasteboard: board) }
            app.capabilities.register(.notices) { _ in notes }
        })], plugins: Composition.plugins(from: Composition.pluginHeaders, mine))
        board.clearContents(); board.setString("旧内容", forType: .string)
    }
    private var overlay: OverlayPanel? { NSApp.windows.lazy.compactMap { $0 as? OverlayPanel }.first { $0.isVisible && $0.isKeyWindow } }

    @Test(.timeLimit(.minutes(2))) func 按键拖选两步_松手就复制_选区收起_提示贴着选区() async throws {
        defer { board.releaseGlobally() }
        let front = NSWorkspace.shared.frontmostApplication, change = board.changeCount
        let task = try app.center.start(Invocation(action: OcrID.quickCopy, source: .hotkey))
        try #require(await eventually { overlay != nil })
        let panel = try #require(overlay)
        #expect(NSWorkspace.shared.frontmostApplication == front)                         // 框选途中也不抢前台
        let display = try #require(ScreenTargets.displays().first { display in NSScreen.screens.contains { $0.frame == panel.frame && ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.id } })
        let region = Written.region(on: display).applying(CGAffineTransform(scaleX: 1 / display.scale, y: 1 / display.scale))
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            NSApp.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: panel.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        mouse(.leftMouseDown, region.minX, region.minY); mouse(.leftMouseDragged, region.midX, region.midY)
        mouse(.leftMouseDragged, region.maxX, region.maxY); mouse(.leftMouseUp, region.maxX, region.maxY)
        // 选区服务不再给这一条另垫底板。
        #expect(await eventually { panel.overlay.toolbar?.isHidden == false } && panel.overlay.toolbar?.subviews.contains { $0 is FloatingPlate } == false)
        _ = try await task.value.get()
        #expect(board.string(forType: .string) == "Login failed\nPermission denied" && board.changeCount == change + 1)
        #expect(!panel.isVisible && NSWorkspace.shared.frontmostApplication == front && app.ledger.entries().isEmpty)
        #expect(notes.shown.map(\.title) == ["已复制"])
        guard case .near(let area)? = notes.shown.first?.place else { Issue.record("提示没有贴着选区"); return }
        #expect(area == region.offsetBy(dx: CGDisplayBounds(display.id).minX, dy: CGDisplayBounds(display.id).minY))
    }
    @Test func 选的时候按Esc_剪贴板还是旧内容() async throws {
        defer { board.releaseGlobally() }
        let task = try app.center.start(Invocation(action: OcrID.quickCopy, source: .hotkey))
        try #require(await eventually { overlay != nil })
        press(53, "\u{1b}", in: try #require(overlay))
        await #expect(throws: ActionError.cancelled) { try await task.value.get() }
        #expect(board.string(forType: .string) == "旧内容" && notes.shown.isEmpty && app.ledger.entries().isEmpty)
    }
}
