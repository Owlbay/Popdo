import AppKit
@testable import CaptureEditor
import Contracts
import Testing
import ToolkitTestSupport

/// 复制或保存成功后喊一声「有谁要这张图」（拖放架规格第 2 节「上架」表）。
@MainActor @Suite(.serialized) struct 编辑收场的通知 {
    private static let place = ScreenTarget.region(CGRect(x: 10, y: 20, width: 400, height: 300), on: .init(id: 9999, uuid: "假屏", pixelWidth: 800, pixelHeight: 600, scale: 1))
    private func desk(_ tool: Tool = .pen, offers: [ActionDescriptor] = [Offers.pin, Offers.shelf]) throws -> Desk { try Desk(tool, offers: offers, target: Self.place) }
    private func draw(_ desk: Desk, _ y: CGFloat = 20) { desk.drag(from: CGPoint(x: 20, y: y), to: CGPoint(x: 120, y: y + 60)) }
    private func copy(_ desk: Desk) async {
        let before = desk.clipboard.writes.count
        desk.editor.copyImage()
        #expect(await eventually { desk.clipboard.writes.count == before + 1 && desk.canvas.notice?.text == "已复制" })
    }
    /// 不多不少通知了几次。通知不等结果，另走一步才到，所以先等它到，再等一会儿看有没有多的。
    private func heard(_ count: Int, _ desk: Desk) async throws -> Bool {
        _ = await eventually { desk.handoff.captured.count >= count }
        try await Task.sleep(for: .milliseconds(30))
        return desk.handoff.captured.count == count
    }

    @Test func 复制通知一次_没改再复制不通知_改一笔再复制又通知() async throws {
        let desk = try desk()
        await copy(desk)
        #expect(try await heard(1, desk))
        #expect(desk.handoff.captured.map(\.width) == [400] && desk.handoff.captured[0].target == Self.place)
        await copy(desk)
        #expect(try await heard(1, desk))
        draw(desk)
        await copy(desk)
        #expect(try await heard(2, desk) && desk.handoff.performed.isEmpty)
        await desk.close()
    }
    @Test func 复制并关闭_通知一次_窗口照常收起() async throws {
        let desk = try desk()
        draw(desk)
        desk.editor.copyAndClose()
        #expect(await eventually { desk.editor.isClosed })
        #expect(try await heard(1, desk) && desk.clipboard.writes == [.image])
        await desk.close()
    }
    @Test func 保存通知一次_先后复制保存同一份只算一次() async throws {
        let desk = try desk()
        draw(desk)
        desk.editor.save()
        #expect(await eventually { desk.canvas.notice?.text == "已保存" })
        #expect(try await heard(1, desk))
        #expect(desk.handoff.captured.map(\.width) == [400] && desk.handoff.captured[0].target == Self.place)
        await copy(desk)
        #expect(try await heard(1, desk))
        draw(desk, 120)
        await copy(desk)
        try await desk.editor.saveImage()
        #expect(try await heard(2, desk) && desk.files.saved.count == 2)
        await desk.close()
    }
    /// 存的是裁过的那一份，确认裁剪之后画布上就是它。
    @Test func 裁剪没确认就保存_通知的是裁好的_接着复制不重复() async throws {
        let desk = try desk(.crop)
        desk.drag(from: CGPoint(x: 50, y: 60), to: CGPoint(x: 250, y: 160))
        try await desk.editor.saveImage()
        await copy(desk)
        #expect(try await heard(1, desk))
        #expect(desk.handoff.captured.map(\.width) == [200] && desk.clipboard.image?.width == 200)
        await desk.close()
    }
    @Test func 连着复制两份不同的_只通知最后写进去的() async throws {
        let desk = try desk()
        desk.editor.copyImage()
        draw(desk)
        desk.editor.copyImage()
        #expect(await eventually { desk.canvas.notice?.text == "已复制" })
        #expect(try await heard(1, desk) && desk.clipboard.writes.count == 1)
        await copy(desk)                                     // 与最后那份相同
        #expect(try await heard(1, desk))
        await desk.close()
    }

