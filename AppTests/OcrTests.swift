import AppKit
import Contracts
import ExternalRequests
@testable import MacToolkit
import OCRCommon
@testable import OCRVision
import PluginRuntime
import Providers
import Testing

/// 什么都存不下的钥匙串，不碰用户的。
private struct NoSecrets: SecretStore {
    func read(_ id: String) async throws(ExternalError) -> Secret { throw .unauthorized }
    func write(_ secret: Secret, _ id: String) async -> Bool { false }
    func delete(_ id: String) async -> Bool { true }
    func ids() async -> [String]? { [] }
}
/// 正式的登记表，不显示窗口，也不发请求。
@MainActor @Suite struct 外接识字接入 {
    @Test func 登记后能添加两种服务_识字领得到_没测过的写明原因() async throws {
        let app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: temporaryFolder(), permissions: NoPermissions(), secrets: NoSecrets())
        #expect(app.providers.kinds.filter { $0.uses.contains(.ocr) }.map(\.title) == ["模型接口", "PaddleOCR"])
        let source = try app.capabilities.context(for: app.ledger.host, manifest: OcrComponent.manifest).service(.ocrEngines)
        #expect(source.engines.isEmpty && source.preferred == nil)
        var changes = 0
        let watch = source.changes.observe { changes += 1 }
        var draft = ProviderDraft(.paddleOCR, for: .ocr)
        draft.values[.address] = "http://127.0.0.1:8080"
        try await app.providers.save(draft)
        #expect(changes == 1 && source.engines.map(\.info.title) == ["PaddleOCR"] && source.engines[0].info.problem == "要先测试")
        app.providers.setSystemOnly(true)
        #expect(source.engines.isEmpty && app.ledger.entries().isEmpty)
        _ = watch
    }
}

/// 装配后的真实应用里走一遍：真的校对窗口、按键分发与系统识别。剪贴板是自己命名的，不碰用户的。
@MainActor @Suite(.serialized, .ownsScreen) struct 识字接入 {
    let app: Composition, board = NSPasteboard(name: .init("MacToolkitTests-\(UUID().uuidString)"))
    init() {
        app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: temporaryFolder(), permissions: NoPermissions(), focus: FocusKeeper(),
                          registrations: [.ocrVision], plugins: Composition.plugins(from: Composition.pluginHeaders, [.ocrVision]))
        app.capabilities.register(.clipboard) { [board] in SystemClipboard(owner: $0, pasteboard: board) }
    }
    private var windows: [ReviewController] { (app.runtime.liveInstance(of: "ocr.text") as? OcrComponent)?.windows.compactMap { $0.view as? ReviewController } ?? [] }
    private func copy(_ lines: [String]) throws {
        let image = NSImage(size: CGSize(width: 420, height: 40 * lines.count + 20), flipped: true) { area in
            NSColor.white.setFill(); area.fill()
            for (index, line) in lines.enumerated() { line.draw(at: CGPoint(x: 20, y: 14 + index * 40), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 16, weight: .regular), .foregroundColor: NSColor.black]) }
            return true
        }
        board.clearContents()
        board.setData(try #require(image.tiffRepresentation), forType: .tiff)
    }

    @Test(.timeLimit(.minutes(2))) func 只开识字_识别剪贴板图片_键盘改字并复制_关窗后放干净() async throws {
        defer { windows.forEach { $0.window.close() }; board.releaseGlobally() }
        #expect(app.center.catalog.components.map(\.id) == ["ocr.text"] && app.runtime.state(of: "ocr.text") == .idle)
        try copy(["Login failed", "Permission denied"])
        let change = board.changeCount
        _ = try await app.center.start(Invocation(action: "ocr.text.clipboard", source: .menu)).value.get()
        let controller = try #require(windows.first), window = controller.window, model = controller.model
        #expect(window.isVisible && window.frame.size == CGSize(width: 900, height: 440) && window.title == "识字 剪贴板")
        #expect(await eventually { window.isKeyWindow })
        // 第一次识别可能要十几秒。
        for _ in 0..<40 where model.phase != .ready { _ = await eventually { model.phase == .ready } }
        #expect(model.rows.map(\.text) == ["Login failed", "Permission denied"] && board.changeCount == change)

        // 主菜单也有「拷贝」「关闭窗口」，一次按键只能有一方处理。
        let menu = NSApp.mainMenu
        NSApp.mainMenu = MainMenu.make()
        defer { NSApp.mainMenu = menu }
        #expect(await eventually { window.firstResponder === controller.body.table })
        model.isCropping = true
        press(53, "\u{1b}", in: window)
        #expect(!model.isCropping && window.isVisible && window.firstResponder === controller.body.table)
        press(49, " ", in: window)
        #expect(model.chosen.map(\.id) == [0])
        press(36, "\r", in: window); press(18, "1", in: window)
        #expect(model.rows[0].text == "Login failed1")
        press(36, "\r", .command, in: window)
        #expect(await eventually { board.string(forType: .string) == "Login failed1" })
        press(36, "\r", in: window)
        press(0, "a", .command, in: window)
        press(8, "c", .command, in: window)
        #expect(await eventually { board.string(forType: .string) == "Login failed1\nPermission denied" })

        press(13, "w", .command, in: window)
        #expect(await eventually { windows.isEmpty && app.ledger.entries().isEmpty } && !window.isVisible)
    }
    /// 贴图、编辑器交来的图：来源一改这边当场清空，窗口留着、键盘还在它手里；关窗后回到原来的应用。
    @Test(.timeLimit(.minutes(2))) func 来源改过就清空_键盘还能关窗_焦点回原应用() async throws {
        defer { windows.forEach { $0.window.close() }; board.releaseGlobally() }
        let front = NSWorkspace.shared.frontmostApplication, source = ContentSource()
        try copy(["Login failed"])
        let picture = try #require(NSImage(pasteboard: board)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let image = try ImageRef(copying: picture, scale: 1, owner: app.ledger.host)
        _ = try await app.center.start(Invocation(action: OcrID.recognize, source: .pinMenu, input: .image(image), version: source.current)).value.get()
        image.release()
        let controller = try #require(windows.first), window = controller.window
        #expect(await eventually { window.isKeyWindow })
        for _ in 0..<40 where controller.model.phase != .ready { _ = await eventually { controller.model.phase == .ready } }
        #expect(controller.model.rows.map(\.text) == ["Login failed"])
        source.advance()
        #expect(await eventually { controller.model.rows.isEmpty } && controller.model.picture == nil && window.isVisible && window.isKeyWindow)
        let menu = NSApp.mainMenu
        NSApp.mainMenu = MainMenu.make()   // ⌘W 由它分发
        defer { NSApp.mainMenu = menu }
        press(13, "w", .command, in: window)
        #expect(await eventually { windows.isEmpty && app.ledger.entries().isEmpty } && !window.isVisible)
        #expect(await eventually { NSWorkspace.shared.frontmostApplication == front })
    }
}
