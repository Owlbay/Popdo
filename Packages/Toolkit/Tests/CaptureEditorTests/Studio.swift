import AppKit
@testable import CaptureEditor
import Contracts
import Testing
import ToolkitTestSupport

/// 扮演任意接收方，留下收到的图。
final class Receiver: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.receiver", title: "接收方", enabledByDefault: true, actions: [
        ActionDescriptor(id: "receiver.take", title: "收图", accepts: [.image], entries: [.editorToolbar], placement: .init(.primary, 10)),
        ActionDescriptor(id: "receiver.follow", title: "OCR", accepts: [.image], followsSource: true, entries: [.editorToolbar], placement: .init(.primary, 20)),
        ActionDescriptor(id: "receiver.live", title: "录屏", usesTarget: true, entries: [.editorToolbar], effects: [.startsLiveCapture]),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}

/// 写入停在闸门前，不响应取消：正在编码大图时就是这样。
@MainActor final class SlowClipboard: Clipboard {
    let gate = Gate(), inner: FakeClipboard
    init(_ inner: FakeClipboard) { self.inner = inner }
    func write(_ content: Content) async throws(ActionError) {
        await gate.wait()
        if Task.isCancelled { throw .cancelled }
        try await inner.write(content)
    }
    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content { try await inner.read(kinds) }
}

/// 开窗口的套件都放在它下面，逐个跑：它们共用 `Receiver` 的脚本和同一个 NSApp。
@MainActor @Suite(.serialized) enum 画布窗口 {}

/// 真实的路由、运行时、编辑组件与窗口，剪贴板和文件是替身。
@MainActor final class Studio {
    let bench: Bench
    init() {
        _ = NSApplication.shared
        Receiver.script = Script()
        // 与正式的一样等 3 秒；测试默认的 200 毫秒，忙的机器上不够收尾。
        bench = Bench([PluginManifest(id: "test", title: "test", components: [EditorComponent.manifest, Receiver.manifest])],
                      types: [EditorComponent.self, Receiver.self], grace: .seconds(3))
    }
    /// 换成慢剪贴板。要在打开第一扇画布之前调用。
    func slowClipboard() -> Gate {
        let slow = SlowClipboard(bench.clipboard)
        bench.capabilities.register(.clipboard) { [clipboard = bench.clipboard] in clipboard.owner = $0; return slow }
        return slow.gate
    }
    var editors: [EditorController] { bench.instance(EditorComponent.self)?.editors ?? [] }

    /// 从选区工具栏打开，与真实入口同一条路。原图随即释放，只剩编辑器自己那份。
    @discardableResult
    func open(_ image: CGImage = TestImage.make(), scale: CGFloat = 1, tool: Tool = .pen, target: ScreenTarget? = nil) async throws -> EditorController {
        let ref = try ImageRef(copying: image, scale: scale, owner: bench.ledger.host)
        defer { ref.release() }
        try await bench.run(ActionID("capture.editor.\(tool.rawValue)"), from: .selectionToolbar, input: .image(ref), target: target)
        let editor = try #require(editors.last)
        editor.window.contentView?.layoutSubtreeIfNeeded()
        return editor
    }
    /// 收尾，并核对账上归零、窗口全关。
    func close() async throws {
        let windows = editors.map(\.window)
        bench.answer(.discard)
        try await bench.runtime.disable(["capture.editor"])
        #expect(bench.ledger.entries().filter { $0.holders.contains { $0.component == "capture.editor" } }.isEmpty)
        #expect(windows.allSatisfy { !$0.isVisible })
    }
}

enum Key: UInt16 { case escape = 53, enter = 36, delete = 51, left = 123, right = 124, down = 125, up = 126 }

/// 按下时命中的视图，拖动与松开都归它，与窗口自己的分发规则相同。
@MainActor private weak var pressed: NSView?

/// 用户的手。坐标是图像像素，换算到窗口后按命中测试找到视图。
/// 不经 `sendEvent`：测试进程不在前台，窗口会把第一下点击当成激活。真实分发由 AppTests 覆盖。
extension EditorController {
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1) {
        let event = NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        if type == .leftMouseDown { pressed = window.contentView?.hitTest(event.locationInWindow) }
        switch type {
        case .leftMouseDown: pressed?.mouseDown(with: event)
        case .leftMouseDragged: pressed?.mouseDragged(with: event)
        default: pressed?.mouseUp(with: event)
        }
    }
    func click(_ x: CGFloat, _ y: CGFloat, clicks: Int = 1) { mouse(.leftMouseDown, x, y, clicks: clicks); mouse(.leftMouseUp, x, y, clicks: clicks) }
    func drag(_ points: (CGFloat, CGFloat)..., release: Bool = true) {
        mouse(.leftMouseDown, points[0].0, points[0].1)
        for (x, y) in points.dropFirst() { mouse(.leftMouseDragged, x, y) }
        if release { mouse(.leftMouseUp, points.last!.0, points.last!.1) }
    }
    func press(_ key: Key, _ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) {
        // 画布看键码，滑块只认字符，方向键也得带上。
        let text = switch key {
        case .escape: "\u{1b}"; case .enter: "\r"; case .delete: "\u{7f}"
        case .up: "\u{F700}"; case .down: "\u{F701}"; case .left: "\u{F702}"; case .right: "\u{F703}"
        }
        send(text, key.rawValue, modifiers, isRepeat)
    }
    func press(_ text: String, _ modifiers: NSEvent.ModifierFlags = []) { send(text, 0, modifiers, false) }
    private func send(_ text: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags, _ isRepeat: Bool) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                              context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: isRepeat, keyCode: code)!)
        }
    }
    /// 像输入法上屏那样插入文字。
    func typeText(_ text: String) { view.typingView?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }

    var marks: [Mark] { canvas.document.marks }
    /// 走真正的导出路径，取出合成后的像素。
    func exported(_ owner: Owner) throws -> CGImage {
        let ref = try Composer.make(canvas.document, base: canvas.backdrop.base, owner: owner)
        defer { ref.release() }
        return try ref.cgImage()
    }
    var isPixelationReady: Bool { canvas.isPixelationCurrent }
    /// 正贴在窗口上的询问窗里的按钮。
    func answer(_ button: String) throws {
        func find(_ view: NSView) -> NSButton? { (view as? NSButton).flatMap { $0.title == button ? $0 : nil } ?? view.subviews.lazy.compactMap(find).first }
        try #require(window.attachedSheet?.contentView.flatMap(find)).performClick(nil)
    }
}

/// 画一张白底图，坐标为左上原点。
func picture(_ width: Int, _ height: Int, _ body: (CGContext) -> Void = { _ in }) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.translateBy(x: 0, y: CGFloat(height)); context.scaleBy(x: 1, y: -1)
    context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    body(context)
    return context.makeImage()!
}
/// 全部像素，RGBA。整图逐字节比较用。
func bytes(_ image: CGImage) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
    out.withUnsafeMutableBytes {
        CGContext(data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return out
}
