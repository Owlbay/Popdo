import AppKit
@testable import CaptureEditor
@testable import CapturePin
import Contracts
import PluginRuntime
@testable import Popdo
import Testing

/// 菜单开着时主线程在它自己的循环里，用定时器看一眼再收起。
@MainActor private final class MenuPeek: NSObject {
    let menu: NSMenu
    let bar: PinBar?
    private(set) var titles: [String] = [], level: NSWindow.Level?, isBarVisible = false
    init(_ menu: NSMenu, bar: PinBar? = nil) { self.menu = menu; self.bar = bar }
    private var windows: [NSWindow] { NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Menu") } }
    var isOpen: Bool { !windows.isEmpty }
    @objc func look() {
        titles = menu.items.map(\.title)
        level = windows.map(\.level).max()
        isBarVisible = bar?.isVisible == true
        menu.cancelTracking()
    }
}
/// 装配后的真实应用里走一遍：真的屏幕、按键分发、提示窗与图片编码。剪贴板是自己命名的，不碰用户的。
@MainActor @Suite(.serialized, .ownsScreen) struct 贴图接入 {
    let app: Composition, board = NSPasteboard(name: .init("PopdoTests-\(UUID().uuidString)")), folder = temporaryFolder()
    let front = NSWorkspace.shared.frontmostApplication, focus = FocusKeeper()   // 真的焦点账：要看前台有没有被抢走

    init() {
        NSApp.windows.filter { $0 is PinPanel || $0 is PinSidePanel }.forEach { $0.close() }
        app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: folder, permissions: NoPermissions(), focus: focus,
                          registrations: [.pin], plugins: Composition.plugins(from: Composition.pluginHeaders, [.pin]))
        app.capabilities.register(.clipboard) { [board] in SystemClipboard(owner: $0, pasteboard: board) }
        app.capabilities.register(.imageFiles) { [folder] in SystemImageFiles(owner: $0) { folder.appending(path: $0.nameFieldStringValue + ".png") } }
    }
    func run(_ action: ActionID) async throws { _ = try await app.center.start(Invocation(action: action, source: .menu)).value.get() }
    var pins: [PinComponent.Pin] { (app.runtime.liveInstance(of: "capture.pin") as? PinComponent)?.pins ?? [] }
    var isClean: Bool { pins.isEmpty && app.ledger.entries().isEmpty && !app.systemEvents.isListening && !NSApp.windows.contains { $0 is PinPanel && $0.isVisible } }
    func close() { (app.runtime.liveInstance(of: "capture.pin") as? PinComponent).map { component in component.pins.forEach(component.close) }; board.releaseGlobally() }

