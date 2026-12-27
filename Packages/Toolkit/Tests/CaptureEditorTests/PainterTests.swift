import AppKit
@testable import CaptureEditor
import Contracts
import CoreGraphics
import Foundation
import Testing
import ToolkitTestSupport

/// 绘制、几何与文档，不开窗口。
@MainActor @Suite struct 绘制 {
    let ledger = Ledger()
    func export(_ document: Document, _ image: CGImage) throws -> CGImage {
        let base = try ImageRef(copying: image, scale: 1, owner: ledger.host)
        defer { base.release() }
        let made = try Composer.make(document, base: base, owner: ledger.host)
        defer { made.release() }
        return try made.cgImage()
    }
    func alpha(_ image: CGImage, _ x: Int, _ y: Int) -> Int { Int(TestImage.pixel(image, x, y)[2]) }   // 黄色画在白底上，蓝色分量越低越深

    @Test func 荧光笔同一笔来回涂不加深_底下的字仍可读_另一笔才加深() throws {
        let image = picture(200, 60) { $0.setFillColor(CGColor(gray: 0, alpha: 1)); $0.fill(CGRect(x: 90, y: 0, width: 20, height: 60)) }
        let there = [CGPoint(x: 20, y: 30), CGPoint(x: 100, y: 30), CGPoint(x: 180, y: 30)], points = there + there.reversed() + there
        func mark(_ points: [CGPoint]) -> Mark { Mark(shape: .highlight(points), ink: .yellow, size: 20) }
        let once = try export(Document(marks: [mark(there)]), image), back = try export(Document(marks: [mark(points)]), image)
        for x in [40, 80, 100, 150] { #expect(TestImage.pixel(once, x, 30) == TestImage.pixel(back, x, 30)) }
        #expect(alpha(once, 40, 30) < 200 && alpha(once, 40, 30) > 100)                     // 半透明
        let text = TestImage.pixel(back, 100, 30), paper = TestImage.pixel(back, 40, 30)
        #expect(Int(paper[0]) - Int(text[0]) > 100)                                          // 字与底仍有明显反差
        #expect(alpha(try export(Document(marks: [mark(there), mark(there)]), image), 40, 30) < alpha(once, 40, 30) - 20)
    }

    @Test func 马赛克只改范围内的底图_一格一个颜色_不处理后画的笔迹() throws {
        let image = picture(120, 80) { context in
            for x in stride(from: 0, to: 120, by: 4) { context.setFillColor(CGColor(gray: x % 8 == 0 ? 0 : 1, alpha: 1)); context.fill(CGRect(x: x, y: 0, width: 4, height: 80)) }
        }
        let line = Mark(shape: .line(CGPoint(x: 0, y: 40), CGPoint(x: 120, y: 40)), ink: .red, size: 6)
        // 先画线再加马赛克：层次固定，线仍然清楚。
        let out = try export(Document(marks: [line, Mark(shape: .mosaicBox(CGRect(x: 20, y: 16, width: 60, height: 48), block: 10))]), image)
        let same = { (x: Int, y: Int) in TestImage.pixel(out, x, y) == TestImage.pixel(image, x, y) }
        for y in [0, 15, 64, 79] { for x in 0..<120 { #expect(same(x, y)) } }
        for x in [0, 19, 80, 119] { #expect(same(x, 20)) }
        for (x, y) in [(20, 20), (30, 20), (70, 50)] {                                       // 同一格内处处相同，且是中间的灰
            let color = TestImage.pixel(out, x, y)
            for (dx, dy) in [(0, 0), (9, 0), (0, 9), (9, 9)] { #expect(TestImage.pixel(out, x + dx, y + dy) == color) }
            #expect((60...200).contains(color[0]))
        }
        #expect(TestImage.pixel(out, 50, 40)[0] > 200 && TestImage.pixel(out, 50, 40)[1] < 90)
    }
    @Test func 格子颜色就是这一格的平均_边上不足一格的只平均实有像素() throws {
        let image = picture(25, 10) { $0.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 5, height: 10)); $0.fill(CGRect(x: 20, y: 0, width: 5, height: 10)) }
        let base = try ImageRef(copying: image, scale: 1, owner: ledger.host)
        let small = try Pixelation(block: 10, visible: CGRect(x: 0, y: 0, width: 25, height: 10), hidden: []).render(base, owner: ledger.host)
        #expect(small.width == 3 && small.height == 1)
        let pixels = try small.cgImage()
        #expect(TestImage.pixel(pixels, 0, 0) == [255, 128, 128, 255] && TestImage.pixel(pixels, 1, 0) == [255, 255, 255, 255] && TestImage.pixel(pixels, 2, 0) == [255, 0, 0, 255])
    }
    @Test func 小图还没算好时盖成灰色_不露出内容() throws {
        let context = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: 40); context.scaleBy(x: 1, y: -1)
        Painter(size: CGSize(width: 40, height: 40), image: TestImage.make(width: 40, height: 40), pixelated: { _ in nil })
            .draw(Document(marks: [Mark(shape: .mosaicBox(CGRect(x: 5, y: 5, width: 30, height: 30), block: 8))]), in: context)
        let out = context.makeImage()!
        #expect(TestImage.pixel(out, 6, 6) == TestImage.pixel(out, 34, 34) && TestImage.pixel(out, 6, 6)[0] == TestImage.pixel(out, 6, 6)[2])
    }

    /// 遮挡、裁掉的像素随便换，输出一个字节都不变：不论直接看、从马赛克格子还是从半透明边缘都推不出来。
    @Test(arguments: [nil, CGRect(x: 13, y: 9, width: 150, height: 71)]) func 被遮挡和裁掉的内容对输出毫无影响(_ crop: CGRect?) throws {
        let hidden = CGRect(x: 40.3, y: 30.6, width: 50.2, height: 20.1)
        func image(_ secret: CGFloat) -> CGImage {
            picture(200, 100) { context in
                for x in stride(from: 0, to: 200, by: 6) { context.setFillColor(CGColor(gray: CGFloat(x % 5) / 5, alpha: 1)); context.fill(CGRect(x: x, y: 0, width: 3, height: 100)) }
                context.setFillColor(CGColor(srgbRed: secret, green: 1 - secret, blue: secret, alpha: 1))
                context.fill(hidden.integral)
                if let crop { context.setBlendMode(.copy); context.addRect(CGRect(x: 0, y: 0, width: 200, height: 100)); context.addRect(crop); context.fillPath(using: .evenOdd) }
            }
        }
        // 马赛克、荧光笔、画笔都跨在遮挡边上，先后次序故意打乱。
        let document = Document(marks: [
            Mark(shape: .redaction(hidden), ink: .blue), Mark(shape: .mosaicBox(CGRect(x: 0, y: 20, width: 200, height: 40), block: 16)),
            Mark(shape: .mosaicBrush([CGPoint(x: 5, y: 70), CGPoint(x: 190, y: 45)], block: 7), size: 12),
            Mark(shape: .highlight([CGPoint(x: 0, y: 40), CGPoint(x: 200, y: 44)]), ink: .yellow, size: 14), Mark(shape: .pen([CGPoint(x: 30, y: 35), CGPoint(x: 100, y: 50)]), size: 5),
        ], crop: crop)
        let a = bytes(try export(document, image(0))), b = bytes(try export(document, image(1)))
        #expect(a == b && !a.isEmpty)
        #expect(bytes(try export(Document(), image(0))) != bytes(try export(Document(), image(1))))   // 两张底图确实不同
    }
    @Test func 遮挡边缘向外取整_盖在所有对象之上_颜色不透明() throws {
        let out = try export(Document(marks: [
            Mark(shape: .redaction(CGRect(x: 20.7, y: 10.7, width: 29.6, height: 19.6)), ink: .black),
            Mark(shape: .text(TextBlock(origin: CGPoint(x: 15, y: 10), string: "账号账号账号", wrap: 200)), ink: .red, size: 20),
            Mark(shape: .number(8, at: CGPoint(x: 35, y: 20)), ink: .green, size: 18),
        ]), picture(120, 60))
        for x in 20..<51 { for y in 10..<31 { #expect(TestImage.pixel(out, x, y) == [0, 0, 0, 255]) } }
        for (x, y) in [(19, 20), (51, 9), (30, 9), (30, 31)] { #expect(TestImage.pixel(out, x, y) != [0, 0, 0, 255]) }
        for ink in Ink.allCases { #expect(ink.cgColor.alpha == 1) }
    }

    @Test func 每种对象都画在自己的范围里_点一下就松开的画笔也留下一个点() throws {
        let image = picture(200, 120)
        let shapes: [Mark.Shape] = [
            .pen([CGPoint(x: 60, y: 60), CGPoint(x: 60, y: 60)]), .pen([CGPoint(x: 40, y: 40), CGPoint(x: 90, y: 80), CGPoint(x: 140, y: 40)]), .highlight([CGPoint(x: 40, y: 60), CGPoint(x: 150, y: 60)]),
            .line(CGPoint(x: 40, y: 40), CGPoint(x: 150, y: 80)), .arrow(CGPoint(x: 40, y: 40), CGPoint(x: 150, y: 80)), .arrow(CGPoint(x: 60, y: 60), CGPoint(x: 66, y: 62)),
            .rectangle(CGRect(x: 40, y: 40, width: 100, height: 40)), .ellipse(CGRect(x: 40, y: 40, width: 100, height: 40)),
            .text(TextBlock(origin: CGPoint(x: 40, y: 40), string: "文字 gjp", wrap: 150)), .number(12, at: CGPoint(x: 80, y: 60)), .redaction(CGRect(x: 40, y: 40, width: 20, height: 20)),
        ]
        for shape in shapes {
            var mark = Mark(shape: shape, ink: .blue, size: 8)
            if case .text = shape { mark.size = 24 } else if case .number = shape { mark.size = 40 }
            let pixels = bytes(try export(Document(marks: [mark]), image)), bounds = mark.bounds
            var inked = 0
            for y in 0..<120 { for x in 0..<200 where pixels[(y * 200 + x) * 4] != 255 {
                inked += 1
                if !bounds.contains(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)) { Issue.record("\(mark.title) 画到了范围外 \(x),\(y)"); return }
            } }
            #expect(inked > 20, "\(mark.title)")
        }
    }
    @Test func 编号按背景深浅选字色_三位数也在圆里() throws {
        for (ink, digit) in [(Ink.black, 255), (.yellow, 0)] as [(Ink, UInt8)] {
            let out = try export(Document(marks: [Mark(shape: .number(188, at: CGPoint(x: 40, y: 40)), ink: ink, size: 60)]), picture(80, 80)), pixels = bytes(out)
            let found = stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] == digit && pixels[$0 + 1] == digit && pixels[$0 + 2] == digit }.map { CGPoint(x: $0 / 4 % 80, y: $0 / 4 / 80) }
            #expect(found.contains { hypot($0.x - 40, $0.y - 40) < 25 })
        }
    }
    @Test func 广色域底图导出仍是广色域() throws {
        let context = CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!, components: [1, 0, 0, 1])!); context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        let out = try export(Document(marks: [Mark(shape: .mosaicBox(CGRect(x: 0, y: 0, width: 10, height: 20), block: 4))]), context.makeImage()!)
        #expect(out.colorSpace?.isWideGamutRGB == true)
        #expect(TestImage.pixel(out, 5, 5) == TestImage.pixel(out, 15, 5))
    }

    // MARK: 几何
    @Test func 拖把手只动那一边_越过对边会翻过去() {
        let rect = Mark(shape: .rectangle(CGRect(x: 10, y: 10, width: 40, height: 20)))
        #expect(rect.dragging(.right, to: CGPoint(x: 80, y: 99), smallest: 4).frame == CGRect(x: 10, y: 10, width: 70, height: 20))
        #expect(rect.dragging(.topLeft, to: CGPoint(x: 0, y: 5), smallest: 4).frame == CGRect(x: 0, y: 5, width: 50, height: 25))
        #expect(rect.dragging(.left, to: CGPoint(x: 70, y: 0), smallest: 4).frame == CGRect(x: 50, y: 10, width: 20, height: 20))
        let arrow = Mark(shape: .arrow(.zero, CGPoint(x: 10, y: 10)))
        #expect(arrow.dragging(.end, to: CGPoint(x: 30, y: 5), smallest: 4).shape == .arrow(.zero, CGPoint(x: 30, y: 5)))
        let pen = Mark(shape: .pen([.zero, CGPoint(x: 10, y: 20)]))
        #expect(pen.dragging(.bottomRight, to: CGPoint(x: 20, y: 40), smallest: 4).shape == .pen([.zero, CGPoint(x: 20, y: 40)]))
        #expect(Mark(shape: .number(1, at: CGPoint(x: 50, y: 50)), size: 20).dragging(.right, to: CGPoint(x: 80, y: 50), smallest: 4).size == 60)
    }
    @Test func 文字拖角改字号且对角不动_拖侧边只改换行宽度() {
        let text = Mark(shape: .text(TextBlock(origin: CGPoint(x: 100, y: 50), string: "一段会换行的文字", wrap: 90)), size: 20), old = text.frame
        let larger = text.dragging(.bottomRight, to: CGPoint(x: old.minX + old.width * 2, y: old.minY + old.height * 2), smallest: 4)
        #expect(abs(larger.size - 40) < 0.5 && larger.frame.origin == old.origin)
        let up = text.dragging(.topLeft, to: CGPoint(x: old.minX - old.width, y: old.minY - old.height), smallest: 4)
        #expect(abs(up.frame.maxX - old.maxX) < 1 && abs(up.frame.maxY - old.maxY) < 1 && up.size > 39)
        let wide = text.dragging(.right, to: CGPoint(x: old.minX + 400, y: 0), smallest: 4)
        #expect(wide.size == 20 && wide.frame.height < old.height)
        #expect(text.dragging(.topLeft, to: CGPoint(x: old.maxX, y: old.maxY), smallest: 8).size == 8)
    }
    @Test func 移动时至少留一角在画面里() {
        let mark = Mark(shape: .redaction(CGRect(x: 10, y: 10, width: 40, height: 20))), area = CGRect(x: 0, y: 0, width: 200, height: 100)
        #expect(mark.moved(by: CGVector(dx: 900, dy: -900), keepingWithin: area, margin: 8).frame == CGRect(x: 192, y: -12, width: 40, height: 20))
    }
    @Test func 空心形状只认边线_实心的点哪都算() {
        let rect = CGRect(x: 10, y: 10, width: 80, height: 60), middle = CGPoint(x: 50, y: 40), edge = CGPoint(x: 10, y: 40)
        for shape in [Mark.Shape.rectangle(rect), .ellipse(rect)] {
            #expect(!Mark(shape: shape, size: 4).contains(middle, tolerance: 4) && Mark(shape: shape, size: 4).contains(edge, tolerance: 4))
        }
        #expect(Mark(shape: .redaction(rect)).contains(middle, tolerance: 0) && !Mark(shape: .redaction(rect)).contains(CGPoint(x: 5, y: 5), tolerance: 2))
    }

    // MARK: 窗口位置
    @Test func 从选区打开时图像盖在原位置_放不下就留在屏幕里() {
        let screens = [(frame: CGRect(x: 0, y: 0, width: 1600, height: 1000), visible: CGRect(x: 0, y: 0, width: 1600, height: 970)),
                       (frame: CGRect(x: 1600, y: 200, width: 1200, height: 800), visible: CGRect(x: 1600, y: 200, width: 1200, height: 800))]
        func frame(_ image: CGSize, _ target: CGRect?, _ cascade: Int = 0) -> CGRect { Placement.frame(image: image, bar: 900, target: target, cascade: cascade, screens: screens) { $0 } }
        let target = CGRect(x: 400, y: 300, width: 700, height: 400), window = frame(target.size, target)
        #expect(window.midX == target.midX && window.width == 900)
        #expect(window.minY + CanvasScrollView.margins.bottom == target.minY)      // 图像底边对准原底边
        #expect(screens[1].visible.contains(frame(CGSize(width: 300, height: 100), CGRect(x: 2700, y: 210, width: 90, height: 60))))   // 外屏角落
        #expect(frame(CGSize(width: 9000, height: 9000), nil) == screens[0].visible)
        #expect(frame(CGSize(width: 300, height: 100), nil, 1).origin != frame(CGSize(width: 300, height: 100), nil).origin)
    }
    @Test func 裁剪后屏幕位置跟着缩小() {
        let display = ScreenTarget.Display(id: 1, uuid: "屏", pixelWidth: 2000, pixelHeight: 1000, scale: 2), whole = ScreenTarget.region(CGRect(x: 100, y: 50, width: 400, height: 300), on: display)
        #expect(Placement.cropped(whole, to: CGRect(x: 10, y: 20, width: 30, height: 40)) == .region(CGRect(x: 110, y: 70, width: 30, height: 40), on: display))
        #expect(Placement.cropped(whole, to: nil) == whole && Placement.cropped(nil, to: .zero) == nil)
    }
}
