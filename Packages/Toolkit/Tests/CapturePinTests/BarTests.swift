import AppKit
@testable import CapturePin
import Contracts
import Look
import Testing
import ToolkitTestSupport

/// 贴图旁的工具条、不透明度滑杆与鼠标穿透。与其余用例共用一套窗口，所以并在同一个逐个跑的套件里。
extension 贴图 {
    var bar: PinBar { table.bar }

    // MARK: 工具条

    @Test func 指针移入就出现在下方_只有一扇_不算贴图() async throws {
        let first = try await table.image(), second = try await table.pin(.text("一段文字"))
        #expect(table.sides.isEmpty)
        first.board.isHovered = true
        #expect(bar.isVisible && bar.parent === first.panel && table.sides == [bar] && table.windows.count == 2)
        #expect(bar.frame == CGRect(x: first.panel.frame.minX, y: first.panel.frame.minY - 52, width: 222, height: 44))
        #expect(table.tools == ["不透明度", "再次编辑", "复制", "更多", "关闭"])
        #expect(!bar.canBecomeKey && bar.allowsToolTipsWhenApplicationIsInactive && bar.level == first.panel.level)
        first.board.isHovered = false; second.board.isHovered = true
        #expect(bar.parent === second.panel && table.tools == ["不透明度", "复制", "更多", "关闭"])   // 文字没有可交接的动作
        #expect(first.panel.childWindows?.isEmpty != false)
    }
    @Test func 移到工具条要跨过空隙_隔一会儿才收() async throws {
        let pin = try await table.image()
        pin.board.isHovered = true
        pin.board.isHovered = false
        #expect(bar.isVisible)
        table.pointer = CGPoint(x: bar.frame.midX, y: bar.frame.midY)
        bar.onHover(true)
        try await Task.sleep(for: .milliseconds(450))
        #expect(bar.isVisible)
        table.pointer = CGPoint(x: -500, y: -500)
        bar.onHover(false)
        #expect(bar.isVisible)
        #expect(await eventually { !bar.isVisible } && table.sides.isEmpty)
    }
    @Test func 键盘选中时也出现_交还后收起() async throws {
        let pin = try await table.image()
        try await bench.run("capture.pin.focus")
        #expect(bar.parent === pin.panel && pin.panel.isKeyWindow)
        #expect(table.sides.count == 2)                               // 还有选中框
        pin.press(124)
        #expect(bar.frame.minX == pin.panel.frame.minX)               // 用方向键移动时跟着走
        pin.press(53, "\u{1b}")
        #expect(await eventually { table.sides.isEmpty })
    }
    /// 选中框是另一扇窗，鼠标拖动时跟不紧贴图，所以只在用键盘时出现。
    @Test func 用鼠标点或拖都没有选中框_按键后才有() async throws {
        let pin = try await table.image()
        func framed() -> Bool { pin.panel.childWindows?.contains { $0 !== bar } ?? false }
        pin.panel.makeKeyAndOrderFront(nil)                           // 点一下贴图，系统就把键盘给它
        #expect(pin.panel.isKeyWindow && !framed())
        pin.press(124)
        #expect(framed())
        pin.mouse(.leftMouseDown, 98, 2)                              // 按在角上，不进系统的拖动
        #expect(pin.panel.isKeyWindow && !framed())
        pin.mouse(.leftMouseUp, 98, 2)
        #expect(!framed())
        try await bench.run("capture.pin.focus")
        #expect(framed())
    }
    @Test func 拖动和缩放时收起_停下再出现_子窗口跟着移动() async throws {
        let pin = try await table.image()
        pin.board.isHovered = true
        table.isPressed = true
        pin.panel.setFrameOrigin(CGPoint(x: 200, y: 200))
        #expect(!bar.isVisible)
        try await Task.sleep(for: .milliseconds(400))
        #expect(!bar.isVisible)                                       // 还没松手
        table.isPressed = false
        #expect(await eventually { bar.isVisible })
        #expect(bar.frame.origin == CGPoint(x: 200, y: 148))
        pin.board.magnify(with: Pinch(0.2))
        #expect(!bar.isVisible)
        #expect(await eventually { bar.isVisible && bar.frame.minX == pin.panel.frame.minX })
    }
    @Test func 截图期间与隐藏时一起收起() async throws {
        let pin = try await table.image()
        try await bench.run("capture.pin.focus")
        pin.board.isHovered = true
        let lift = bench.curtain.draw()
        #expect(table.windows.isEmpty && table.sides.isEmpty)         // 当场收完，截图不用等
        lift()
        #expect(pin.panel.isVisible)
        pin.board.isHovered = true
        try await bench.run("capture.pin.hideAll")
        #expect(table.sides.isEmpty && !pin.board.isHovered)
    }
    @Test func 按钮各做各的事_编辑停用后按钮也没了() async throws {
        var edited = 0
        Peer.script.perform = { _, _ throws(ActionError) in edited += 1; return .empty }
        let pin = try await table.image()
        pin.board.isHovered = true
        try table.press("复制")
        #expect(await eventually { bench.clipboard.writes == [.image] })
        try table.press("再次编辑")
        #expect(await eventually { edited == 1 })
        try await bench.runtime.disable(["test.peer"])
        #expect(table.tools == ["不透明度", "复制", "更多", "关闭"])
        try table.press("关闭")
        #expect(table.isClean)
    }
    @Test func 菜单开着时编辑停用_收起菜单后按钮也没了() async throws {
        let pin = try await table.image()
        pin.board.isHovered = true
        pin.panel.menuWillOpen(NSMenu())
        try await bench.runtime.disable(["test.peer"])
        #expect(table.tools.contains("再次编辑"))                     // 菜单开着时工具条不动
        pin.panel.menuDidClose(NSMenu())
        #expect(await eventually { table.tools == ["不透明度", "复制", "更多", "关闭"] })
    }

