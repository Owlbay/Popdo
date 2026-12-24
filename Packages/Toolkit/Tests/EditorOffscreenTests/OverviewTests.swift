import AppKit
@testable import CaptureCommon
@testable import CaptureEditor
import Contracts
import Look
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 长图概览 {
    private func column(_ desk: Desk) -> OverviewColumn { desk.window.contentView!.subviews.lazy.compactMap { $0 as? OverviewColumn }.first! }
    private func overview(_ desk: Desk) -> LongOverview { column(desk).subviews.lazy.compactMap { $0 as? LongOverview }.first! }

    @Test func 普通的图没有_画布占满() async throws {
        let desk = try Desk()
        #expect(!column(desk).isShown && column(desk).frame.width == 0 && desk.editor.scroll.superview!.frame.minX == 0)
        await desk.close()
    }
    /// 高过画布 3 倍：左侧 150，画布让开，按实际大小从头看起。
    @Test func 长图有_按宽度放下_黄框跟着正文走() async throws {
        let desk = try Desk(.rectangle, image: (680, 5264)), scroll = desk.editor.scroll, view = overview(desk)
        desk.layOut()
        #expect(column(desk).frame == CGRect(x: 0, y: 0, width: 150, height: 448) && scroll.superview!.frame.minX == 150 && scroll.superview!.frame.width == 750)
        #expect(scroll.magnification == 1 && view.imageSize == CGSize(width: 680, height: 5264) && view.thumbnail?.width == 240 && view.seams.isEmpty)
        #expect(view.visible.lowerBound == 0 && view.visible.upperBound == 448 - 70 - 60)
        view.onMove(3000)
        #expect(abs(view.visible.lowerBound - 3000) < 1)
        view.onMove(5264 - 318)
        #expect(abs(view.visible.upperBound - 5264) < 1)
        desk.editor.zoom(to: 0.05)   // 缩小时也不忽隐忽现
        desk.layOut()
        #expect(column(desk).isShown && view.visible == 0..<5264)
        #expect(desk.window.contentMinSize.width == 750)
        await desk.close()
    }
    @Test func 缩略图带着标注_裁短了就收起_撤销又回来() async throws {
        let desk = try Desk(.redact, image: (680, 5264)), view = overview(desk)
        desk.layOut()
        desk.drag(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 680, y: 400))
        #expect(await eventually {
            let pixel = NSBitmapImageRep(cgImage: view.thumbnail!).colorAt(x: 120, y: 40)!.usingColorSpace(.sRGB)!
            return pixel.redComponent < 0.1 && pixel.greenComponent < 0.1 && pixel.blueComponent < 0.1
        })
        desk.canvas.select(.crop)
        desk.canvas.previewCrop(CGRect(x: 0, y: 0, width: 680, height: 900))
        desk.canvas.applyCrop()
        #expect(await eventually { desk.layOut(); return !column(desk).isShown })
        desk.canvas.undo()
        #expect(await eventually { desk.layOut(); return column(desk).isShown })
        await desk.close()
    }
    /// 样式条和缩放条各占自己那一小块，长图再让出左侧的概览，剩下的每一处都要落在画布上。横的大图放进矮窗口也算长图。
    @Test(arguments: [640, 900, 1200] as [CGFloat], [1300, 1600, 5264]) func 两条浮条以外都点得到画布(_ width: CGFloat, _ height: Int) async throws {
        let desk = try Desk(.arrow, width: width, image: (2400, height)), root = desk.window.contentView!, side: CGFloat = height > 448 * 3 ? 150 : 0
        desk.editor.zoom(to: 1)
        desk.layOut()
        let stage = root.subviews.lazy.compactMap { $0 as? Stage }.first!, plates = stage.subviews.compactMap { $0 as? FloatingPlate }
        #expect(column(desk).frame == CGRect(x: 0, y: 0, width: side, height: 448) && stage.frame == CGRect(x: side, y: 0, width: width - side, height: 448))
        #expect(plates.count == 2 && plates.allSatisfy { stage.bounds.contains($0.frame) && $0.frame.width <= 400 && $0.frame.height <= 42 })
        func wrong() -> [String] {
            let bars = plates.filter { !$0.isHidden }.map { $0.frame.offsetBy(dx: side, dy: 0) }
            var wrong: [String] = []
            for x in stride(from: CGFloat(2.5), to: width, by: 6) {
                for y in stride(from: CGFloat(2.5), to: 448, by: 6) {
                    let point = CGPoint(x: x, y: y), hit = root.hitTest(point), isCanvas = hit?.isDescendant(of: desk.editor.view) == true
                    if hit is NSScroller, x > width - 18 || y < 18 { continue }   // 系统的滚动条露出来时，贴边那一窄条归它
                    let isRight = x < side ? hit === overview(desk) : bars.contains { $0.contains(point) } ? hit != nil && !isCanvas : isCanvas
                    if !isRight { wrong.append("(\(x), \(y)) 落在\(hit.map { "\(type(of: $0))" } ?? "空处")") }
                }
            }
            return wrong
        }
        #expect(wrong().prefix(5) == [])
        desk.canvas.select(.select)   // 没有样式可调，样式条收起，原来盖住的地方也还给画布
        #expect(await eventually { desk.layOut(); return plates[0].isHidden })
        #expect(wrong().prefix(5) == [])
        await desk.close()
    }
}
