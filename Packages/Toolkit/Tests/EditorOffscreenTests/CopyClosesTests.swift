import AppKit
@testable import CaptureEditor
import Contracts
import Look
import Testing
import ToolkitTestSupport

/// 复制好了编辑窗口自己关闭（规格 CAP-04）。
@MainActor @Suite(.serialized) struct 复制之后关窗 {
    private func drawn() throws -> Desk {
        let desk = try Desk()
        desk.drag(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 120, y: 90))
        #expect(desk.canvas.isDirty)
        return desk
    }
    private func pixels(_ image: CGImage) throws -> Data { try #require(image.dataProvider?.data) as Data }
    private func draw(_ desk: Desk) { desk.drag(from: CGPoint(x: 20, y: 120), to: CGPoint(x: 120, y: 190)) }

    @Test(arguments: ["复制按钮", "⌘C", "⌘⏎"]) func 复制成功就关窗_没保存过也不问(_ way: String) async throws {
        let desk = try drawn()
        switch way {
        case "复制按钮": try #require(desk.bar.subviews.compactMap { $0 as? FloatingBarButton }.first { $0.cell?.accessibilityLabel() == "复制" }).pressByKey()
        case "⌘C": desk.window.copy(nil)   // 主菜单的 ⌘C 最后到这里
        default: #expect(desk.combo("\r", .command))
        }
        #expect(await eventually { desk.editor.isClosed })
        #expect(desk.clipboard.writes == [.image] && desk.files.saved.isEmpty)
        await desk.close()
    }
    @Test(arguments: ["更多菜单", "⌥⌘C"]) func 复制并继续编辑_窗口和笔迹都在(_ way: String) async throws {
        let desk = try drawn()
        if way == "⌥⌘C" { #expect(desk.combo("c", [.command, .option])) } else {
            let menu = desk.bar.menu(), at = try #require(menu.items.firstIndex { $0.title == "复制并继续编辑" })
            menu.performActionForItem(at: at)
        }
        #expect(await eventually { desk.canvas.notice?.text == "已复制" })
        try await Task.sleep(for: .milliseconds(30))
        #expect(!desk.editor.isClosed && desk.clipboard.writes == [.image] && desk.canvas.document.marks.count == 1)
        await desk.close()
    }
    @Test func 没复制成就留着_再按一次成功才关() async throws {
        let desk = try drawn()
        desk.clipboard.error = .failed(.clipboard, "写不进去")
        desk.window.copy(nil)
        #expect(await eventually { desk.canvas.notice?.text == "没有复制：写不进去" })
        try await Task.sleep(for: .milliseconds(30))
        #expect(!desk.editor.isClosed && desk.canvas.document.marks.count == 1)
        desk.clipboard.error = nil
        desk.window.copy(nil)
        #expect(await eventually { desk.editor.isClosed })
        await desk.close()
    }
    /// 新画的那笔不在剪贴板里，关了就丢了。
    @Test func 复制期间又画了一笔_窗口和笔迹都在() async throws {
        let desk = try drawn(), gate = Gate()
        desk.clipboard.gate = gate
        desk.window.copy(nil)
        #expect(await eventually { gate.arrivals == 1 })
        draw(desk)
        gate.open()
        #expect(await eventually { !desk.canvas.isCopying })
        try await Task.sleep(for: .milliseconds(30))
        #expect(!desk.editor.isClosed && desk.canvas.document.marks.count == 2)
        await desk.close()
    }
    @Test func 复制期间改过又按了一次_写进后来那份再关() async throws {
        let desk = try drawn(), gate = Gate()
        desk.clipboard.gate = gate
        desk.window.copy(nil)
        #expect(await eventually { gate.arrivals == 1 })
        draw(desk)
        let wanted = try Composer.make(desk.canvas.document, base: desk.canvas.backdrop.base, owner: desk.ledger.host), latest = try pixels(wanted.cgImage())
        wanted.release()
        desk.window.copy(nil)
        gate.open()
        #expect(await eventually { desk.editor.isClosed })
        #expect(try pixels(#require(desk.clipboard.image)) == latest)
        await desk.close()
    }
}
