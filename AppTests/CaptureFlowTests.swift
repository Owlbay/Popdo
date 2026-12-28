import AppKit
@testable import CaptureEditor
@testable import CapturePin
@testable import CaptureShelf
@testable import CaptureShot
import Contracts
import PluginRuntime
@testable import Popdo
@testable import Selection
import StillCapture
import Testing

/// 整块屏幕都是蓝色，正中一块红色当作不能外泄的内容。不碰真实屏幕。
private struct Secret: StillCapture {
    /// 红块在选区图里的位置；选区总是屏幕正中的 600×400 像素。
    static let block = CGRect(x: 200, y: 140, width: 200, height: 80), area = CGSize(width: 600, height: 400)
    static func region(on display: ScreenTarget.Display) -> CGRect {
        CGRect(x: (CGFloat(display.pixelWidth) - area.width) / 2, y: (CGFloat(display.pixelHeight) - area.height) / 2, width: area.width, height: area.height).integral
    }
    func checkAccess() throws(ActionError) {}
    func canExcludeOwnWindows() async throws(ActionError) -> Bool { true }
    func windows(on display: ScreenTarget.Display) async throws(ActionError) -> [WindowCandidate] { [] }
    func capture(_ target: ScreenTarget) async throws(ActionError) -> CapturedFrame {
        guard case .display(let display) = target,
              let context = CGContext(data: nil, width: display.pixelWidth, height: display.pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw .stale }
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: display.pixelWidth, height: display.pixelHeight))
        let region = Self.region(on: display), block = Self.block.offsetBy(dx: region.minX, dy: region.minY)
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: block.minX, y: CGFloat(display.pixelHeight) - block.maxY, width: block.width, height: block.height))
        return CapturedFrame(image: context.makeImage()!, scale: display.scale)
    }
}
private let red: [UInt8] = [255, 0, 0, 255], blue: [UInt8] = [0, 0, 255, 255], black: [UInt8] = [0, 0, 0, 255]

/// 截图、编辑、图钉一起走完整条流程。正式登记表里的截图功能（别的功能不装，菜单与账上就只有它的）、真实的屏幕与选区层、画布、贴图、按键分发与编码；
/// 只有画面、授权与剪贴板的名字是假的，偏好与数据目录是全新的。各组件自己的细节在各自的套件里，这里不重复。
@MainActor @Suite(.serialized, .ownsScreen) final class 截图标注版整条流程 {
    private let folder = temporaryFolder(), board = NSPasteboard(name: .init("PopdoTests-\(UUID().uuidString)")), permissions = NoPermissions(), desk = FakeDesk()
    private let menuBefore = NSApp.mainMenu
    private let app: Composition

