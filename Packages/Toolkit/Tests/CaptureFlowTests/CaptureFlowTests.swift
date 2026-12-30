import AppKit
import CaptureEditor
import CapturePin
import CaptureShot
import Contracts
import Hotkeys
import Testing
import ToolkitTestSupport

/// 三个真实组件放在一起走一遍，只有这一处。各组件自己的行为在各自的测试目标里，真实界面与剪贴板在应用测试里，这里都不重复。
@MainActor @Suite(.serialized) struct 截图标注版走通 {
    @Test func 热键截图_钉住_停用截图_贴图仍在() async throws {
        let key = KeyCombo(1, [.control, .command]), registrar = FakeRegistrar()
        let bench = Bench(plugin: "capture", ShotComponent.self, EditorComponent.self, PinComponent.self)
        let selection = bench.addSelection()
        let hotkeys = bench.startHotkeys(registrar, bindings: ["capture.shot.region": HotkeyBinding(key)])
        #expect(bench.instance(ShotComponent.self) == nil && bench.instance(PinComponent.self) == nil)
        // 贴图窗口是真的，屏幕与指针换成假的，不在用户的屏幕上摆放。
        _ = try bench.runtime.activate("capture.pin")
        let pins = try #require(bench.instance(PinComponent.self))
        let screen = PinScreen(id: 1, scale: 2, frame: CGRect(x: 60, y: 60, width: 300, height: 200), visible: CGRect(x: 60, y: 60, width: 300, height: 200))
        pins.environment = PinEnvironment(screens: { [screen] }, pointer: { CGPoint(x: 100, y: 100) })
        defer { pins.pins.forEach(pins.close) }

        registrar.press(key); registrar.release(key)
        #expect(await eventually { selection.toolbar != nil })
        selection.select()
        // 全摆在外面：编辑工具、钉住、保存与重拍、取消、复制。
        let tools = ["pen", "highlight", "mosaic", "redact", "arrow", "line", "rectangle", "ellipse", "text", "number", "watermark", "crop", "measure", "spotlight", "blur", "erase", "cutout", "removeWatermark"].map { "capture.editor.\($0)" }
        #expect(selection.buttons == tools + ["capture.pin.pin", "save", "retake3", "retake5", "cancel", "copy"])
        selection.click("capture.pin.pin")
        #expect(await eventually { bench.router.sessions.isEmpty })
        #expect(pins.pins.count == 1 && !selection.isOpen && bench.clipboard.writes.isEmpty && bench.failures.isEmpty)   // 交接不碰剪贴板
        #expect(bench.instance(EditorComponent.self) == nil)            // 没用到的组件不创建

        try await bench.runtime.disable(["capture.shot"])
        #expect(registrar.handlers.isEmpty && hotkeys.state(of: "capture.shot.region") == .suspended(.disabled("capture.shot")))
        let pin = try #require(pins.pins.first)
        guard case .image(let image) = pin.content else { Issue.record("应为图片"); return }
        #expect(try image.width == 120 && image.height == 80 && TestImage.pixel(image.cgImage(), 0, 0) == [0, 255, 0, 255])
        #expect(pin.panel.isVisible && bench.ledger.entries().flatMap(\.holders).map(\.component) == ["capture.pin"])
        pins.close(pin)
        #expect(bench.ledger.entries().isEmpty && bench.events.observerCount == 0)                                         // 关闭最后一张后归零
    }
}