    @Test func 交给别的工具_不通知() async throws {
        let desk = try desk()
        draw(desk)
        desk.editor.handOff(Offers.pin)
        #expect(await eventually { desk.handoff.performed.count == 1 && desk.canvas.delivering == nil })
        desk.editor.startLive(Offers.pin)
        #expect(await eventually { desk.handoff.performed.count == 2 && desk.canvas.delivering == nil })
        #expect(try await heard(0, desk))
        await desk.close()
    }
    @Test func 取消与失败不通知_随后办成了照样通知() async throws {
        let desk = try desk()
        draw(desk)
        desk.clipboard.error = .failed(.clipboard, "写不进去")
        desk.editor.copyImage()
        #expect(await eventually { desk.canvas.notice?.text == "没有复制：写不进去" })
        for error in [ActionError.cancelled, .failed(.diskFull, "磁盘已满")] {
            desk.files.error = error
            await #expect(throws: error) { try await desk.editor.saveImage() }
        }
        #expect(try await heard(0, desk))
        desk.clipboard.error = nil
        await copy(desk)
        #expect(try await heard(1, desk))
        await desk.close()
    }

    @Test func 对方没办成_复制与保存照旧_不提示_账本上不多出图片() async throws {
        let desk = try desk()
        draw(desk)
        let before = desk.ledger.entries().count
        desk.handoff.error = .failed(.image, "放不下")
        await copy(desk)
        draw(desk, 120)
        try await desk.editor.saveImage()
        #expect(try await heard(2, desk) && desk.files.saved.count == 1 && desk.editor.unsaved == nil)
        #expect(desk.canvas.notice?.isFailure != true && desk.ledger.entries().count == before)
        await desk.close()
    }
    @Test func 对方迟迟不返回_复制并关闭不等它() async throws {
        let desk = try desk(), gate = Gate()
        desk.handoff.gate = gate
        desk.editor.copyAndClose()
        #expect(await eventually { desk.editor.isClosed && gate.arrivals == 1 })
        await desk.editor.finishWork()
        #expect(desk.ledger.entries().count == 1)            // 只剩交出去的那一份
        gate.open()
        #expect(await eventually { desk.ledger.entries().isEmpty })
    }
    @Test func 没有人接时_复制与保存照旧() async throws {
        let desk = try desk(offers: [Offers.pin])
        await copy(desk)
        try await desk.editor.saveImage()
        #expect(try await heard(0, desk) && desk.handoff.performed.isEmpty && desk.files.saved.count == 1)
        await desk.close()
    }

    /// 与编辑窗口共用一套服务，但贴图本来就在屏幕上，它的复制、保存和完成都不算截图收场。
    @Test func 贴图上直接编辑_复制_保存_完成都不通知() async throws {
        let handoff = Offers([Offers.shelf]), spot = try PinSpot(handoff: handoff), (editor, result) = try await spot.open()
        editor.draw()
        #expect(editor.command("c"))
        #expect(await eventually { editor.canvas.notice?.text == "已复制" } && spot.clipboard.writes == [.image])
        try await #require(editor.unsaved).save()
        #expect(spot.files.saved.count == 1)
        editor.done()
        guard case .image(let image) = try await result.value.get() else { throw ActionError.notAccepted }
        image.release()
        try await Task.sleep(for: .milliseconds(30))
        #expect(handoff.captured.isEmpty && handoff.performed.isEmpty)
        // 同一个组件、同一个替身，换成编辑窗口就会通知：上面的零不是没接上。
        let base = try ImageRef(copying: PinSpot.picture, scale: 2, owner: spot.owner)
        var window: EditorController?
        spot.component.willShow = { $0.bringForward = {}; window = $0 }
        _ = try await spot.component.perform(Invocation(action: "capture.editor.open", source: .resultPanel, input: .image(base)))
        window?.copyImage()
        #expect(await eventually { handoff.captured.count == 1 })
        try await spot.close()
    }
}
