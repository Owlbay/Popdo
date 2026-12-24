import AppKit
@testable import CaptureEditor
import Contracts
import Foundation
import ImageIO
@testable import MacToolkit
import Testing
import UniformTypeIdentifiers

/// 真实装配、真实主菜单与按键分发。剪贴板换成独立命名的一份，保存面板直接给出位置，权限一律拒绝。
@MainActor @Suite(.serialized, .ownsScreen) final class 编辑窗口接入 {
    static let account = "zhangsan@example.com"
    let folder = temporaryFolder(), board = NSPasteboard(name: .init("test.editor.\(UUID().uuidString)")), permissions = NoPermissions(), desk = FakeDesk()
    private(set) var app: Composition!
    var target: URL { folder.appending(path: "导出.png") }

    init() {
        let board = board, target = target
        app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: folder.appending(path: "Data"), permissions: permissions, focus: desk.focus, registrations: [
            .editor, Registration(services: { app in
                app.capabilities.register(.clipboard) { SystemClipboard(owner: $0, pasteboard: board) }
                app.capabilities.register(.imageFiles) { SystemImageFiles(owner: $0) { _ in target } }
            }),
        ], plugins: Composition.plugins(from: Composition.pluginHeaders, [.editor]))
        NSApp.mainMenu = MainMenu.make()
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// 白底，账号写在图上，也写进文件的各种元数据。
    func source() throws -> URL {
        let context = CGContext(data: nil, width: 800, height: 260, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 800, height: 260))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (Self.account as NSString).draw(at: CGPoint(x: 80, y: 130), withAttributes: [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black])
        NSGraphicsContext.current = nil
        let url = folder.appending(path: "旧截图.png"), out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(out, context.makeImage()!, [
            kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGDescription: Self.account, kCGImagePropertyPNGAuthor: Self.account, kCGImagePropertyPNGTitle: Self.account],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: Self.account], kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: Self.account],
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(out))
        #expect(try Data(contentsOf: url).range(of: Data(Self.account.utf8)) != nil)          // 源文件里确实有
        return url
    }
    func open() async throws -> EditorController {
        _ = try await app.center.start(Invocation(action: "capture.editor.open", source: .intake, input: .file(FileRef(source(), grant: .drop)))).value.get()
        let editor = try #require((app.runtime.liveInstance(of: "capture.editor") as? EditorComponent)?.editors.last)
        try #require(await eventually { editor.window.isKeyWindow && editor.window.firstResponder === editor.view })
        return editor
    }
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ editor: EditorController) {
        NSApp.sendEvent(NSEvent.mouseEvent(with: type, location: editor.view.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: editor.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    }
    func redact(_ editor: EditorController) {
        press(7, "x", in: editor.window)
        mouse(.leftMouseDown, 60, 60, editor); mouse(.leftMouseDragged, 300, 100, editor); mouse(.leftMouseDragged, 700, 150, editor); mouse(.leftMouseUp, 700, 150, editor)
    }
    func finish() async throws {
        let component = app.runtime.liveInstance(of: "capture.editor") as? EditorComponent
        for editor in component?.editors ?? [] { editor.close(); await editor.finishWork() }
        #expect(app.ledger.entries().filter { $0.holders.contains { $0.component == "capture.editor" } }.isEmpty)
        #expect(permissions.asked == 0)
        board.releaseGlobally()
    }
    /// 字节、像素、元数据三样都查。
    func check(_ data: Data, _ name: String) throws {
        for encoding in [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian] { #expect(data.range(of: Self.account.data(using: encoding)!) == nil, "\(name)") }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { Issue.record("\(name) 不是图像"); return }
        #expect(CGImageSourceGetCount(source) == 1 && image.width == 800 && image.height == 260)
        #expect(!"\(CGImageSourceCopyPropertiesAtIndex(source, 0, nil)!)".contains("zhangsan"))
        #expect((CGImageSourceCopyMetadataAtIndex(source, 0, nil).flatMap { CGImageMetadataCopyTags($0) as? [Any] } ?? []).allSatisfy { !"\($0)".contains("zhangsan") })
        for x in stride(from: 60, to: 700, by: 7) { for y in stride(from: 60, to: 150, by: 5) where pixel(image, x, y) != [0, 0, 0, 255] { Issue.record("\(name) 露出 \(x),\(y)"); return } }
    }

    @Test func 拖入旧图_遮住账号_剪贴板每种格式和另存文件都不含账号_原文件不动() async throws {
        let editor = try await open(), original = try Data(contentsOf: folder.appending(path: "旧截图.png"))
        redact(editor); #expect(editor.canvas.document.marks.map(\.title) == ["遮挡"])
        press(8, "c", .command, in: editor.window)
        #expect(await eventually { editor.canvas.notice?.text == "已复制" })
        let types = Set((board.types ?? []) + (board.pasteboardItems ?? []).flatMap(\.types))
        #expect(types.contains(.png) && board.pasteboardItems?.count == 1)
        for type in types { try check(#require(board.data(forType: type)), type.rawValue) }

        press(1, "s", .command, in: editor.window)
        #expect(await eventually { editor.canvas.notice?.text == "已保存" })
        let saved = try Data(contentsOf: target)
        try check(saved, "另存文件")
        #expect(Set(chunks(saved)).isSubset(of: ["IHDR", "sRGB", "iCCP", "gAMA", "cHRM", "pHYs", "eXIf", "IDAT", "IEND"]))
        #expect(try Data(contentsOf: folder.appending(path: "旧截图.png")) == original)
        #expect(!editor.isClosed && editor.window.isVisible)
        try await finish()
    }
    func chunks(_ png: Data) -> [String] {
        var out: [String] = [], at = 8
        while at + 8 <= png.count {
            let length = png[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            out.append(String(decoding: png[at + 4..<at + 8], as: UTF8.self))
            at += 12 + length
        }
        return out
    }

    /// 从别的应用里触发时本应用在后台，`.ownsScreen` 保证每个用例都从这里开始。
    @Test func 应用在后台时打开_画布到前台并拿到键盘() async throws {
        #expect(!isInFront)
        let editor = try await open()
        #expect(await eventually { isInFront } && NSApp.keyWindow === editor.window)
        try await finish()
    }
    @Test func 主菜单的撤销_重做_拷贝在画布_输入框里都到位() async throws {
        let editor = try await open(), window = editor.window
        redact(editor)
        press(6, "z", .command, in: window); #expect(editor.canvas.document.marks.isEmpty)
        press(6, "Z", [.command, .shift], in: window); #expect(editor.canvas.document.marks.count == 1)
        press(17, "t", in: window)
        mouse(.leftMouseDown, 100, 200, editor); mouse(.leftMouseUp, 100, 200, editor)
        let input = try #require(editor.view.typingView)
        #expect(window.firstResponder === input)
        input.insertText("看这里", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.canvas.document.marks.count == 2)
        press(6, "z", .command, in: window); #expect(input.string.isEmpty && editor.canvas.document.marks.count == 1 && editor.view.typingView === input)
        press(6, "Z", [.command, .shift], in: window); #expect(input.string == "看这里")
        input.setSelectedRange(NSRange(location: 3, length: 0))                                // 没选中文字：⌘C 复制整张图
        press(8, "c", .command, in: window)
        #expect(await eventually { editor.canvas.notice?.text == "已复制" })
        #expect(board.data(forType: .png) != nil && editor.canvas.document.marks.count == 2)
        try await finish()
    }
    @Test func 真实按键连按Esc不丢修改_CmdW也会问_不保存后焦点交还原应用() async throws {
        let editor = try await open(), window = editor.window
        redact(editor)
        for _ in 0..<6 { press(53, "\u{1b}", in: window.attachedSheet ?? window); await Task.yield() }
        #expect(!editor.isClosed && editor.canvas.document.marks.count == 1)
        if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
        #expect(await eventually { window.attachedSheet == nil })
        #expect(await eventually { if window.attachedSheet == nil { press(13, "w", .command, in: window) }; return window.attachedSheet != nil })
        #expect(!editor.isClosed && desk.given.isEmpty)
        try await click("不保存", in: "保存这张图的修改？")
        #expect(await eventually { editor.isClosed && desk.given == [desk.a] })
        try await finish()
    }
    /// 真实的打开面板：贴在窗口上，停用时跟着收起，不留下等它的任务。
    @Test func 选图片的面板开着时停用_面板收起账上归零() async throws {
        let editor = try await open()
        press(31, "o", .command, in: editor.window)
        try #require(await eventually { editor.window.attachedSheet is NSOpenPanel })
        #expect((editor.window.attachedSheet as? NSOpenPanel)?.allowedContentTypes.contains(.image) == false)   // 不然 SVG 也选得中
        try await app.runtime.disable(["capture.editor"])
        #expect(editor.isClosed && !NSApp.windows.contains { $0 is NSOpenPanel && $0.isVisible })
        try await finish()
    }
    @Test func 退出时逐项询问_取消则留下继续编辑() async throws {
        let editor = try await open()
        redact(editor)
        let other = try await open()
        redact(other)
        var quit = Task { await app.prepareToQuit() }
        #expect(await eventually { !sheets("2 张编辑中的图片没有保存。").isEmpty })
        try await click("逐项保存…", in: "退出前保存？")
        try #require(await eventually { UnsavedProbe.window != nil })
        #expect(UnsavedProbe.window?.title == "退出前，处理 2 项未保存内容" && UnsavedProbe.labels().filter { $0 == "旧截图" }.count == 2)
        try await UnsavedProbe.press("取消")
        #expect(await quit.value == .cancelled)
        #expect(!editor.isClosed && !other.isClosed && editor.canvas.document.marks.count == 1 && other.canvas.document.marks.count == 1)
        other.close()

        quit = Task { await app.prepareToQuit() }                          // 只剩一项就单独问
        try await click("保存…", in: "保存「旧截图」？")
        #expect(await quit.value == nil && editor.isClosed)
        try check(Data(contentsOf: target), "退出时保存")
        try await finish()
    }
    @Test func 截图插件列出编辑组件_动作不冲突() {
        let plugin = app.center.catalog.plugins.first { $0.id == "capture" }
        #expect(plugin?.title == "截图" && plugin?.components.contains { $0.id == "capture.editor" } == true && app.center.catalog.conflicts.isEmpty)
        #expect(app.runtime.liveInstance(of: "capture.editor") == nil)                         // 只列出不创建
    }
}
