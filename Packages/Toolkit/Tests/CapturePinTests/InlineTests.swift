import AppKit
@testable import CapturePin
import Contracts
import Testing
import ToolkitTestSupport

/// 贴图上直接编辑时，只有真的上屏才看得到的几样：前后次序、键盘、跟着藏起。与其余用例共用一套窗口，所以并在同一个逐个跑的套件里。
extension 贴图 {
    /// 点铅笔，等画布盖上。
    private func draw(on pin: PinComponent.Pin, _ table: Table) async throws -> Sheet {
        var sheet: Sheet?
        Painter.script.perform = { call, owner throws(ActionError) in
            if case .image(let given) = call.input { given.release() }
            guard case .window(let window) = call.target, let host = NSApp.window(withWindowNumber: Int(window.number)) else { throw .stale }
            let made = Sheet(over: host); sheet = made
            await made.done.wait()
            guard let picture = made.picture else { made.remove(); throw .cancelled }
            // 与编辑组件一样，等贴图换好图再收。那时贴图已不在编辑中，又能接键盘了。
            Task { try? await Task.sleep(for: .milliseconds(100)); made.remove() }
            return .image(try ImageRef(copying: picture, scale: 2, owner: owner))
        }
        pin.board.isHovered = true
        try table.press("编辑")
        try #require(await eventually { sheet != nil })
        return sheet!
    }

    @Test func 点铅笔_这张到最前_画布盖得一点不差_键盘在画布上_工具条收起() async throws {
        let table = try Table(drawing: true), pin = try await table.image(), other = try await table.image()
        pin.board.isHovered = true
        #expect(table.tools == ["不透明度", "编辑", "复制", "更多", "关闭"])
        let front = NSWorkspace.shared.frontmostApplication
        #expect(front != .current)
        let sheet = try await draw(on: pin, table)
        let order = (NSWindow.windowNumbers(options: []) ?? []).map(\.intValue).filter([sheet, pin.panel, other.panel].map(\.windowNumber).contains)
        #expect(order == [sheet, pin.panel, other.panel].map(\.windowNumber))
        #expect(sheet.frame == pin.panel.frame)
        #expect(sheet.isKeyWindow)
        #expect(!table.bar.isVisible)
        // 不看 `NSApp.isActive`：不激活的面板拿到键盘时它也为真，见 AppTests/Support.swift 的 `isInFront`。
        #expect(NSWorkspace.shared.frontmostApplication == front)
        pin.board.isHovered = true                                    // 从透明的地方指进来
        #expect(!table.bar.isVisible)
        other.board.isHovered = true                                  // 别的贴图照常
        #expect(table.bar.parent === other.panel)
        other.board.isHovered = false

        sheet.picture = TestImage.make()
        table.pointer = CGPoint(x: pin.panel.frame.midX, y: pin.panel.frame.midY)
        sheet.done.open()
        #expect(await eventually { !pin.panel.isEditing && !sheet.isVisible })
        #expect(!pin.panel.isKeyWindow)                               // 键盘还给原应用
        #expect(!other.panel.isKeyWindow)
        #expect(NSWorkspace.shared.frontmostApplication == front)
        #expect(await eventually { !NSApp.isActive })                 // 没有窗口拿着键盘了，这时才该为假
        #expect(table.bar.parent === pin.panel)                       // 指针没动过，工具条自己回来
        #expect(table.windows.count == 2)
        table.pins.forEach(table.component.close)
        #expect(await eventually { table.isClean })
    }
    @Test func 编辑中截图_画布当场跟着藏好_键盘不落到别的贴图上() async throws {
        let table = try Table(drawing: true), pin = try await table.image(), other = try await table.image(), sheet = try await draw(on: pin, table)
        let lift = table.bench.curtain.draw()
        #expect(!sheet.isVisible)
        #expect(table.windows.isEmpty)
        #expect(table.sides.isEmpty)
        #expect(!pin.panel.isKeyWindow && !other.panel.isKeyWindow)
        lift()
        #expect(pin.panel.isVisible)
        #expect(pin.panel.isEditing)
        #expect(!other.panel.isKeyWindow)
        sheet.done.open()
        #expect(await eventually { !pin.panel.isEditing })
        table.pins.forEach(table.component.close)
        #expect(await eventually { table.isClean })
    }
    @Test func 画布上按关闭_完成换图再关_开不了画布就在贴图下沿说明() async throws {
        let table = try Table(drawing: true), pin = try await table.image(), sheet = try await draw(on: pin, table)
        sheet.picture = TestImage.make()
        sheet.parent?.performClose(nil)
        #expect(await eventually { table.isClean && !sheet.isVisible })
        let next = try await table.image()
        Painter.script.perform = { call, _ throws(ActionError) in if case .image(let given) = call.input { given.release() }; throw .stale }
        next.board.isHovered = true
        try table.press("编辑")
        #expect(await eventually { next.panel.notice == "没有完成，再试一次" } && !next.panel.isEditing && next.panel.isVisible)
        table.component.close(next)
        #expect(await eventually { table.isClean })
    }
}
