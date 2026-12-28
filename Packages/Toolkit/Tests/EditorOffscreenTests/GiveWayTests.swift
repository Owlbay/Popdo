import AppKit
@testable import CaptureEditor
import Contracts
import Testing
import ToolkitTestSupport

/// 钉住之后屏幕上只留贴图：编辑窗口自己收起（规格 EDT-07）。
@MainActor @Suite(.serialized) struct 交出去之后收起 {
    private func drawn(_ offer: ActionDescriptor = Offers.replacing) throws -> Desk {
        let desk = try Desk(offers: [offer])
        desk.drag(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 120, y: 90))
        #expect(desk.canvas.isDirty)
        return desk
    }

    @Test func 钉住成功就关窗_没保存过也不问() async throws {
        let desk = try drawn()
        desk.editor.handOff(Offers.replacing)
        #expect(await eventually { desk.editor.isClosed })
        #expect(desk.handoff.performed == [Offers.replacing.id] && desk.files.saved.isEmpty)
        await desk.close()
    }
    @Test func 别的去处办成了窗口照旧() async throws {
        let desk = try drawn(Offers.pin)
        desk.editor.handOff(Offers.pin)
        #expect(await eventually { desk.handoff.performed.count == 1 && desk.canvas.delivering == nil })
        try await Task.sleep(for: .milliseconds(30))
        #expect(!desk.editor.isClosed)
        await desk.close()
    }
    @Test(arguments: [ActionError.busy(nil, nil), .cancelled]) func 没钉成就留着(_ error: ActionError) async throws {
        let desk = try drawn()
        desk.handoff.error = error
        desk.editor.handOff(Offers.replacing)
        #expect(await eventually { desk.handoff.performed.count == 1 && desk.canvas.delivering == nil })
        try await Task.sleep(for: .milliseconds(30))
        #expect(!desk.editor.isClosed && desk.canvas.document.marks.count == 1)
        await desk.close()
    }
    /// 新画的那笔不在贴图里，关了就丢了。
    @Test func 交接期间又画了一笔_窗口和笔迹都在() async throws {
        let desk = try drawn(), gate = Gate()
        desk.handoff.gate = gate
        desk.editor.handOff(Offers.replacing)
        #expect(await eventually { gate.arrivals == 1 })
        desk.drag(from: CGPoint(x: 20, y: 120), to: CGPoint(x: 120, y: 190))
        gate.open()
        #expect(await eventually { desk.canvas.delivering == nil })
        try await Task.sleep(for: .milliseconds(30))
        #expect(!desk.editor.isClosed && desk.canvas.document.marks.count == 2)
        await desk.close()
    }
}