    /// 会话的开始、结束与每次进度都通知到这里。重排会丢掉悬停、提示、旁白的位置，也会让正按着的按钮不见。
    @Test func 与交接无关的通知不重排_指针在空隙里也不提前收() async throws {
        let pin = try await table.image()
        pin.board.isHovered = true
        let buttons = Table.all(FloatingBarButton.self, in: bar.contentView!)
        for _ in 0..<5 { bench.router.changes.send() }
        #expect(Table.all(FloatingBarButton.self, in: bar.contentView!).elementsEqual(buttons, by: ===) && buttons.count == 5)
        pin.board.isHovered = false
        bench.router.changes.send()
        #expect(bar.isVisible)
    }

    // MARK: 不透明度

    @Test func 滑杆二十到一百_即时生效_工具条不跟着变淡_复制仍是原图() async throws {
        let pin = try await table.image()
        pin.board.isHovered = true
        try table.press("不透明度")
        let slider = try #require(table.slider)
        #expect(slider.minValue == 20 && slider.maxValue == 100 && slider.doubleValue == 100 && slider.isContinuous)
        #expect(bar.frame.width == 333 && bar.isKeyWindow)
        for (asked, got) in [(60.4, 0.6), (0, 0.2), (300, 1), (20, 0.2)] {
            try table.slide(to: asked)
            #expect(abs(pin.panel.alphaValue - got) < 0.001)
        }
        #expect(bar.alphaValue == 1 && Table.all(NSTextField.self, in: bar.contentView!).map(\.stringValue) == ["20%"])
        #expect(pin.panel.fill().first { $0.title == "不透明度" }?.badge?.stringValue == "20%")
        try pin.choose("复制")
        #expect(await eventually { bench.clipboard.image != nil })
        #expect(TestImage.pixel(bench.clipboard.image!, 0, 0) == TestImage.pixel(TestImage.make(), 0, 0) && bench.clipboard.image?.width == 200)
        try table.press("完成")
        #expect(!bar.isTuning && table.tools.contains("复制") && !bar.isKeyWindow && !pin.panel.isKeyWindow)   // 值保留，换回工具条，键盘交还
        #expect(abs(pin.panel.alphaValue - 0.2) < 0.001)
    }
    @Test func 从键盘打开时焦点在滑杆_方向键调值_Esc回到贴图() async throws {
        let pin = try await table.image()
        try await bench.run("capture.pin.focus")
        try pin.choose("不透明度")
        let slider = try #require(table.slider)
        #expect(bar.isKeyWindow && bar.firstResponder === slider)
        func press(_ code: UInt16, _ characters: String) {
            bar.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: bar.windowNumber,
                                           context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
        }
        press(123, "\u{F702}")
        let lower = pin.panel.alphaValue
        #expect(lower < 1 && lower >= 0.8)
        press(124, "\u{F703}")
        #expect(pin.panel.alphaValue > lower)
        press(123, "\u{F702}")
        press(53, "\u{1b}")
        #expect(!bar.isTuning && pin.panel.isKeyWindow && pin.panel.isVisible && pin.panel.alphaValue < 1)
    }
    @Test func 点别处就收起滑杆_贴图关掉时也收() async throws {
        let pin = try await table.image(), other = try await table.image()
        try pin.choose("不透明度"); try table.slide(to: 50)
        other.panel.makeKey()
        #expect(!bar.isTuning && other.panel.isKeyWindow && pin.panel.alphaValue == 0.5 && other.panel.alphaValue == 1)
        try pin.choose("不透明度")
        table.component.close(pin)
        #expect(!bar.isTuning && bar.parent !== pin.panel)
        table.component.close(other)
        #expect(table.isClean)
    }