    init() {
        permissions.granted = [.screenCapture]
        let registrations = Composition.registrations(only: "capture")
        app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: folder, permissions: permissions, focus: desk.focus,
                          registrations: registrations + [Registration(services: { [board] app in
            let center = SelectionCenter(capture: Secret(), curtain: app.curtain, events: app.systemEvents)
            app.capabilities.register(.selection) { center.service(for: $0) }
            app.capabilities.register(.clipboard) { SystemClipboard(owner: $0, pasteboard: board) }
        })], plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        NSApp.mainMenu = MainMenu.make()
        board.clearContents(); board.setString("旧内容", forType: .string)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    // MARK: 看得见的东西

    private var overlay: OverlayPanel? { NSApp.windows.lazy.compactMap { $0 as? OverlayPanel }.first { $0.isVisible && $0.isKeyWindow } }
    private var editors: [EditorController] { (app.runtime.liveInstance(of: "capture.editor") as? EditorComponent)?.editors ?? [] }
    private var pinning: PinComponent? { app.runtime.liveInstance(of: "capture.pin") as? PinComponent }
    private var pins: [PinComponent.Pin] { pinning?.pins ?? [] }
    private var shelf: ShelfComponent? { app.runtime.liveInstance(of: "capture.shelf") as? ShelfComponent }
    private func button(_ id: String) -> ToolButton? {
        func find(_ view: NSView) -> ToolButton? { (view as? ToolButton).flatMap { $0.identifier?.rawValue == id ? $0 : nil } ?? view.subviews.lazy.compactMap(find).first }
        return overlay?.overlay.toolbar.flatMap(find)
    }
    /// 此刻菜单两层里属于截图插件的项目。
    private var menu: [String] {
        let list = NSMenu(), status = StatusMenu(center: app.center, shortcut: app.shortcut)
        defer { status.remove() }
        status.menuNeedsUpdate(list)
        return list.entries.map(\.title).filter { !["搜索", "管理功能…", "设置…", "退出"].contains($0) }
    }
    private func titles(_ pin: PinComponent.Pin) -> [String] { pin.panel.fill().filter { !$0.isSeparatorItem && !$0.isSectionHeader && !$0.isHidden }.map(\.title) }
    private func holders() -> Set<ComponentID> { Set(app.ledger.entries().flatMap(\.holders).map(\.component)) }

    // MARK: 用户的手

    private func run(_ action: ActionID) async throws { _ = try await app.center.start(Invocation(action: action, source: .menu)).value.get() }
    /// 触发、拖出屏幕正中的区域。返回选区在屏幕上的位置（AppKit 全局坐标）。
    private func shoot() async throws -> CGRect {
        _ = try app.center.start(Invocation(action: "capture.shot.region", source: .hotkey))
        try #require(await eventually { overlay != nil })
        let panel = try #require(overlay)
        let display = try #require(ScreenTargets.displays().first { display in NSScreen.screens.contains { $0.frame == panel.frame && ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.id } })
        let region = Secret.region(on: display).applying(CGAffineTransform(scaleX: 1 / display.scale, y: 1 / display.scale))
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            NSApp.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: panel.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        mouse(.leftMouseDown, region.minX, region.minY); mouse(.leftMouseDragged, region.midX, region.midY)
        mouse(.leftMouseDragged, region.maxX, region.maxY); mouse(.leftMouseUp, region.maxX, region.maxY)
        try #require(await eventually { button("copy") != nil })
        panel.contentView!.layoutSubtreeIfNeeded()
        return CGRect(x: panel.frame.minX + region.minX, y: panel.frame.maxY - region.maxY, width: region.width, height: region.height)
    }
    /// 真实的鼠标点按，按钮在自己的事件循环里收到松手。
    private func tap(_ id: String) throws {
        let button = try #require(button(id)), point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: button.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
        }
    }
    /// 截图后点「遮挡」，画布打开并拿到键盘。
    private func shootAndEdit() async throws -> (EditorController, place: CGRect) {
        let place = try await shoot()
        try tap("capture.editor.redact")
        try #require(await eventually { editors.last?.window.isKeyWindow == true && app.center.sessions.isEmpty })
        return (editors.last!, place)
    }
    private func shootAndPin() async throws -> (PinComponent.Pin, place: CGRect) {
        let count = pins.count, place = try await shoot()
        try tap("capture.pin.pin")
        try #require(await eventually { pins.count == count + 1 && app.center.sessions.isEmpty })
        return (pins.last!, place)
    }
    /// 用当前工具从左上拖到右下，盖住红块。
    private func cover(_ editor: EditorController) { cover(editor.view, in: editor.window) }
    private func cover(_ view: NSView, in window: NSWindow) {
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            NSApp.sendEvent(NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        let area = Secret.block.insetBy(dx: -10, dy: -10)
        mouse(.leftMouseDown, area.minX, area.minY); mouse(.leftMouseDragged, area.midX, area.midY); mouse(.leftMouseDragged, area.maxX, area.maxY); mouse(.leftMouseUp, area.maxX, area.maxY)
    }
    private func choose(_ title: String, on pin: PinComponent.Pin) throws {
        let item = try #require(pin.panel.fill().first { $0.title == title })
        _ = try #require(item.target).perform(item.action, with: item)
    }

    // MARK: 核对

    /// 剪贴板里只有一张 PNG。
    private func copied() throws -> CGImage {
        #expect(board.pasteboardItems?.count == 1 && board.pasteboardItems?.first?.types == [.png])
        let data = try #require(board.data(forType: .png))
        return try #require(NSBitmapImageRep(data: data)?.cgImage)
    }
    /// 选区那么大；红块处是 `block`，四周是蓝色；盖住之后整张图里一个红点都没有。
    private func check(_ image: CGImage, block: [UInt8], line: Int = #line) {
        #expect(image.width == 600 && image.height == 400, "第 \(line) 行")
        let area = Secret.block
        for (x, y) in [(area.minX, area.minY), (area.maxX - 1, area.minY), (area.minX, area.maxY - 1), (area.maxX - 1, area.maxY - 1), (area.midX, area.midY)] {
            #expect(pixel(image, Int(x), Int(y)) == block, "第 \(line) 行：\(x),\(y)")
        }
        for (x, y) in [(5, 5), (594, 5), (5, 394), (594, 394), (300, 100), (150, 180)] { #expect(pixel(image, x, y) == blue, "第 \(line) 行：\(x),\(y)") }
        guard block != red else { return }
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        #expect(stride(from: 0, to: bytes.count, by: 4).allSatisfy { bytes[$0] == 0 }, "第 \(line) 行：还有原来的内容")
    }
    /// 关掉三个组件、放弃未保存的内容，账上归零。
    private func finish() async throws {
        app.runtime.askUnsaved = { Dictionary(uniqueKeysWithValues: $0.map { ($0.item.id, .discard) }) }
        try await app.runtime.disable(["capture.shot", "capture.editor", "capture.pin"])
        #expect(app.ledger.entries().isEmpty && !app.systemEvents.isListening && permissions.asked == 0)
        board.releaseGlobally()
        NSApp.mainMenu = menuBefore
    }

    // MARK: 流程

    /// A06：只出合成后的像素，复制之后还能接着画。
    @Test func 截图_遮挡_复制_剪贴板里没有原内容_画布还在() async throws {
        let (editor, place) = try await shootAndEdit(), before = board.changeCount
        #expect(await eventually { isInFront } && editor.window.firstResponder === editor.view && overlay == nil)
        #expect(board.string(forType: .string) == "旧内容")                                       // 交接不碰剪贴板
        editor.window.contentView?.layoutSubtreeIfNeeded()
        let canvas = editor.window.convertToScreen(editor.view.convert(CGRect(origin: .zero, size: Secret.area), to: nil))
        #expect(abs(canvas.midX - place.midX) <= 2 && abs(canvas.midY - place.midY) <= 2, "\(canvas) \(place)")   // 在原位打开
        #expect(editor.canvas.tool == .redact)

        cover(editor)
        #expect(editor.canvas.document.marks.map(\.title) == ["遮挡"])
        press(8, "c", .command, in: editor.window)
        #expect(await eventually { editor.canvas.notice?.text == "已复制" })
        #expect(board.changeCount == before + 1)
        try check(copied(), block: black)
        #expect(!editor.isClosed && editor.window.isKeyWindow && editor.canvas.document.marks.count == 1)
        press(6, "z", .command, in: editor.window)                                                 // 撤销记录也还在
        #expect(editor.canvas.document.marks.isEmpty)
        try await finish()
    }

    /// A07：贴图不依赖来源。
    @Test func 截图_钉住_停用截图与编辑_贴图照常用_关掉最后一张归零() async throws {
        let (pin, place) = try await shootAndPin()
        #expect(pin.panel.isVisible && abs(pin.panel.frame.midX - place.midX) <= 1 && abs(pin.panel.frame.midY - place.midY) <= 1)   // 贴在原处
        #expect(titles(pin).contains("在窗口中编辑") && app.systemEvents.isListening && board.string(forType: .string) == "旧内容")

        try await app.runtime.disable(["capture.shot", "capture.editor"])
        #expect(pin.panel.isVisible && pins.count == 1 && holders() == ["capture.pin"])
        #expect(!titles(pin).contains { $0.contains("编辑") } && titles(pin).contains("复制"))
        #expect(!menu.contains { $0.contains("截图") || $0.contains("编辑") } && menu.contains("隐藏全部贴图"))

        try await run("capture.pin.hideAll")
        #expect(!pin.panel.isVisible)
        try await run("capture.pin.restoreAll")
        #expect(pin.panel.isVisible)
        try await run("capture.pin.focus")
        #expect(await eventually { pin.panel.isKeyWindow })
        press(8, "c", .command, in: pin.panel)
        #expect(await eventually { board.data(forType: .png) != nil })
        try check(copied(), block: red)

        #expect(await eventually { holders() == ["capture.pin"] && app.ledger.entries().count == 1 })                                 // 复制用的那份已放掉
        press(13, "w", .command, in: pin.panel)
        #expect(pins.isEmpty && app.ledger.entries().isEmpty && !app.systemEvents.isListening && !NSApp.windows.contains { $0 is PinPanel && $0.isVisible })
        try await finish()
    }

    /// 不另开窗口：在贴图上遮挡，完成后还是那一张，在原处。
    @Test func 截图_钉住_在贴图上直接遮挡_完成后仍是这一张() async throws {
        let (pin, _) = try await shootAndPin(), frame = pin.panel.frame, front = NSWorkspace.shared.frontmostApplication
        (pin.panel.contentView as? PinBoard)?.isHovered = true
        let pencil = try #require(pinning?.tools(for: pin).flatMap(\.self).compactMap { $0 as? NSButton }.first { $0.cell?.accessibilityLabel() == "编辑" })
        pencil.sendAction(pencil.action, to: pencil.target)
        // 编辑组件第一次用到才建，点下去要过一会儿才有。
        var inlines: [InlineEditor] { (app.runtime.liveInstance(of: "capture.editor") as? EditorComponent)?.inlines ?? [] }
        try #require(await eventually { inlines.first?.panel.isKeyWindow == true })
        let canvas = try #require(inlines.first)
        #expect(canvas.panel.frame == frame)
        #expect(canvas.panel.parent === pin.panel)
        #expect(editors.isEmpty)
        #expect(NSWorkspace.shared.frontmostApplication == front)
        press(7, "x", in: canvas.panel)
        #expect(canvas.canvas.tool == .redact)
        cover(canvas.view, in: canvas.panel)
        #expect(canvas.canvas.document.marks.map(\.title) == ["遮挡"])
        canvas.done()
        #expect(await eventually { !pin.panel.isEditing })
        #expect(await eventually { canvas.isClosed })
        guard case .image(let image) = pin.content else { Issue.record("应为图片"); return }
        try check(image.cgImage(), block: black)
        #expect(pins.count == 1 && pins.first === pin)
        #expect(pin.panel.isVisible && pin.panel.frame == frame)
        #expect(!pin.panel.isKeyWindow)
        #expect(!pin.isSaved)
        #expect(await eventually { holders() == ["capture.pin"] })
        #expect(await eventually { app.ledger.entries().count == 1 })   // 旧图已放掉
        try await finish()
    }

    /// A40：反悔要能一点不变地留下。
    @Test func 有未保存内容时关插件总开关_取消则三个组件与画布原样() async throws {
        let (pin, _) = try await shootAndPin(), (editor, _) = try await shootAndEdit()
        cover(editor)
        let ids: [ComponentID] = ["capture.shot", "capture.editor", "capture.pin"], document = editor.canvas.document
        let states = ids.map(app.runtime.state), instances = ids.map { app.runtime.liveInstance(of: $0).map { ObjectIdentifier($0) } }, actions = menu
        #expect(states == [.live, .live, .live])

        let closing = Task { await app.pluginCenter.setPlugin("capture", on: false) }
        try #require(await eventually { UnsavedProbe.window != nil })
        #expect(UnsavedProbe.window?.title == "关闭截图前，处理 2 项未保存内容")
        try await UnsavedProbe.press("取消")
        await closing.value
        #expect(ids.map(app.runtime.state) == states && ids.map { app.runtime.liveInstance(of: $0).map { ObjectIdentifier($0) } } == instances && menu == actions)
        #expect(!editor.isClosed && editor.window.isVisible && editor.canvas.document == document && editor.canvas.isDirty && editor.canvas.canUndo)
        #expect(pin.panel.isVisible && pins.count == 1 && !pin.isSaved)
        press(8, "c", .command, in: editor.window)                                                  // 不只是还在，也还能用
        #expect(await eventually { editor.canvas.notice?.text == "已复制" })
        try check(copied(), block: black)
        try await finish()
    }

    /// A40：总开关记得原来开着哪几个。
    @Test func 只开图钉_关掉总开关再打开_仍只有图钉可用() async throws {
        await app.pluginCenter.setComponent("capture.shot", on: false)
        await app.pluginCenter.setComponent("capture.editor", on: false)
        #expect(menu == ["从剪贴板钉住"])
        await app.pluginCenter.setPlugin("capture", on: false)
        #expect(app.runtime.switches.enabled.isEmpty && !menu.contains { $0.contains("贴") || $0.contains("截图") || $0.contains("编辑") })
        await app.pluginCenter.setPlugin("capture", on: true)
        #expect(app.runtime.switches.enabled == ["capture.pin"] && menu == ["从剪贴板钉住"])
        for action in ["capture.shot.region", "capture.editor.openClipboard"] as [ActionID] {
            #expect(app.center.availability(of: action, kind: .empty, from: .menu) != nil)
        }
        try await run("capture.pin.fromClipboard")
        #expect(pins.count == 1)
        try await finish()
    }

    /// SHF-01：复制的自动上架，钉住的不自动上架，从贴图菜单主动放上。
    @Test func 打开拖放架_截图复制后有一张_贴图菜单再放一张_关掉后归零() async throws {
        try app.runtime.enable(["capture.shelf"])
        _ = try await shoot()
        try tap("copy")
        try #require(await eventually { shelf?.items.count == 1 && app.center.sessions.isEmpty })
        #expect(NSApp.windows.contains { $0 is ShelfPanel && $0.isVisible })

        let (pin, _) = try await shootAndPin()
        #expect(shelf?.items.count == 1)
        try choose("放上拖放架", on: pin)
        #expect(await eventually { shelf?.items.count == 2 })
        #expect(pins.count == 1 && pin.panel.isVisible)

        try await app.runtime.disable(["capture.shelf"])
        #expect(shelf == nil && !holders().contains("capture.shelf") && !NSApp.windows.contains { $0 is ShelfPanel && $0.isVisible })
        try await finish()
    }

    /// XFR-01、PIN-03：下游只拿得到合成图，绕一圈回来也找不回被盖住的内容。
    @Test func 画布交给图钉_再从贴图编辑_起点是合成图() async throws {
        let (editor, _) = try await shootAndEdit()
        cover(editor)
        let offer = try #require(editor.canvas.offers.first { $0.id == "capture.pin.pin" })
        editor.handOff(offer)
        #expect(await eventually { pins.count == 1 && editor.isClosed })                // 只留贴图
        guard case .image(let pinned) = pins[0].content else { Issue.record("应为图片"); return }
        try check(pinned.cgImage(), block: black)
        #expect(editors.isEmpty && board.string(forType: .string) == "旧内容")

        try choose("在窗口中编辑", on: pins[0])
        #expect(await eventually { editors.count == 1 && editors[0].window.isKeyWindow })
        let again = try #require(editors.last)
        #expect(again !== editor && again.canvas.document.marks.isEmpty && !again.canvas.canUndo && !again.canvas.isDirty)
        try check(again.canvas.backdrop.base.cgImage(), block: black)
        // 在新画布上接着改，已经钉住的那张不变。
        press(7, "x", in: again.window)
        #expect(again.canvas.tool == .redact)
        cover(again)
        #expect(again.canvas.document.marks.count == 1)
        try check(pinned.cgImage(), block: black)
        again.canvas.undo()
        try await finish()
    }
}
