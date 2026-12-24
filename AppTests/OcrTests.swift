import AppKit
import Contracts
@testable import MacToolkit
@testable import OCRVision
import PluginRuntime
import Testing

/// 装配后的真实应用里走一遍：真的校对窗口、按键分发与系统识别。剪贴板是自己命名的，不碰用户的。
@MainActor @Suite(.serialized, .ownsScreen) struct 识字接入 {
    let app: Composition, board = NSPasteboard(name: .init("MacToolkitTests-\(UUID().uuidString)"))
    init() {
        app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: temporaryFolder(), permissions: NoPermissions(),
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
}
