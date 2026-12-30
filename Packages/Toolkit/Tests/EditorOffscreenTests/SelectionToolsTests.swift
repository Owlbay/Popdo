import Contracts
import CoreGraphics
import Testing
import ToolkitTestSupport
@testable import CaptureEditor

@MainActor @Suite struct 截图区域工具 {
    @Test func 模糊只作用于框内_遮挡始终在最上层_可撤销() async throws {
        let owner = Owner(component: "capture.editor", ledger: Ledger())
        let base = try ImageRef(copying: TestImage.make(), scale: 2, owner: owner)
        let canvas = try Canvas(title: "图", fileName: "图", backdrop: Backdrop(base, owner: owner), tool: .blur, target: nil, styles: StyleBook(), owner: owner)
        defer { canvas.close() }
        canvas.filter(CGRect(x: 70, y: 10, width: 60, height: 60))
        await canvas.finishWork()
        #expect(canvas.document.patches.count == 1)
        canvas.undo()
        #expect(!canvas.isDirty)
        canvas.redo()
        canvas.change { $0.marks.append(Mark(shape: .redaction(CGRect(x: 90, y: 40, width: 20, height: 20)), ink: .black)) }
        let result = try Composer.make(canvas.document, base: base, owner: owner)
        defer { result.release() }
        let image = try result.cgImage()
        #expect(TestImage.pixel(image, 100, 50) == [0, 0, 0, 255])
        #expect(TestImage.pixel(image, 99, 30)[2] > 0)
        #expect(TestImage.pixel(image, 99, 80) == [255, 0, 0, 255])
    }

    @Test func 聚光保留框内_测量按原图换算() throws {
        let owner = Owner(component: "capture.editor", ledger: Ledger())
        let base = try ImageRef(copying: TestImage.make(), scale: 2, owner: owner)
        let canvas = try Canvas(title: "图", fileName: "图", backdrop: Backdrop(base, owner: owner), tool: .spotlight, target: nil, styles: StyleBook(), owner: owner)
        defer { canvas.close() }
        let points = [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 60)]
        canvas.preview(canvas.make(points))
        canvas.commitDraft()
        let result = try Composer.make(canvas.document, base: base, owner: owner)
        defer { result.release() }
        let image = try result.cgImage()
        #expect(TestImage.pixel(image, 40, 40)[0] == 255)
        #expect(TestImage.pixel(image, 10, 40)[0] < 200)
        canvas.select(.measure)
        #expect(canvas.make(points)?.shape == .measure(points[0], points[1], scale: 2))
    }
}