    func copy(_ image: CGImage, dpi: Double) {
        let data = NSMutableData(), out = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(out, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        CGImageDestinationFinalize(out)
        board.clearContents(); board.setData(data as Data, forType: .png)
    }
    /// 上白下蓝，左上角一块红，用来看方向。
    static func sample(_ width: Int = 480, _ height: Int = 300) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (r, g, b, rect) in [(1, 1, 1, CGRect(x: 0, y: 0, width: width, height: height)), (0.2, 0.4, 0.9, CGRect(x: 0, y: 0, width: width, height: height / 2)),
                                (1, 0, 0, CGRect(x: 0, y: height - 60, width: 60, height: 60))] as [(CGFloat, CGFloat, CGFloat, CGRect)] {
            context.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1)); context.fill(rect)
        }
        return context.makeImage()!
    }

    @Test func 只开贴图_从剪贴板贴出图片和文字_复制保存都是原图_关掉最后一张放干净() async throws {
        defer { close() }
        #expect(app.center.catalog.components.map(\.id) == ["capture.pin"] && app.runtime.state(of: "capture.pin") == .idle && !app.systemEvents.isListening)
        copy(Self.sample(), dpi: 144)
        let change = board.changeCount
        try await run("capture.pin.fromClipboard")
        let image = try #require(pins.first)
        #expect(image.panel.isVisible && image.panel.frame.size == CGSize(width: 240, height: 150) && board.changeCount == change)
        #expect(NSWorkspace.shared.frontmostApplication == front && !image.panel.isKeyWindow && app.systemEvents.isListening)
        #expect(NSScreen.screens.contains { $0.visibleFrame.contains(image.panel.frame) })

        board.clearContents(); board.setString("第二张是文字", forType: .string)
        try await run("capture.pin.fromClipboard")
        let text = try #require(pins.last)
        #expect(pins.count == 2 && !text.panel.frame.intersects(image.panel.frame))

        // 真实按键经 NSApplication 分发；主菜单也有「拷贝」「关闭窗口」，一次按键只能有一方处理。
        let menu = NSApp.mainMenu
        NSApp.mainMenu = MainMenu.make()
        defer { NSApp.mainMenu = menu }
        image.panel.setZoom(3); image.panel.alphaValue = 0.4
        // 每次按键前都重新拿键盘：同时跑着的别的测试进程会把它拿走。
        func focus(_ pin: PinComponent.Pin) async { pin.panel.focus(); #expect(await eventually { pin.panel.isKeyWindow }) }
        await focus(image)
        let before = board.changeCount
        press(8, "c", .command, in: image.panel)
        #expect(await eventually { board.data(forType: .png) != nil })
        #expect(board.changeCount == before + 1 && board.string(forType: .string) == nil)
        let copied = try #require(NSBitmapImageRep(data: board.data(forType: .png)!)?.cgImage)
        #expect(copied.width == 480 && copied.height == 300 && pixel(copied, 5, 5) == [255, 0, 0, 255] && pixel(copied, 300, 20) == [255, 255, 255, 255])

        await focus(image)
        press(1, "s", .command, in: image.panel)
        #expect(await eventually { image.isSaved })
        let saved = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let png = try Data(contentsOf: #require(saved.first))
        #expect(saved.count == 1 && saved[0].lastPathComponent.hasPrefix("贴图 ") && NSBitmapImageRep(data: png)?.pixelsWide == 480)

        await focus(image)
        press(13, "w", .command, in: image.panel)
        #expect(pins.count == 1 && text.panel.isVisible)
        await focus(text)
        press(13, "w", .command, in: text.panel)
        #expect(isClean)
    }

    /// 系统的窗口列表，由前到后。
    func onScreen() -> [(number: Int, frame: CGRect)] {
        (CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]] ?? []).filter { $0[kCGWindowOwnerPID] as? Int32 == getpid() }.map {
            ($0[kCGWindowNumber] as? Int ?? 0, CGRect(dictionaryRepresentation: $0[kCGWindowBounds] as! CFDictionary) ?? .zero)
        }
    }
    /// 贴图和它们的子窗口都在这扇窗口后面。新系统把提示窗画在另一扇同位置的窗口里，所以按位置认。
    func isInFront(_ window: NSWindow) -> Bool {
        let center = CGPoint(x: window.frame.midX, y: NSScreen.screens[0].frame.maxY - window.frame.midY), numbers = pins.map(\.panel.windowNumber), sides = pins.flatMap { $0.panel.childWindows ?? [] }.map(\.windowNumber), all = onScreen()
        guard let above = all.firstIndex(where: { $0.frame.height > 100 && $0.frame.contains(center) && !(numbers + sides).contains($0.number) }) else { return false }
        return numbers.allSatisfy { number in (all.firstIndex { $0.number == number } ?? -1) > above }
            && sides.allSatisfy { number in (all.firstIndex { $0.number == number } ?? .max) > above }   // 刚弹出的子窗口可能还没进系统的列表
    }

    @Test func 停用时弹出的询问不被贴图盖住_取消后回到最前() async throws {
        defer { close() }
        board.clearContents(); board.setString("还没保存的一段话", forType: .string)
        try await run("capture.pin.fromClipboard")
        let pin = try #require(pins.first)
        let stopping = Task { () -> ActionError? in do throws(ActionError) { try await app.runtime.disable(["capture.pin"]); return nil } catch { return error } }
        #expect(await eventually { !sheets("还没保存的一段话").isEmpty })
        #expect(pin.panel.level == .normal)
        let alert = try #require(sheets("还没保存的一段话").first)
        #expect(await eventually { isInFront(alert) })
        try await click("取消", in: "还没保存的一段话")
        #expect(await stopping.value == .cancelled)
        #expect(await eventually { pin.panel.level == .floating } && pin.panel.isVisible && app.runtime.state(of: "capture.pin") == .live)
    }

    /// 问到一半切去别的应用，询问窗被盖住；再点一次菜单要能把它找回来。
    @Test func 全部关闭问到一半切走_再按把询问窗带回前台() async throws {
        defer { close() }
        Registration.hostDialogs.services(app)
        board.clearContents(); board.setString("还没保存的一段话", forType: .string)
        try await run("capture.pin.fromClipboard")
        let closing = try app.center.start(Invocation(action: "capture.pin.closeAll", source: .menu))
        #expect(await eventually { sheets("还没保存的一段话").first?.isKeyWindow == true })
        await OwnsScreen.stepBack()
        #expect(!NSApp.isActive)
        try await run("capture.pin.closeAll")
        let alert = try #require(sheets("还没保存的一段话").first)
        #expect(await eventually { NSApp.isActive && alert.isKeyWindow && isInFront(alert) } && sheets("还没保存的一段话").count == 1)
        try await click("不保存", in: "还没保存的一段话")
        _ = try await closing.value.get()
        #expect(pins.isEmpty && app.runtime.state(of: "capture.pin") == .live)
    }

    /// 贴图与提示窗都默认居中，隐藏的贴图也算未保存，询问时先恢复看一眼很自然。
    @Test func 询问期间恢复_新钉_收起幕布_切换键盘_都不盖住询问() async throws {
        defer { close() }
        copy(Self.sample(1600, 1000), dpi: 144)
        try await run("capture.pin.fromClipboard")
        try await run("capture.pin.hideAll")
        let stopping = Task { () -> ActionError? in do throws(ActionError) { try await app.runtime.disable(["capture.pin"]); return nil } catch { return error } }
        #expect(await eventually { !sheets("1600 × 1000").isEmpty })
        let alert = try #require(sheets("1600 × 1000").first)
        try await run("capture.pin.restoreAll")
        #expect(await eventually { onScreen().contains { $0.number == pins[0].panel.windowNumber } })
        #expect(isInFront(alert))
        try await run("capture.pin.fromClipboard")
        #expect(await eventually { onScreen().contains { $0.number == pins[1].panel.windowNumber } })
        pins[1].panel.setFrameOrigin(alert.frame.origin)
        #expect(isInFront(alert))
        let lift = app.curtain.draw()
        #expect(pins.allSatisfy { !$0.panel.isVisible })
        lift()
        #expect(await eventually { isInFront(alert) })
        try await run("capture.pin.focus")
        #expect(await eventually { pins.contains { $0.panel.isKeyWindow } } && isInFront(alert))
        try await Task.sleep(for: .milliseconds(100))
        #expect(isInFront(alert))
        press(48, "\t", in: try #require(pins.last?.panel))
        #expect(isInFront(alert))
        let sides = pins.flatMap { $0.panel.childWindows ?? [] }.map(\.windowNumber)       // 选中框与工具条
        #expect(await eventually { Set(onScreen().map(\.number)).isSuperset(of: sides) } && sides.count == 2 && isInFront(alert))
        press(53, "\u{1b}", in: try #require(pins.last?.panel))
        #expect(isInFront(alert))
        // 点贴图会被系统提到最前，这里照样提一次再送按下事件。落在角上，免得进入系统的拖动循环。
        let clicked = pins[1].panel
        clicked.orderFrontRegardless()
        #expect(await eventually { !isInFront(alert) })
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            clicked.sendEvent(try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: 3, y: 3), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                              windowNumber: clicked.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        #expect(await eventually { isInFront(alert) })
        try await click("取消", in: "1600 × 1000")
        #expect(await stopping.value == .cancelled)
        #expect(await eventually { pins.allSatisfy { $0.panel.level == .floating && $0.panel.isVisible } } && pins.count == 2)
    }
    @Test func 别处的询问开着时钉第一张_也不盖住() async throws {
        defer { close() }
        let alert = NSAlert()
        alert.messageText = "别处的询问"; alert.addButton(withTitle: "好")
        let asking = Task { await Prompt.show(alert, focus: focus) }
        #expect(await eventually { !sheets("别处的询问").isEmpty })
        copy(Self.sample(1600, 1000), dpi: 144)
        try await run("capture.pin.fromClipboard")
        #expect(await eventually { isInFront(alert.window) } && pins[0].panel.level == .normal)
        try await click("好", in: "别处的询问")
        _ = await asking.value
        #expect(await eventually { pins[0].panel.level == .floating })
    }
    /// 真实的保存面板只开一瞬间，随后随贴图关闭而收起。
    @Test func 保存面板开着时恢复贴图_不盖住面板() async throws {
        defer { close() }
        app.capabilities.register(.imageFiles) { SystemImageFiles(owner: $0, focus: focus) }
        func panel() -> NSWindow? { NSApp.windows.first { $0 is NSSavePanel && $0.isVisible } }
        copy(Self.sample(1600, 1000), dpi: 144)
        try await run("capture.pin.fromClipboard")
        let item = try #require(pins[0].panel.fill().first { $0.title == "保存…" })
        _ = try #require(item.target).perform(item.action, with: item)
        #expect(await eventually { panel() != nil })
        let saving = try #require(panel())
        try await run("capture.pin.hideAll"); try await run("capture.pin.restoreAll")
        #expect(await eventually { isInFront(saving) })
        pins.forEach { pin in (app.runtime.liveInstance(of: "capture.pin") as? PinComponent)?.close(pin) }
        #expect(await eventually { panel() == nil && isClean })
    }

    /// 真实编码要一百毫秒上下，复制、保存完顺手关掉正好落在里面。
    @Test func 大图复制或保存后立即关闭_内容照样写出() async throws {
        defer { close() }
        copy(Self.sample(3360, 1890), dpi: 144)
        try await run("capture.pin.fromClipboard")
        board.clearContents(); board.setString("旧内容", forType: .string)
        var pin = try #require(pins.first)
        pin.panel.focus()
        press(8, "c", .command, in: pin.panel); press(13, "w", .command, in: pin.panel)
        #expect(pins.isEmpty && !pin.panel.isVisible)
        #expect(await eventually { board.data(forType: .png) != nil && isClean })
        #expect(NSBitmapImageRep(data: board.data(forType: .png)!)?.pixelsWide == 3360)

        try await run("capture.pin.fromClipboard")
        pin = try #require(pins.first)
        pin.panel.focus()
        press(1, "s", .command, in: pin.panel)
        #expect(await eventually { !app.ledger.entries().filter { $0.label == "保存图片" }.isEmpty })
        press(13, "w", .command, in: pin.panel)
        #expect(pins.isEmpty)
        #expect(await eventually { isClean })
        let saved = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(saved.count == 1 && saved[0].hasSuffix(".png"))
    }

    @Test func 菜单栏可恢复_选中贴图后键盘留在贴图上_Esc才还给原应用() async throws {
        defer { close() }
        let desk = FakeDesk()
        let app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus)   // 正式的登记表
        app.capabilities.register(.clipboard) { [board] in SystemClipboard(owner: $0, pasteboard: board) }
        let menu = StatusMenu(center: app.center, shortcut: app.shortcut), list = NSMenu()
        defer { menu.remove() }
        func titles() -> [String] { menu.menuNeedsUpdate(list); return list.entries.map(\.title).filter { $0.contains("贴图") || $0.contains("钉") || $0.contains("穿透") } }
        func choose(_ title: String) throws { menu.menuNeedsUpdate(list); try list.choose(title) }
        #expect(titles() == ["从剪贴板钉住"])
        board.clearContents(); board.setString("字", forType: .string)
        for count in 1...3 {
            try choose("从剪贴板钉住")
            #expect(await eventually { (app.runtime.liveInstance(of: "capture.pin") as? PinComponent)?.pins.count == count && app.center.sessions.isEmpty })
        }
        let component = try #require(app.runtime.liveInstance(of: "capture.pin") as? PinComponent), pin = try #require(component.pins.first)
        defer { component.pins.forEach(component.close) }
        #expect(titles() == ["从剪贴板钉住", "隐藏全部贴图", "用键盘操作贴图", "关闭全部贴图…"])
        try choose("隐藏全部贴图")
        #expect(await eventually { component.pins.allSatisfy { !$0.panel.isVisible } })
        #expect(titles() == ["显示隐藏的贴图", "从剪贴板钉住", "关闭全部贴图…"] && list.items[0].title == "显示隐藏的贴图" && list.items[0].badge?.itemCount == 3)   // 活动行在最上面，下面不重复
        try choose("显示隐藏的贴图")
        #expect(await eventually { component.pins.allSatisfy { $0.panel.isVisible && !$0.panel.isKeyWindow } })
        #expect(!titles().contains("显示隐藏的贴图"))
        // 穿透的贴图鼠标点不到，活动行一次全部恢复。
        for pin in component.pins.prefix(2) {
            let through = try #require(pin.panel.fill().first { $0.title == "鼠标穿透" })
            _ = try #require(through.target).perform(through.action, with: through)
        }
        #expect(titles() == ["取消穿透", "从剪贴板钉住", "隐藏全部贴图", "用键盘操作贴图", "关闭全部贴图…"] && list.items[0].title == "取消穿透" && list.items[0].badge?.itemCount == 2)
        #expect(component.pins.map(\.panel.ignoresMouseEvents) == [true, true, false])
        try choose("取消穿透")
        #expect(await eventually { component.pins.allSatisfy { !$0.panel.ignoresMouseEvents } })
        #expect(!titles().contains { $0.contains("穿透") })
        component.pins.dropFirst().forEach(component.close)

        let returned = desk.given.count
        try choose("用键盘操作贴图")
        #expect(await eventually { app.center.sessions.isEmpty && pin.panel.isKeyWindow })
        #expect(desk.given.count == returned)                        // 动作结束不把焦点抢走
        press(53, "\u{1b}", in: pin.panel)
        #expect(await eventually { desk.given.count == returned + 1 } && !pin.panel.isKeyWindow && pin.panel.isVisible)
    }

    @Test func 有几张贴图时_Esc也把键盘还回去_不落到下一张() async throws {
        defer { close() }
        copy(Self.sample(), dpi: 144)
        for _ in 0..<3 { try await run("capture.pin.fromClipboard") }
        try await run("capture.pin.focus")
        #expect(await eventually { pins.contains { $0.panel.isKeyWindow } })
        press(53, "\u{1b}", in: try #require(pins.first { $0.panel.isKeyWindow }?.panel))
        #expect(pins.allSatisfy { !$0.panel.isKeyWindow && $0.panel.isVisible })
        try await Task.sleep(for: .milliseconds(100))                // 系统可能稍后才补一个
        #expect(pins.allSatisfy { !$0.panel.isKeyWindow })
        try await run("capture.pin.focus")
        #expect(await eventually { pins.last?.panel.isKeyWindow == true })
    }
    @Test func 键盘可打开右键菜单_菜单在贴图之上() async throws {
        defer { close() }
        copy(Self.sample(), dpi: 144)
        try await run("capture.pin.fromClipboard")
        let pin = try #require(pins.first), menu = try #require(pin.panel.contentView?.menu)
        for (code, text, modifiers) in [(40, "k", .command), (36, "\r", [])] as [(UInt16, String, NSEvent.ModifierFlags)] {
            let peek = MenuPeek(menu)
            // 别的应用恰好在这时拿走焦点，系统会立即收起菜单，那就再开一次。
            for _ in 0..<5 where peek.titles.isEmpty {
                pin.panel.focus()
                #expect(await eventually { pin.panel.isKeyWindow })
                let timer = Timer(timeInterval: 0.15, target: peek, selector: #selector(MenuPeek.look), userInfo: nil, repeats: false)
                RunLoop.main.add(timer, forMode: .eventTracking)
                press(code, text, modifiers, in: pin.panel)
                timer.invalidate()
            }
            #expect(peek.titles == ["复制", "保存…", "", "放大", "放大", "缩小", "原尺寸", "不透明度", "鼠标穿透", "", "隐藏全部贴图", "关闭"])
            #expect(try #require(peek.level) > pin.panel.level)
        }
    }

    /// 真实的鼠标点按，由应用的事件循环分发。
    func tap(_ name: String, in bar: PinBar, count: Int = 1) throws {
        func find(_ view: NSView) -> NSButton? { (view as? NSButton).flatMap { $0.cell?.accessibilityLabel() == name ? $0 : nil } ?? view.subviews.lazy.compactMap(find).first }
        bar.contentView?.layoutSubtreeIfNeeded()
        let button = try #require(bar.contentView.flatMap(find)), point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: bar.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!, atStart: false)
        }
    }
    @Test func 工具条的更多打开与右键相同的菜单_菜单开着时工具条不收() async throws {
        defer { close() }
        copy(Self.sample(), dpi: 144)
        try await run("capture.pin.fromClipboard")
        let component = try #require(app.runtime.liveInstance(of: "capture.pin") as? PinComponent), bar = component.bar
        let pin = try #require(pins.first), pinBoard = try #require(pin.panel.contentView as? PinBoard)
        component.environment = PinEnvironment(screens: component.environment.screens, pointer: { CGPoint(x: -9999, y: -9999) }, isPressed: { false })
        let peek = MenuPeek(try #require(pin.panel.contentView?.menu), bar: bar)
        for _ in 0..<5 where peek.titles.isEmpty {                     // 别的应用恰好拿走焦点时系统会立即收起菜单
            // 只靠悬停出现。键盘选中的贴图，工具条本来就留着，看不出是不是菜单留住的。
            pinBoard.isHovered = true
            #expect(bar.isVisible && !pin.panel.isKeyWindow)
            let timer = Timer(timeInterval: 1, target: peek, selector: #selector(MenuPeek.look), userInfo: nil, repeats: false)
            RunLoop.main.add(timer, forMode: .eventTracking)
            // 要由事件循环点开：在用例里直接 performClick，菜单开着时主队列停着，收起工具条的任务轮不到。
            try tap("更多", in: bar)
            #expect(await eventually { peek.isOpen })
            pinBoard.isHovered = false
            #expect(await eventually { !peek.isOpen })
            timer.invalidate()
        }
        #expect(peek.titles.first == "复制" && peek.titles.last == "关闭" && peek.titles.contains("鼠标穿透"))
        #expect(peek.isBarVisible)
        #expect(await eventually { !bar.isVisible })                   // 菜单收起、指针也不在，工具条随后收起
    }
    /// 真实的编辑组件，在贴图上直接编辑，不另开窗口。
    @Test func 连点工具条的编辑只盖一层画布_完成后再点仍有效() async throws {
        let app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: folder, permissions: NoPermissions(), focus: FakeDesk().focus,
                              registrations: [.pin, .editor], plugins: Composition.plugins(from: Composition.pluginHeaders, [.pin, .editor]))
        app.capabilities.register(.clipboard) { [board] in SystemClipboard(owner: $0, pasteboard: board) }
        copy(Self.sample(), dpi: 144)
        _ = try await app.center.start(Invocation(action: "capture.pin.fromClipboard", source: .menu)).value.get()
        let component = try #require(app.runtime.liveInstance(of: "capture.pin") as? PinComponent), pin = try #require(component.pins.first)
        var editor: EditorComponent? { app.runtime.liveInstance(of: "capture.editor") as? EditorComponent }
        defer { component.close(pin); board.releaseGlobally() }
        let pinBoard = try #require(pin.panel.contentView as? PinBoard)
        pinBoard.isHovered = true
        try tap("编辑", in: component.bar); try tap("编辑", in: component.bar, count: 2)
        #expect(await eventually { editor?.inlines.first?.panel.isVisible == true })
        try await Task.sleep(for: .milliseconds(500))
        #expect(editor?.inlines.count == 1 && editor?.editors.isEmpty == true && !component.bar.isVisible)
        let first = try #require(editor?.inlines.first)
        first.done()
        #expect(await eventually { first.isClosed && !pin.panel.isEditing })
        pinBoard.isHovered = false; pinBoard.isHovered = true
        try tap("编辑", in: component.bar)
        #expect(await eventually { editor?.inlines.count == 1 && editor?.inlines.first !== first })
        editor?.inlines.first?.done()
        #expect(await eventually { !pin.panel.isEditing })
    }
    @Test func 操作失败时在贴图旁说明() async throws {
        defer { close() }
        copy(Self.sample(), dpi: 144)
        try await run("capture.pin.fromClipboard")
        let pin = try #require(pins.first)
        pin.panel.notify("无法保存到这个位置，请换一个文件夹重试", isError: true)
        let toast = try #require(pin.panel.childWindows?.first)
        #expect(toast.isVisible && toast.ignoresMouseEvents)
        for name in [NSAppearance.Name.aqua, .darkAqua] { toast.appearance = NSAppearance(named: name); _ = try draw(toast, name == .aqua ? "light-toast" : "dark-toast") }
        pin.panel.close()
        #expect(!toast.isVisible)
    }

    /// 视图在两种外观下各画一遍存成图片，供人看；这里只断言方向和底色。
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func 两种外观下的样子(_ name: NSAppearance.Name) async throws {
        defer { close() }
        copy(Self.sample(), dpi: 144)
        try await run("capture.pin.fromClipboard")
        let component = try #require(app.runtime.liveInstance(of: "capture.pin") as? PinComponent)
        for content in [Content.text("待办\n1. 核对报价单\n2. 把截图里的账号遮住再发出去，别忘了同时检查文件名"),
                        .lines([TextLine("The build failed because the token expired.", translation: "构建失败，因为令牌已过期。"), TextLine("Retry later.", translation: "请稍后重试。")])] {
            _ = try await component.perform(Invocation(action: "capture.pin.pin", source: .intake, input: content))
        }
        let narrow = pins[2].panel.frame
        for (index, pin) in pins.enumerated() {
            pin.panel.appearance = NSAppearance(named: name)
            pin.panel.focus()
            #expect(await eventually { pin.panel.isKeyWindow })
            let picture = try draw(pin.panel, "\(name == .aqua ? "light" : "dark")-\(index)")
            if index == 0 { #expect(pixel(picture, 40, 90)[0] > 200 && pixel(picture, 300, 250)[2] > 180) } else {
                let back = pixel(picture, picture.width / 2, picture.height - 12)[0]
                #expect(name == .aqua ? back > 230 : back < 70)
            }
        }
        pins.last!.panel.stretch(to: CGSize(width: 220, height: 200), around: CGPoint(x: narrow.minX, y: narrow.maxY))
        _ = try draw(pins.last!.panel, "\(name == .aqua ? "light" : "dark")-narrow")
        #expect(try #require(pins.last?.panel.page).size.height > 155)   // 折行后更高，仍是上下排列
    }
    /// 设了 PIN_SHOTS 才落盘。
    func draw(_ window: NSWindow, _ name: String) throws -> CGImage {
        let view = try #require(window.contentView)
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        if let shots = ProcessInfo.processInfo.environment["PIN_SHOTS"] { try rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: shots).appending(path: "\(name).png")) }
        return try #require(rep.cgImage)
    }
}
