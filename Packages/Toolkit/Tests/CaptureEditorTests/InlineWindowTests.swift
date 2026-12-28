import AppKit
@testable import CaptureEditor
import Contracts
import Testing
import ToolkitTestSupport

/// 扮演贴图：一扇真的浮窗。要画布完成时只对子窗口说一声，与贴图的做法相同。
private final class PinStandIn: NSPanel {
    private(set) var closes = 0
    convenience init(_ frame: CGRect) {
        self.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isReleasedWhenClosed = false; hidesOnDeactivate = false
        backgroundColor = .white
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func performClose(_ sender: Any?) { closes += 1; childWindows?.forEach { $0.performClose(nil) } }
}

/// 扮演用户正在打字的地方。
private final class Elsewhere: NSPanel {
    convenience init(_ frame: CGRect) {
        self.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false; hidesOnDeactivate = false
    }
    override var canBecomeKey: Bool { true }
}

extension 画布窗口 {
    /// 盖在贴图上的画布：藏起、回来、前后次序都由系统的父子窗口带着走，只有真的上屏才测得到。
    @MainActor @Suite struct 贴图上的画布 {
        let studio = Studio()
        var bench: Bench { studio.bench }

        private func open() async throws -> (pin: PinStandIn, editor: InlineEditor, result: Task<Content?, Never>) {
            let area = try #require(NSScreen.screens.first).visibleFrame
            let pin = PinStandIn(CGRect(x: area.midX, y: area.midY, width: 200, height: 150))
            pin.orderFrontRegardless()
            let image = try ImageRef(copying: TestImage.make(width: 400, height: 300), scale: 2, owner: bench.ledger.host)
            let target = ScreenTarget.window(.init(number: CGWindowID(pin.windowNumber), processID: getpid()))
            let result = Task { [bench] in
                defer { image.release() }
                return try? await bench.run("capture.editor.inline", from: .pinInline, input: .image(image), target: target)
            }
            #expect(await eventually { bench.instance(EditorComponent.self)?.inlines.first?.panel.isVisible == true })
            return (pin, try #require(bench.instance(EditorComponent.self)?.inlines.first), result)
        }
        private func draw(_ editor: InlineEditor) { editor.canvas.change { $0.marks.append(Mark(shape: .line(CGPoint(x: 40, y: 40), CGPoint(x: 240, y: 180)), ink: .red, size: 6)) } }
        private func close(_ pin: PinStandIn, _ editor: InlineEditor) async throws {
            #expect(await eventually { editor.isClosed })
            #expect(!editor.panel.isVisible && !editor.bar.isVisible && pin.childWindows?.isEmpty != false)
            pin.close()
            try await studio.close()
        }

        @Test func 盖在贴图上面_工具条又在画布上面_本应用不到前台() async throws {
            let front = NSWorkspace.shared.frontmostApplication, (pin, editor, result) = try await open()
            #expect(editor.panel.parent === pin && editor.bar.parent === editor.panel && editor.panel.frame == pin.frame && editor.panel.level == pin.level && editor.bar.level == pin.level)
            let order = (NSWindow.windowNumbers(options: []) ?? []).map(\.intValue).filter([editor.bar, editor.panel, pin].map(\.windowNumber).contains)
            #expect(order == [editor.bar, editor.panel, pin].map(\.windowNumber))
            #expect(editor.panel.isKeyWindow && NSWorkspace.shared.frontmostApplication == front)
            editor.done(); _ = await result.value
            try await close(pin, editor)
        }
        @Test func 贴图藏起再回来_画布与工具条跟着_标注都在_不抢键盘() async throws {
            let (pin, editor, result) = try await open()
            draw(editor)
            pin.orderOut(nil)
            #expect(!editor.panel.isVisible && !editor.bar.isVisible)                 // 当场就藏好，截图不用多等
            pin.orderFrontRegardless()
            #expect(await eventually { editor.panel.isVisible && editor.bar.isVisible })
            #expect(editor.panel.parent === pin)
            #expect(editor.bar.parent === editor.panel)
            #expect(editor.panel.frame == pin.frame)
            #expect(!editor.panel.isKeyWindow)
            #expect(!editor.bar.isKeyWindow)
            #expect(editor.canvas.document.marks.count == 1 && editor.canvas.canUndo && !editor.isFinishing)
            editor.done()
            let made = await result.value; #expect(made?.kind == .image); made?.release()
            try await close(pin, editor)
        }
        /// 藏起之前键盘就在别处，或藏起之后去了别处，都不能被拿走；要用时点一下画布。
        @Test(arguments: [true, false]) func 键盘在别处时贴图回来_键盘留在原处_点画布才拿到(_ isBefore: Bool) async throws {
            let (pin, editor, result) = try await open(), other = Elsewhere(CGRect(x: pin.frame.minX - 60, y: pin.frame.minY, width: 40, height: 40))
            other.orderFrontRegardless()
            if isBefore { other.makeKey() }
            pin.orderOut(nil)
            #expect(!editor.panel.isKeyWindow)
            if !isBefore { other.makeKey() }
            #expect(other.isKeyWindow)
            pin.orderFrontRegardless()
            #expect(other.isKeyWindow)
            #expect(await eventually { editor.panel.isVisible && editor.bar.isVisible })
            try await Task.sleep(for: .milliseconds(100))                             // 系统的通知晚一拍才到，之后也不能抢
            #expect(other.isKeyWindow)
            #expect(!editor.panel.isKeyWindow)
            #expect(!editor.bar.isKeyWindow)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                editor.panel.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: 100, y: 75), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: editor.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            #expect(editor.panel.isKeyWindow)
            other.close()
            editor.done(); await result.value?.release()                              // 那一下可能画了一点
            try await close(pin, editor)
        }
        /// 询问窗在普通层级。
        @Test func 贴图让到普通层级_画布与工具条跟着_再升回来() async throws {
            let (pin, editor, result) = try await open()
            for level in [NSWindow.Level.normal, .floating] {
                pin.level = level
                #expect(editor.panel.level == level && editor.bar.level == level)
            }
            editor.done(); _ = await result.value
            try await close(pin, editor)
        }
        @Test func 在画布上按关闭_转告贴图_贴图再让画布完成() async throws {
            let (pin, editor, result) = try await open()
            draw(editor)
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: editor.panel.windowNumber, context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13)!
            #expect(editor.panel.performKeyEquivalent(with: event) && pin.closes == 1 && editor.isFinishing)
            let made = await result.value; #expect(made?.kind == .image); made?.release()
            try await close(pin, editor)
        }
        /// 文字框在工具条那扇窗里：打字时键盘在那边，点一下画布就回来，这一下也照样画上。
        @Test func 水印的文字框拿得到键盘_点画布交还_字不丢() async throws {
            let (pin, editor, result) = try await open()
            editor.canvas.styles.watermark.text = ""
            editor.canvas.select(Tool.watermark)
            #expect(await eventually { editor.writing != nil && editor.bar.isKeyWindow })
            editor.writing?.insertText("内部", replacementRange: NSRange(location: NSNotFound, length: 0))
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                editor.panel.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: 100, y: 75), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: editor.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            #expect(editor.writing == nil && editor.panel.isKeyWindow && !editor.bar.isKeyWindow && editor.canvas.document.watermark?.text == "内部")
            editor.done()
            let made = await result.value; #expect(made?.kind == .image); made?.release()
            try await close(pin, editor)
        }
        @Test func 完成后还盖着时贴图关了_一扇都不留() async throws {
            let (pin, editor, result) = try await open()
            draw(editor); editor.done()
            let made = await result.value; #expect(made?.kind == .image); made?.release()
            pin.close()
            #expect(editor.isClosed && !editor.panel.isVisible && !editor.bar.isVisible)
            try await close(pin, editor)
        }
    }
}