    // MARK: 菜单

    @Test func 菜单不列放大缩小_按键照常() async throws {
        let pin = try await table.image()
        #expect(pin.titles() == ["复制", "保存…", "再次编辑", "原尺寸", "不透明度", "鼠标穿透", "隐藏全部贴图", "关闭"])
        let items = pin.panel.fill()
        #expect(items.filter { $0.isSeparatorItem }.count == 2 && !items.contains { $0.isSectionHeader || $0.submenu != nil })
        #expect(pin.press(24, "=", .command) && pin.panel.zoom == 1.25)
        #expect(pin.press(24, "+", [.command, .shift]) && pin.panel.zoom == 1.5625)
        #expect(pin.press(27, "-", .command) && pin.panel.zoom == 1.25)
        #expect(pin.press(29, "0", .command) && pin.panel.zoom == 1)
        #expect(try await table.pin(.text("字")).titles() == ["复制", "存为图片…", "原尺寸", "不透明度", "鼠标穿透", "隐藏全部贴图", "关闭"])
    }

    // MARK: 鼠标穿透

    func isOn(_ pin: PinComponent.Pin) -> Bool { pin.panel.fill().first { $0.title == "鼠标穿透" }?.state == .on }

    @Test func 穿透只挡鼠标_虚线框与按钮在子窗口里_按钮只恢复这一张() async throws {
        let first = try await table.image(), second = try await table.image()
        try first.choose("不透明度"); try table.slide(to: 60)
        for pin in [first, second] { try pin.choose("鼠标穿透") }
        #expect(first.panel.ignoresMouseEvents && first.panel.isThrough && isOn(first) && abs(first.panel.alphaValue - 0.6) < 0.001 && second.panel.alphaValue == 1)
        #expect(!bar.isVisible && !first.panel.isKeyWindow)
        let button = try #require(first.exit), window = try #require(button.window)
        #expect(!window.ignoresMouseEvents && window.alphaValue == 1 && !(window is PinPanel) && window.allowsToolTipsWhenApplicationIsInactive)
        #expect(window.frame == CGRect(x: first.panel.frame.minX - 14, y: first.panel.frame.maxY - 16, width: 36, height: 32))
        #expect(button.cell?.accessibilityLabel() == "取消穿透" && button.toolTip == "取消穿透" && button.cell?.accessibilitySubrole() == nil)
        let outline = try #require(first.panel.childWindows?.first { $0 !== window })
        #expect(outline.ignoresMouseEvents && outline.frame == first.panel.frame && outline.alphaValue == 1)
        button.press()
        #expect(!first.panel.ignoresMouseEvents && !isOn(first) && first.exit == nil && first.panel.childWindows?.isEmpty != false)
        #expect(second.panel.ignoresMouseEvents && abs(first.panel.alphaValue - 0.6) < 0.001)
    }
    @Test func 命令恢复全部_没有穿透的贴图时不可用_报上张数() async throws {
        let cancel: ActionID = "capture.pin.cancelThrough"
        /// 菜单里的那几行。
        func held() -> [Holding] { bench.router.holdings.flatMap { $0.menu ?? [$0] } }
        let first = try await table.image(), second = try await table.pin(.text("字"))
        #expect(bench.router.availability(of: cancel, from: .menu) != nil && held().isEmpty)
        for pin in [first, second] { try pin.choose("鼠标穿透") }
        #expect(held() == [Holding(title: "取消穿透", symbol: "cursorarrow.and.square.on.square.dashed", count: 2, action: cancel)])
        for entry in [EntryID.menu, .search, .hotkey] { #expect(bench.router.availability(of: cancel, from: entry) == nil) }
        try await bench.run("capture.pin.hideAll")
        #expect(held().map(\.title) == ["显示隐藏的贴图", "取消穿透"] && held().map(\.count) == [2, 2])
        try await bench.run("capture.pin.restoreAll")
        try await bench.run(cancel, from: .hotkey)
        #expect([first, second].allSatisfy { !$0.panel.ignoresMouseEvents && $0.exit == nil } && held().isEmpty)
        #expect(bench.router.availability(of: cancel, from: .menu) != nil)
        #expect(CommandSearch.rank(PinComponent.manifest.actions, query: "穿透").map(\.id) == [cancel])
    }
    @Test func 隐藏_锁屏_截图之后仍穿透() async throws {
        let pin = try await table.image()
        try pin.choose("鼠标穿透")
        func isThrough() -> Bool { pin.panel.isVisible && pin.panel.ignoresMouseEvents && pin.exit?.window?.isVisible == true && table.sides.count == 2 }
        #expect(isThrough())
        try await bench.run("capture.pin.hideAll")
        #expect(table.sides.isEmpty)
        try await bench.run("capture.pin.restoreAll")
        #expect(isThrough())
        bench.events.send(.locked); bench.events.send(.unlocked)
        #expect(table.sides.isEmpty)
        try await bench.run("capture.pin.restoreAll")
        #expect(isThrough())
        let lift = bench.curtain.draw()
        #expect(table.sides.isEmpty)
        lift()
        #expect(isThrough())
    }
    @Test func 穿透后仍能用键盘选中并取消_进入时交还键盘() async throws {
        let pin = try await table.image()
        try await bench.run("capture.pin.focus")
        try pin.choose("鼠标穿透")
        #expect(!pin.panel.isKeyWindow && pin.panel.isVisible && pin.panel.isThrough)
        #expect(await eventually { !bar.isVisible })
        try await bench.run("capture.pin.focus")
        #expect(pin.panel.isKeyWindow && isOn(pin))
        pin.press(124)
        #expect(pin.exit?.window?.frame.minX == pin.panel.frame.minX - 14)
        try pin.choose("鼠标穿透")
        #expect(!pin.panel.isThrough && pin.panel.isKeyWindow && pin.exit == nil)
    }
    @Test func 关闭贴图后子窗口都关_不被任何人留着() async throws {
        final class Weak { weak var panel: PinPanel?; weak var exit: NSWindow?; weak var outline: NSWindow?; weak var image: ImageRef? }
        let kept = Weak()
        func openAndClose() async throws {
            let pin = try await table.image()
            pin.board.isHovered = true
            try pin.choose("鼠标穿透")
            try await bench.run("capture.pin.focus")
            #expect(table.sides.count == 3)
            kept.panel = pin.panel; kept.exit = pin.exit?.window
            kept.outline = pin.panel.childWindows?.first { $0 !== kept.exit && $0 !== bar }
            #expect(kept.exit != nil && kept.outline != nil)
            if case .image(let image) = pin.content { kept.image = image }
            table.component.close(pin)
            #expect(table.isClean)
        }
        try await openAndClose()
        #expect(await eventually { kept.panel == nil && kept.exit == nil && kept.outline == nil && kept.image == nil })
    }

    // MARK: 未保存项

    @Test func 未保存项带说明和缩略图_存过之后才有位置() async throws {
        let image = try await table.image(width: 1200, height: 300), text = try await table.pin(.text((1...300).map { "第 \($0) 行" }.joined(separator: "\n")))
        let items = table.component.unsaved
        #expect(items.map(\.title) == [image, text].map(\.title) && items.allSatisfy { $0.detail == "钉在最前" && $0.savedLocation() == nil })
        #expect(items[0].thumbnail.map { [$0.width, $0.height] } == [224, 56] && items[1].thumbnail.map { [$0.width, $0.height] } == [224, 144])
        #expect(TestImage.pixel(try #require(items[0].thumbnail), 1, 1)[1] > 200)                    // 左上角的绿块还在左上角
        #expect(TestImage.pixel(try #require(items[1].thumbnail), 1, 1) == [255, 255, 255, 255])
        try await items[0].save()
        #expect(items[0].savedLocation() == URL(filePath: "/dev/null") && items[1].savedLocation() == nil)
        #expect(image.isSaved && table.component.unsaved.map(\.title) == [text.title])
        bench.files.error = .cancelled
        await #expect(throws: ActionError.cancelled) { try await items[1].save() }
        #expect(items[1].savedLocation() == nil)
        try await bench.run("capture.pin.hideAll")
        #expect(table.component.unsaved.map(\.detail) == ["隐藏中"])
    }
}
