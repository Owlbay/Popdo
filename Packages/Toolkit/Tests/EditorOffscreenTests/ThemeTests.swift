import AppKit
@testable import CaptureEditor
import Contracts
@_spi(Appearance) import Look
import Testing
@_spi(Appearance) import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 编辑窗口换主题 {
    /// 先按默认主题建好、画过再换到暖色，与直接按暖色建的逐像素相同（规格 C11）。
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func 整扇窗跟得上(_ look: NSAppearance.Name) async throws {
        var desks: [Desk] = []
        func desk(_ tool: Tool) throws -> Desk {
            let desk = try Desk(tool)
            desks.append(desk)
            desk.window.appearance = NSAppearance(named: look)
            if tool == .crop { desk.drag(from: CGPoint(x: 50, y: 60), to: CGPoint(x: 250, y: 160)) }
            return desk
        }
        func bytes(_ desk: Desk) -> Data {
            desk.layOut()
            RunLoop.current.run(until: .now + 0.05)   // 样式条要等一轮才换成这个工具的；换着主题时不能挂起，只能嵌着跑
            return Offscreen.image(of: desk.window.contentView!.superview!).dataProvider!.data! as Data
        }
        for tool in [Tool.pen, .mosaic, .watermark, .crop] {
            try themed {
                let old = try desk(tool), before = bytes(old)
                try themed(.all[1]) {
                    LookState.refresh(old.window)
                    let after = bytes(old), fresh = bytes(try desk(tool))
                    #expect(after == fresh, "\(tool.title)没有跟上")
                    #expect(after != before, "\(tool.title)没有变")
                }
            }
        }
        for desk in desks { await desk.close() }
    }

    /// 存出的图不随主题、外观变（规格 C12）。
    @Test func 标注存成的图在各主题下逐像素相同() throws {
        let ledger = Ledger(), owner = Owner(component: "capture.editor", ledger: ledger)
        let base = try ImageRef(copying: TestImage.make(width: 400, height: 300), scale: 1, owner: owner); defer { base.release() }
        let a = CGPoint(x: 20, y: 30), b = CGPoint(x: 180, y: 90), box = CGRect(x: 200, y: 20, width: 90, height: 60)
        let shapes: [(Mark.Shape, CGFloat)] = [
            (.pen([a, b]), 4), (.highlight([b, CGPoint(x: 20, y: 120)]), 16), (.line(a, CGPoint(x: 20, y: 200)), 4), (.arrow(CGPoint(x: 30, y: 200), CGPoint(x: 160, y: 260)), 6), (.rectangle(box), 4),
            (.ellipse(box.offsetBy(dx: 0, dy: 80)), 4), (.text(TextBlock(origin: CGPoint(x: 200, y: 180), string: "你好 abc", wrap: 180)), 24), (.number(3, at: CGPoint(x: 340, y: 60)), 32),
            (.mosaicBox(CGRect(x: 300, y: 100, width: 80, height: 60), block: 10), 1), (.redaction(CGRect(x: 300, y: 220, width: 80, height: 40)), 1)]
        let document = Document(marks: shapes.enumerated().map { Mark(shape: $1.0, ink: Ink.allCases[$0 % Ink.allCases.count], size: $1.1) }, crop: CGRect(x: 5, y: 5, width: 390, height: 290))
        var pictures: Set<Data> = []
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            for theme in Theme.all {
                let image = try themed(theme) {
                    var made = Result<ImageRef, ActionError>.failure(.cancelled)
                    NSAppearance(named: look)!.performAsCurrentDrawingAppearance { made = Result { () throws(ActionError) in try Composer.make(document, base: base, owner: owner) } }
                    return try made.get()
                }
                pictures.insert(try image.cgImage().dataProvider!.data! as Data)
                image.release()
            }
        }
        #expect(pictures.count == 1)
    }
}
